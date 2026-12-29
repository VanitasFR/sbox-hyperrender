cmake_minimum_required(VERSION 3.20)
project(hyperrender_native VERSION 0.1.0 LANGUAGES C CXX)

option(HYPERRENDER_ENABLE_DLSS5 "Enable DLSS 5 Neural Rendering (opt-in; community-mirrored nvngx_dlssnr.dll)" OFF)

set(USVK_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../deps/UniversalScalers-Vulkan" CACHE PATH "Path to UniversalScalers-Vulkan")

# Keep USVK strictly focused on the library target with zero bundled vendor models.
set(USVK_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(USVK_BUILD_PROBE OFF CACHE BOOL "" FORCE)
set(USVK_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(USVK_BUILD_SETUP OFF CACHE BOOL "" FORCE)
set(USVK_BUILD_SHARED OFF CACHE BOOL "" FORCE)
set(USVK_INSTALL OFF CACHE BOOL "" FORCE)
set(USVK_BUILD_DLSS_NR ${HYPERRENDER_ENABLE_DLSS5} CACHE BOOL "" FORCE)

add_subdirectory("${USVK_ROOT}" "${CMAKE_CURRENT_BINARY_DIR}/usvk" EXCLUDE_FROM_ALL)

find_package(Vulkan REQUIRED)

add_library(hyperrender_native SHARED
    hyperrender_native.c
)

set_target_properties(hyperrender_native PROPERTIES
    C_STANDARD 11
    C_STANDARD_REQUIRED YES
    C_EXTENSIONS OFF
    C_VISIBILITY_PRESET hidden
    POSITION_INDEPENDENT_CODE ON
    OUTPUT_NAME "hyperrender_native"
)

if(MINGW)
    set_target_properties(hyperrender_native PROPERTIES PREFIX "")
    # Bundle MinGW C/C++/winpthread runtimes so hyperrender_native.dll is self-contained on Windows and Proton.
    target_link_options(hyperrender_native PRIVATE
        -static-libgcc
        -static-libstdc++
        -static
        -Wl,-s
    )
endif()

target_compile_definitions(hyperrender_native PRIVATE
    HYPERRENDER_NATIVE_EXPORTS
    $<$<BOOL:${HYPERRENDER_ENABLE_DLSS5}>:HYPERRENDER_HAS_DLSS5=1>
)

target_include_directories(hyperrender_native PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}"
    "${USVK_ROOT}/include"
)

target_link_libraries(hyperrender_native PRIVATE
    UniversalScalers::Vulkan
    Vulkan::Vulkan
    $<$<PLATFORM_ID:Linux>:dl>
    $<$<PLATFORM_ID:Linux>:m>
    $<$<PLATFORM_ID:Linux>:pthread>
)

if(NOT MSVC)
    target_compile_options(hyperrender_native PRIVATE -Wall -Wextra -Wpedantic)
endif()
