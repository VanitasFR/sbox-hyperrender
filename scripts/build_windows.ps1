# SPDX-License-Identifier: MIT
# One-command native Windows x64 build for sbox-hyperrender + sbox-public.
# Prerequisites: Visual Studio 2022 (C++ desktop workload), CMake 3.20+, Vulkan SDK (VULKAN_SDK set), .NET 11 SDK.
# Run from repo root: pwsh -File .\scripts\build_windows.ps1

[CmdletBinding()]
param(
    [ValidateSet("Release", "Debug")]
    [string]$NativeConfig = "Release",
    [switch]$EnableDlss5,
    [switch]$SkipEngineBuild,
    [switch]$SkipAddons
)

$ErrorActionPreference = "Stop"
$WorkRoot = Split-Path -Parent $PSScriptRoot
$NativeDir = Join-Path $WorkRoot "native\hyperrender_native"
$BuildDir = Join-Path $NativeDir "build-msvc"
$SboxDir = Join-Path $WorkRoot "sbox-public"
$Win64Out = Join-Path $SboxDir "game\bin\win64"

if (-not $env:VULKAN_SDK) {
    Write-Warning "VULKAN_SDK is not set. Ensure the LunarG Vulkan SDK is installed so CMake can locate Vulkan::Vulkan."
}

$Dlss5Flag = if ($EnableDlss5) { "ON" } else { "OFF" }

Write-Host "[1/3] Configuring & building hyperrender_native.dll ($NativeConfig, DLSS5=$Dlss5Flag)..." -ForegroundColor Cyan
cmake -S $NativeDir -B $BuildDir -G "Visual Studio 17 2022" -A x64 "-DHYPERRENDER_ENABLE_DLSS5=$Dlss5Flag"
if ($LASTEXITCODE -ne 0) { throw "CMake configure failed ($LASTEXITCODE)." }

cmake --build $BuildDir --config $NativeConfig --target hyperrender_native
if ($LASTEXITCODE -ne 0) { throw "CMake build failed ($LASTEXITCODE)." }

$DllPath = Join-Path $BuildDir "$NativeConfig\hyperrender_native.dll"
if (-not (Test-Path $DllPath)) {
    throw "Expected output DLL not found: $DllPath"
}

New-Item -ItemType Directory -Force -Path $Win64Out | Out-Null
Copy-Item -Force $DllPath (Join-Path $Win64Out "hyperrender_native.dll")
Write-Host "Copied hyperrender_native.dll -> $Win64Out" -ForegroundColor Green

if (-not $SkipEngineBuild) {
    Write-Host "[2/3] Building sbox-public (Developer)..." -ForegroundColor Cyan
    Push-Location $SboxDir
    try {
        dotnet run --project engine/Tools/SboxBuild/SboxBuild.csproj -- build --config Developer
        if ($LASTEXITCODE -ne 0) { throw "SboxBuild Developer failed ($LASTEXITCODE)." }

        if (-not $SkipAddons) {
            Write-Host "[3/3] Building bundled addons (--seed-only)..." -ForegroundColor Cyan
            dotnet run --project engine/Tools/SboxBuild/SboxBuild.csproj -- build-addons --seed-only
            if ($LASTEXITCODE -ne 0) { throw "SboxBuild build-addons failed ($LASTEXITCODE)." }
        }
    }
    finally {
        Pop-Location
    }
}

Write-Host "Windows build complete. No proprietary vendor DLLs are bundled; run usvk-setup if using FSR4/XeSS/DLSS assets." -ForegroundColor Green
