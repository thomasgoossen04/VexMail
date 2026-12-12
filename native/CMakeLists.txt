cmake_minimum_required(VERSION 3.20)
project(vexmail_native LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Build llama.cpp and the bridge as static libraries, linked into the VexMail executable
set(BUILD_SHARED_LIBS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_COMMON OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER OFF CACHE BOOL "" FORCE)
set(LLAMA_CURL OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP OFF CACHE BOOL "" FORCE)

if(DEFINED ENV{CI})
    # Portable x86_64/arm64 binaries for CI releases (avoid host-specific -march=native).
    set(GGML_NATIVE OFF CACHE BOOL "" FORCE)
endif()

# Cross-platform GPU acceleration:
# - macOS: Metal (Apple Silicon / AMD)
# - Linux / Windows: Vulkan (supports both iGPU and dedicated NVIDIA/AMD/Intel GPUs)
if(APPLE)
    # Metal needs Apple's SDK: a cross build from Linux (a compile check only) stays on the CPU.
    if(NOT CMAKE_CROSSCOMPILING)
        set(GGML_METAL ON CACHE BOOL "" FORCE)
    endif()
else()
    find_package(Vulkan QUIET COMPONENTS glslc)
    find_package(SPIRV-Headers QUIET)
    if(Vulkan_FOUND AND SPIRV-Headers_FOUND)
        message(STATUS "[vexmail_native] Vulkan + SPIRV-Headers found — enabling GGML_VULKAN for iGPU/dGPU acceleration")
        set(GGML_VULKAN ON CACHE BOOL "" FORCE)
    else()
        message(STATUS "[vexmail_native] Vulkan/SPIRV-Headers not found — building CPU-only backend")
    endif()
endif()

add_subdirectory("${CMAKE_CURRENT_SOURCE_DIR}/../vendor/llama.cpp" "${CMAKE_CURRENT_BINARY_DIR}/llama.cpp")

add_library(ai_bridge STATIC
    ai_bridge/ai_bridge.cpp
)

target_include_directories(ai_bridge PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/ai_bridge"
)

target_link_libraries(ai_bridge PUBLIC llama)

# vmm links the program, not CMake: write what it needs to `link.flags` (`[cpp] link_file` in vmm.toml).
# Order matters to single-pass linkers: each library before the ones it uses.
set(LINK_LINES "$<TARGET_FILE:ai_bridge>" "$<TARGET_FILE:llama>" "$<TARGET_FILE:ggml>" "$<TARGET_FILE:ggml-cpu>")
foreach(backend ggml-vulkan ggml-metal ggml-blas)
    if(TARGET ${backend})
        list(APPEND LINK_LINES "$<TARGET_FILE:${backend}>")
    endif()
endforeach()
list(APPEND LINK_LINES "$<TARGET_FILE:ggml-base>")

# System libraries: present on every user's machine, not shipped with VexMail.
if(TARGET ggml-vulkan)
    list(APPEND LINK_LINES "${Vulkan_LIBRARIES}")
    if(CMAKE_SYSTEM_NAME STREQUAL "Linux")
        # The system loader is built against the build machine's (newer) glibc than a release targets;
        # its own dependencies resolve on the user's machine.
        list(APPEND LINK_LINES "-Wl,--allow-shlib-undefined")
    endif()
endif()
if(APPLE AND NOT CMAKE_CROSSCOMPILING)
    # These libraries are built by Apple clang but linked by zig: add what clang would have linked by
    # itself (`@available` in the Metal backend needs its runtime library).
    execute_process(COMMAND ${CMAKE_C_COMPILER} -print-file-name=libclang_rt.osx.a
        OUTPUT_VARIABLE CLANG_RT OUTPUT_STRIP_TRAILING_WHITESPACE)
    if(EXISTS "${CLANG_RT}")
        list(APPEND LINK_LINES "${CLANG_RT}")
    endif()
    list(APPEND LINK_LINES "-lobjc")
    # Vex's software UI backend uses Core Graphics to present frames.
    list(APPEND LINK_LINES "-framework CoreGraphics")
    list(APPEND LINK_LINES "-framework Foundation" "-framework Metal" "-framework MetalKit")
    if(TARGET ggml-blas)
        list(APPEND LINK_LINES "-framework Accelerate")
    endif()
endif()
if(WIN32)
    list(APPEND LINK_LINES "-ladvapi32")
endif()

if(DEFINED ENV{CI})
    # Release binaries ship without the debug info of the statically linked C++ runtime.
    list(APPEND LINK_LINES "-s")
endif()

string(REPLACE ";" "\n" LINK_TEXT "${LINK_LINES}")
file(GENERATE OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/link.flags" CONTENT "${LINK_TEXT}\n")
