#!/usr/bin/env bash
set -euo pipefail

# Out-of-tree rebuild of Windows usvk-setup.exe with two surgical fixes,
# keeping deps/UniversalScalers-Vulkan strictly unmodified upstream:
#   1. tools/setup/util.cpp: serialize CreateFileW/CreateProcessW/CloseHandle
#      with a static mutex (WaitForSingleObject remains outside the lock) and
#      add FILE_SHARE_DELETE so parallel glslang.exe processes never inherit
#      another thread's open .log handle and cause ERROR_SHARING_VIOLATION.
#   2. upstream/dxil-spirv/dxil_converter.cpp: force left-to-right evaluation
#      of get_id_for_value() before get_type_id() in Converter::Impl::allocate
#      so MinGW-w64 matches SysV x64/Linux SPIR-V IDs and upstream SHA-256
#      checksums for Intel XeSS 2.0.2 and XeFG 3.0.2.

ROOT="/home/anxo/Escritorio/Work"
USVK="$ROOT/deps/UniversalScalers-Vulkan"
BUILD="$ROOT/native/usvk_setup_build_win64"
PATCH_DIR="$BUILD/patched"
DXIL="$USVK/upstream/dxil-spirv"

mkdir -p "$PATCH_DIR"

python3 - "$USVK" "$PATCH_DIR" <<'PY'
import pathlib, sys

usvk = pathlib.Path(sys.argv[1])
patch_dir = pathlib.Path(sys.argv[2])

# 1. Patch tools/setup/util.cpp
util_src = (usvk / "tools/setup/util.cpp").read_text(encoding="utf-8")
old_util = """    SECURITY_ATTRIBUTES inherit = {sizeof(inherit), nullptr, TRUE};
    const HANDLE file = CreateFileW(log.c_str(), GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &inherit, CREATE_ALWAYS, 0, nullptr);
    STARTUPINFOW startup = {};
    startup.cb = sizeof(startup);
    startup.dwFlags = STARTF_USESTDHANDLES;
    startup.hStdOutput = startup.hStdError = file;
    PROCESS_INFORMATION info;
    const bool started = CreateProcessW(nullptr, command.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &startup, &info);
    CloseHandle(file);"""

new_util = """    static std::mutex spawnLock;
    SECURITY_ATTRIBUTES inherit = {sizeof(inherit), nullptr, TRUE};
    PROCESS_INFORMATION info = {};
    bool started = false;
    {
        const std::lock_guard<std::mutex> hold(spawnLock);
        const HANDLE file = CreateFileW(log.c_str(), GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, &inherit, CREATE_ALWAYS, 0, nullptr);
        if (file == INVALID_HANDLE_VALUE)
            return -1;
        STARTUPINFOW startup = {};
        startup.cb = sizeof(startup);
        startup.dwFlags = STARTF_USESTDHANDLES;
        startup.hStdOutput = startup.hStdError = file;
        started = CreateProcessW(nullptr, command.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW, nullptr, nullptr, &startup, &info);
        CloseHandle(file);
    }"""

assert old_util in util_src, "util.cpp anchor not found!"
util_dst = patch_dir / "util.cpp"
util_dst.write_text(util_src.replace(old_util, new_util, 1), encoding="utf-8")

# 2. Patch upstream/dxil-spirv/dxil_converter.cpp
dxil_src = (usvk / "upstream/dxil-spirv/dxil_converter.cpp").read_text(encoding="utf-8")
old_dxil = "\treturn spirv_module.allocate_op(op, get_id_for_value(value), get_type_id(value->getType()));"
new_dxil = (
    "\tconst spv::Id id = get_id_for_value(value);\n"
    "\tconst spv::Id type_id = get_type_id(value->getType());\n"
    "\treturn spirv_module.allocate_op(op, id, type_id);"
)
assert dxil_src.count(old_dxil) == 1, f"dxil_converter.cpp anchor count != 1: {dxil_src.count(old_dxil)}"
dxil_dst = patch_dir / "dxil_converter.cpp"
dxil_dst.write_text(dxil_src.replace(old_dxil, new_dxil, 1), encoding="utf-8")
print("Patched out-of-tree copies successfully.")
PY

# Compile patched util.cpp -> build object
/usr/bin/x86_64-w64-mingw32-g++ \
    -I"$USVK/tools/setup" -I"$USVK/include" -I"$USVK/src" -I"$USVK/upstream/zstd-1.6.0" -I"$DXIL/." \
    -O3 -DNDEBUG -std=c++20 -Wall -Wextra -ffp-contract=off \
    -o "$BUILD/CMakeFiles/usvk_setup.dir/tools/setup/util.cpp.obj" \
    -c "$PATCH_DIR/util.cpp"

# Compile patched dxil_converter.cpp -> build object
/usr/bin/x86_64-w64-mingw32-g++ \
    -DAMD_EXTENSIONS -DDXBC_SPV_ENABLE_SM5 -DHAVE_LLVMBC \
    -I"$DXIL/." -I"$DXIL/debug" -I"$DXIL/util" -I"$DXIL/bc" \
    -I"$DXIL/subprojects/dxbc-spirv" -I"$DXIL/subprojects/dxbc-spirv/ir" \
    -I"$DXIL/third_party/bc-decoder" -I"$DXIL/third_party/glslang-spirv" \
    -I"$DXIL/third_party/spirv-headers/include/spirv/unified1" \
    -O3 -DNDEBUG -std=gnu++17 -w -fno-exceptions -fno-rtti \
    -o "$BUILD/upstream/dxil-spirv/CMakeFiles/usvk_dxil_spirv.dir/dxil_converter.cpp.obj" \
    -c "$PATCH_DIR/dxil_converter.cpp"

# Update archive + relink usvk-setup.exe
cd "$BUILD"
/usr/bin/x86_64-w64-mingw32-ar rcs upstream/dxil-spirv/libusvk_dxil_spirv.a \
    upstream/dxil-spirv/CMakeFiles/usvk_dxil_spirv.dir/dxil_converter.cpp.obj
/usr/bin/x86_64-w64-mingw32-ranlib upstream/dxil-spirv/libusvk_dxil_spirv.a

/usr/bin/x86_64-w64-mingw32-g++ -O3 -DNDEBUG -municode -static-libgcc -static-libstdc++ -static -Wl,-s -s \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/common/debug.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/common/entropy_common.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/common/error_private.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/common/fse_decompress.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/common/xxhash.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/common/zstd_common.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/decompress/huf_decompress.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/decompress/zstd_ddict.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/decompress/zstd_decompress.c.obj \
    CMakeFiles/usvk_zstd.dir/upstream/zstd-1.6.0/decompress/zstd_decompress_block.c.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/main.cpp.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/download.cpp.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/util.cpp.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/fsr4.cpp.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/xess.cpp.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/ptx.cpp.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/dlss.cpp.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/dlss5.cpp.obj \
    CMakeFiles/usvk_setup.dir/tools/setup/dxil.cpp.obj \
    CMakeFiles/usvk_setup.dir/src/usvk_store.cpp.obj \
    -o usvk-setup.exe -Wl,--out-implib,libusvk-setup.dll.a -Wl,--major-image-version,0,--minor-image-version,0 \
    upstream/dxil-spirv/libusvk_dxil_spirv.a \
    -lwinhttp -lkernel32 -luser32 -lgdi32 -lwinspool -lshell32 -lole32 -loleaut32 -luuid -lcomdlg32 -ladvapi32

ls -lh "$BUILD/usvk-setup.exe"
git -C "$USVK" status --short
