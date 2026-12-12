$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$LlamaTag = "b13190"
$VendorLlama = Join-Path $RootDir "vendor\llama.cpp"

if (-not (Test-Path (Join-Path $VendorLlama "include"))) {
    Write-Host "[build_native] Cloning llama.cpp ($LlamaTag) into vendor\llama.cpp..."
    New-Item -ItemType Directory -Force -Path (Join-Path $RootDir "vendor") | Out-Null
    git clone --depth 1 --branch $LlamaTag https://github.com/ggml-org/llama.cpp.git $VendorLlama
}

$BuildDir = Join-Path $RootDir "native\build-static"
$NativeDir = Join-Path $RootDir "native"

# The C++ here is linked into the executable by Vex's zig, so it must be built by zig too (MSVC objects
# would not link). Needs Ninja.
$Zig = $env:ZIG_BIN
if (-not $Zig) { $Zig = (Get-Command zig -ErrorAction SilentlyContinue).Source }
if (-not $Zig) {
    $Zig = (Get-ChildItem (Join-Path $HOME ".vex\toolchain\zig-*\zig.exe") -ErrorAction SilentlyContinue | Select-Object -First 1).FullName
}
if (-not $Zig) { throw "[build_native] zig not found; run 'vex toolchain install'" }
$ZigPath = $Zig -replace '\\', '/'

Write-Host "[build_native] Configuring CMake..."
cmake -S $NativeDir -B $BuildDir -G Ninja -DCMAKE_BUILD_TYPE=Release `
    "-DCMAKE_C_COMPILER=$ZigPath;cc" "-DCMAKE_CXX_COMPILER=$ZigPath;c++" -DCMAKE_CXX_SCAN_FOR_MODULES=OFF

Write-Host "[build_native] Building ai_bridge..."
cmake --build $BuildDir --target ai_bridge --parallel

Write-Host "[build_native] Done: $BuildDir"
