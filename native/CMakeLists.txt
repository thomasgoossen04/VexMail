cmake_minimum_required(VERSION 3.20)
project(vexmail_native LANGUAGES C CXX)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_SCAN_FOR_MODULES OFF)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# Build llama.cpp as static libraries and bundle them into a single shared libai_bridge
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
    set(GGML_METAL ON CACHE BOOL "" FORCE)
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

add_library(ai_bridge SHARED
    ai_bridge/ai_bridge.cpp
)

target_include_directories(ai_bridge PUBLIC
    "${CMAKE_CURRENT_SOURCE_DIR}/ai_bridge"
)

target_link_libraries(ai_bridge PRIVATE llama)

if(WIN32)
    set_target_properties(ai_bridge PROPERTIES
        PREFIX ""
        IMPORT_PREFIX "lib"
        WINDOWS_EXPORT_ALL_SYMBOLS ON
    )
    if(MINGW)
        target_link_options(ai_bridge PRIVATE "-Wl,--export-all-symbols")
    endif()
endif()
