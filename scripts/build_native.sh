#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LLAMA_TAG="b13190"
TARGET_OS="${VMM_TARGET_OS:-$(uname -s | tr '[:upper:]' '[:lower:]')}"
TARGET_ARCH="${VMM_TARGET_ARCH:-$(uname -m)}"
[ "$TARGET_OS" = "darwin" ] && TARGET_OS="macos"
[ "$TARGET_ARCH" = "arm64" ] && TARGET_ARCH="aarch64"

HOST_OS="$(uname -s | tr '[:upper:]' '[:lower:]')"
[ "$HOST_OS" = "darwin" ] && HOST_OS="macos"

if [ ! -d "$ROOT_DIR/vendor/llama.cpp/include" ]; then
    echo "[build_native] Cloning llama.cpp ($LLAMA_TAG) into vendor/llama.cpp..."
    mkdir -p "$ROOT_DIR/vendor"
    git clone --depth 1 --branch "$LLAMA_TAG" https://github.com/ggml-org/llama.cpp.git "$ROOT_DIR/vendor/llama.cpp"
fi

BUILD_DIR="$ROOT_DIR/native/build"
GEN_ARGS=()
if command -v ninja >/dev/null 2>&1; then
    GEN_ARGS=(-G Ninja)
fi

EXTRA_CMAKE=()
if [ "$TARGET_OS" != "$HOST_OS" ]; then
    # Cross-compiling from Linux via zig cc / zig c++ (bundled by Vex or on PATH).
    ZIG_BIN="${ZIG_BIN:-$(command -v zig || ls -1 "$HOME"/.vex/toolchain/zig-*/zig 2>/dev/null | head -n1 || true)}"
    if [ -z "$ZIG_BIN" ]; then
        echo "[build_native] Error: zig not found for cross-compiling to $TARGET_OS-$TARGET_ARCH" >&2
        exit 1
    fi

    ZIG_TRIPLE=""
    CMAKE_SYS=""
    CMAKE_PROC="$TARGET_ARCH"
    if [ "$TARGET_OS" = "windows" ]; then
        ZIG_TRIPLE="${TARGET_ARCH}-windows-gnu"
        CMAKE_SYS="Windows"
    elif [ "$TARGET_OS" = "macos" ]; then
        ZIG_TRIPLE="${TARGET_ARCH}-macos"
        CMAKE_SYS="Darwin"
    else
        ZIG_TRIPLE="${TARGET_ARCH}-linux-gnu.2.28"
        CMAKE_SYS="Linux"
    fi

    BUILD_DIR="$ROOT_DIR/native/build-${TARGET_OS}-${TARGET_ARCH}"
    WRAP_DIR="$BUILD_DIR/zig-wrap"
    mkdir -p "$WRAP_DIR"
    printf '#!/usr/bin/env bash\nexec "%s" cc -target %s "$@"\n' "$ZIG_BIN" "$ZIG_TRIPLE" > "$WRAP_DIR/cc"
    printf '#!/usr/bin/env bash\nexec "%s" c++ -target %s "$@"\n' "$ZIG_BIN" "$ZIG_TRIPLE" > "$WRAP_DIR/cxx"
    chmod +x "$WRAP_DIR/cc" "$WRAP_DIR/cxx"

    EXTRA_CMAKE+=(
        -DCMAKE_SYSTEM_NAME="$CMAKE_SYS"
        -DCMAKE_SYSTEM_PROCESSOR="$CMAKE_PROC"
        -DCMAKE_C_COMPILER="$WRAP_DIR/cc"
        -DCMAKE_CXX_COMPILER="$WRAP_DIR/cxx"
        -DCMAKE_CXX_SCAN_FOR_MODULES=OFF
        -DGGML_NATIVE=OFF
        -DGGML_VULKAN=OFF
        -DGGML_METAL=OFF
    )
fi

echo "[build_native] Configuring CMake ($TARGET_OS-$TARGET_ARCH)..."
cmake -S "$ROOT_DIR/native" -B "$BUILD_DIR" "${GEN_ARGS[@]}" \
    -DCMAKE_BUILD_TYPE=Release \
    "${EXTRA_CMAKE[@]}"

echo "[build_native] Building ai_bridge..."
cmake --build "$BUILD_DIR" --target ai_bridge -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"

if [ "$TARGET_OS" != "$HOST_OS" ]; then
    mkdir -p "$ROOT_DIR/native/build"
    cp -f "$BUILD_DIR"/*ai_bridge* "$ROOT_DIR/native/build/" 2>/dev/null || true
fi

echo "[build_native] Done ($BUILD_DIR)"
