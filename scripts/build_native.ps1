$ErrorActionPreference = "Stop"

$RootDir = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$LlamaTag = "b13190"
$VendorLlama = Join-Path $RootDir "vendor\llama.cpp"

if (-not (Test-Path (Join-Path $VendorLlama "include"))) {
    Write-Host "[build_native] Cloning llama.cpp ($LlamaTag) into vendor\llama.cpp..."
    New-Item -ItemType Directory -Force -Path (Join-Path $RootDir "vendor") | Out-Null
    git clone --depth 1 --branch $LlamaTag https://github.com/ggml-org/llama.cpp.git $VendorLlama
}

$BuildDir = Join-Path $RootDir "native\build"
$NativeDir = Join-Path $RootDir "native"

Write-Host "[build_native] Configuring CMake..."
cmake -S $NativeDir -B $BuildDir -DCMAKE_BUILD_TYPE=Release

Write-Host "[build_native] Building ai_bridge..."
cmake --build $BuildDir --config Release --target ai_bridge --parallel

Write-Host "[build_native] Done: $BuildDir\Release\ai_bridge.dll"
