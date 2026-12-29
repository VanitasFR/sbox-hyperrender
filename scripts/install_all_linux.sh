#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Standalone all-in-one installer for sbox-hyperrender + ALL vendor upscaler/FG assets (Linux x64).
# Fetches vendor DLLs directly from AMD/Intel/NVIDIA official URLs via MIT usvk-setup
# and converts them locally into ~/.local/share/universal-scalers (nothing proprietary is bundled).
# Keeps DLSS 5 strictly excluded unless --include-dlss5 is explicitly passed.
set -euo pipefail

RELEASE_REPO="VanitasFR/sbox-hyperrender"
RELEASE_TAG="v1.0.0-pre.2"
SETUP_BIN_NAME="usvk-setup"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

GAME_DIR=""
INCLUDE_DLSS5=0
ASSETS_ONLY=0
ASSUME_YES=0

for arg in "$@"; do
    case "$arg" in
        --game=*) GAME_DIR="${arg#*=}" ;;
        --include-dlss5) INCLUDE_DLSS5=1 ;;
        --assets-only) ASSETS_ONLY=1 ;;
        -y|--yes) ASSUME_YES=1 ;;
        -h|--help)
            echo "Usage: $0 [--game=<path>] [--include-dlss5] [--assets-only] [-y]"
            exit 0
            ;;
        *) GAME_DIR="$arg" ;;
    esac
done

TEMP_DIR=""
cleanup() { [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]] && rm -rf "$TEMP_DIR"; }
trap cleanup EXIT

ensure_tmp() {
    if [[ -z "$TEMP_DIR" ]]; then
        TEMP_DIR="$(mktemp -d)"
    fi
}

download_asset() {
    local name="$1"
    local dest="$2"
    if command -v gh >/dev/null 2>&1; then
        gh release download "$RELEASE_TAG" -R "$RELEASE_REPO" -p "$name" -D "$dest" --clobber
    else
        curl -fsSL -o "$dest/$name" "https://github.com/$RELEASE_REPO/releases/download/$RELEASE_TAG/$name"
    fi
}

# Step 1: Locate or download MIT usvk-setup
SETUP_BIN=""
if [[ -x "$SCRIPT_DIR/$SETUP_BIN_NAME" ]]; then
    SETUP_BIN="$SCRIPT_DIR/$SETUP_BIN_NAME"
elif [[ -x "$SCRIPT_DIR/../native/usvk_setup_build/$SETUP_BIN_NAME" ]]; then
    SETUP_BIN="$SCRIPT_DIR/../native/usvk_setup_build/$SETUP_BIN_NAME"
elif command -v usvk-setup >/dev/null 2>&1; then
    SETUP_BIN="$(command -v usvk-setup)"
else
    echo "[1/3] Downloading $SETUP_BIN_NAME from $RELEASE_REPO ($RELEASE_TAG)..."
    ensure_tmp
    download_asset "$SETUP_BIN_NAME" "$TEMP_DIR"
    SETUP_BIN="$TEMP_DIR/$SETUP_BIN_NAME"
    chmod +x "$SETUP_BIN"
fi
echo "[1/3] Using $SETUP_BIN"

# Step 1b: Ensure glslang / glslangValidator is available on PATH (required by usvk-setup for DLSS & DLSSG)
if ! command -v glslang >/dev/null 2>&1 && ! command -v glslangValidator >/dev/null 2>&1 && [[ ! -x "$SCRIPT_DIR/glslang" ]]; then
    echo "[1b/3] Downloading Khronos glslang 16.7.0 (required to compile DLSS 4 & DLSSG shaders)..."
    ensure_tmp
    G_ZIP="$TEMP_DIR/glslang-linux-x64.zip"
    curl -fsSL -o "$G_ZIP" "https://github.com/KhronosGroup/glslang/releases/download/16.7.0/glslang-16.7.0-linux-x86_64-release.zip"
    G_DIR="$TEMP_DIR/glslang"
    mkdir -p "$G_DIR"
    python3 -c "import zipfile; zipfile.ZipFile('$G_ZIP').extractall('$G_DIR')"
    chmod +x "$G_DIR/bin/"* 2>/dev/null || true
    export PATH="$G_DIR/bin:$PATH"
    echo "[OK] Khronos glslang ready (temporary, added to PATH for setup)."
fi

# Step 2: Fetch & convert ALL vendor upscaler/FG assets directly from official vendor sources
SETS=(fsr4 fsr4_mlfg xess xefg dlss dlssg)
if [[ "$INCLUDE_DLSS5" -eq 1 ]]; then
    SETS+=(dlss5)
fi

echo ""
echo "[2/3] Fetching & converting vendor assets via usvk-setup: ${SETS[*]}"
echo "      NOTE: Converted files contain vendor code/data under vendor licenses; do NOT redistribute them."
if [[ "$ASSUME_YES" -ne 1 ]]; then
    read -r -p "Proceed with downloading ~230 MiB of official vendor assets? [y/N] " confirm
    case "$confirm" in
        y|Y|yes|YES) ;;
        *) echo "Cancelled."; exit 0 ;;
    esac
fi

if ! "$SETUP_BIN" fetch "${SETS[@]}"; then
    echo ""
    echo "[WARNING] Some optional vendor sets failed to convert."
    echo "          Note: DLSS/DLSSG require glslang/glslangValidator on PATH."
    echo "          Continuing with HyperRender installation anyway..."
fi
echo ""
echo "=== USVK Asset Status ==="
"$SETUP_BIN"

if [[ "$ASSETS_ONLY" -eq 1 ]]; then
    echo "Done (--assets-only)."
    exit 0
fi

# Step 3: Install sbox-hyperrender
echo ""
echo "[3/3] Installing sbox-hyperrender..."
INSTALL_SH="$SCRIPT_DIR/install_linux.sh"
if [[ ! -x "$INSTALL_SH" ]]; then
    ensure_tmp
    download_asset "install_linux.sh" "$TEMP_DIR"
    INSTALL_SH="$TEMP_DIR/install_linux.sh"
    chmod +x "$INSTALL_SH"
fi

INSTALL_ARGS=()
[[ -n "$GAME_DIR" ]] && INSTALL_ARGS+=("--game=$GAME_DIR")
[[ "$ASSUME_YES" -eq 1 ]] && INSTALL_ARGS+=("-y")
"$INSTALL_SH" "${INSTALL_ARGS[@]}"
