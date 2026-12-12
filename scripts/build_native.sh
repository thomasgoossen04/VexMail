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

BUILD_DIR="$ROOT_DIR/native/build-static"
GEN_ARGS=()
if command -v ninja >/dev/null 2>&1; then
    GEN_ARGS=(-G Ninja)
fi

# The C++ here is linked into the executable by Vex's compiler, so it must share its C++ runtime: zig's
# libc++ unless VEX_CC picks another compiler. (macOS keeps Apple clang, which also uses libc++ and
# can build the Metal backend.)
# macOS ships bash 3.2, where expanding an empty array under `set -u` is an error: hence `${a[@]+...}`.
EXTRA_CMAKE=()
find_zig() {
    echo "${ZIG_BIN:-$(command -v zig || ls -1 "$HOME"/.vex/toolchain/zig-*/zig 2>/dev/null | head -n1 || true)}"
}
zig_wrappers() { # <zig binary> [target triple]
    local target_args=""
    [ -n "${2:-}" ] && target_args="-target $2"
    WRAP_DIR="$BUILD_DIR/zig-wrap"
    mkdir -p "$WRAP_DIR"
    printf '#!/usr/bin/env bash\nexec "%s" cc %s "$@"\n' "$1" "$target_args" > "$WRAP_DIR/cc"
    printf '#!/usr/bin/env bash\nexec "%s" c++ %s "$@"\n' "$1" "$target_args" > "$WRAP_DIR/cxx"
    printf '#!/usr/bin/env bash\nexec "%s" ar "$@"\n' "$1" > "$WRAP_DIR/ar"
    printf '#!/usr/bin/env bash\nexec "%s" ranlib "$@"\n' "$1" > "$WRAP_DIR/ranlib"
    chmod +x "$WRAP_DIR"/*
    EXTRA_CMAKE+=(
        -DCMAKE_C_COMPILER="$WRAP_DIR/cc"
        -DCMAKE_CXX_COMPILER="$WRAP_DIR/cxx"
        -DCMAKE_AR="$WRAP_DIR/ar"
        -DCMAKE_RANLIB="$WRAP_DIR/ranlib"
        -DCMAKE_CXX_SCAN_FOR_MODULES=OFF
    )
}
if [ "$TARGET_OS" = "$HOST_OS" ] && [ "$HOST_OS" != "macos" ] && [ "${VEX_CC:-zig}" = "zig" ]; then
    ZIG_BIN="$(find_zig)"
    if [ -n "$ZIG_BIN" ]; then
        # An explicit target (release builds pin glibc 2.28) must match, or the static link fails.
        if [ -n "${VMM_TARGET:-}" ]; then
            BUILD_DIR="$ROOT_DIR/native/build-static-$VMM_TARGET"
            zig_wrappers "$ZIG_BIN" "$VMM_TARGET"
            EXTRA_CMAKE+=(-DGGML_NATIVE=OFF)
        else
            zig_wrappers "$ZIG_BIN"
        fi
    fi
fi
if [ "$TARGET_OS" != "$HOST_OS" ]; then
    # Cross-compiling from Linux via zig cc / zig c++ (bundled by Vex or on PATH).
    ZIG_BIN="$(find_zig)"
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

    BUILD_DIR="$ROOT_DIR/native/build-static-${TARGET_OS}-${TARGET_ARCH}"
    zig_wrappers "$ZIG_BIN" "$ZIG_TRIPLE"

    EXTRA_CMAKE+=(
        -DCMAKE_SYSTEM_NAME="$CMAKE_SYS"
        -DCMAKE_SYSTEM_PROCESSOR="$CMAKE_PROC"
        -DGGML_NATIVE=OFF
        -DGGML_VULKAN=OFF
        -DGGML_METAL=OFF
        -DGGML_BLAS=OFF
    )
fi

echo "[build_native] Configuring CMake ($TARGET_OS-$TARGET_ARCH)..."
cmake -S "$ROOT_DIR/native" -B "$BUILD_DIR" ${GEN_ARGS[@]+"${GEN_ARGS[@]}"} \
    -DCMAKE_BUILD_TYPE=Release \
    ${EXTRA_CMAKE[@]+"${EXTRA_CMAKE[@]}"}

echo "[build_native] Building ai_bridge..."
cmake --build "$BUILD_DIR" --target ai_bridge -j"$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 4)"

# vmm.toml names one link file: builds in other directories copy theirs (absolute paths) there.
if [ "$BUILD_DIR" != "$ROOT_DIR/native/build-static" ]; then
    mkdir -p "$ROOT_DIR/native/build-static"
    cp -f "$BUILD_DIR/link.flags" "$ROOT_DIR/native/build-static/link.flags"
fi

echo "[build_native] Done ($BUILD_DIR)"
