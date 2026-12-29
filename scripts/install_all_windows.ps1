# SPDX-License-Identifier: MIT
# Standalone all-in-one installer for sbox-hyperrender + ALL vendor upscaler/FG assets (Windows x64).
# Fetches vendor DLLs directly from AMD/Intel/NVIDIA official URLs via MIT usvk-setup.exe
# and converts them locally into %LOCALAPPDATA%\UniversalScalers (nothing proprietary is bundled).
# Keeps DLSS 5 strictly excluded unless -IncludeDlss5 is explicitly passed.

[CmdletBinding()]
param(
    [string]$GameDir = "",
    [switch]$IncludeDlss5,
    [switch]$AssetsOnly,
    [switch]$Yes
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ReleaseRepo = "VanitasFR/sbox-hyperrender"
$ReleaseTag = "v1.0.0-pre.2"
$SetupExeName = "usvk-setup.exe"
$ZipName = "sbox-hyperrender-$ReleaseTag-win64.zip"

$TempDir = ""
function Ensure-TempDir {
    if (-not $script:TempDir) {
        $script:TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("sbox-hr-all-" + [Guid]::NewGuid().ToString("N"))
        New-Item -ItemType Directory -Force -Path $script:TempDir | Out-Null
    }
    return $script:TempDir
}

function Download-ReleaseAsset([string]$Name, [string]$DestDir) {
    $out = Join-Path $DestDir $Name
    if (Get-Command gh -ErrorAction SilentlyContinue) {
        gh release download $ReleaseTag -R $ReleaseRepo -p $Name -D $DestDir --clobber
    } else {
        $url = "https://github.com/$ReleaseRepo/releases/download/$ReleaseTag/$Name"
        $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
        if ($curl) {
            & $curl.Source -fSL --retry 2 --retry-delay 1 -o $out $url
            if ($LASTEXITCODE -ne 0) { throw "curl.exe failed ($LASTEXITCODE) downloading $Name" }
        } else {
            Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing
        }
    }
    return $out
}

try {
    # Step 1: Locate or download MIT usvk-setup.exe
    $SetupExe = Join-Path $ScriptDir $SetupExeName
    if (-not (Test-Path $SetupExe)) {
        Write-Host "[1/3] Downloading $SetupExeName from $ReleaseRepo ($ReleaseTag)..." -ForegroundColor Cyan
        $SetupExe = Download-ReleaseAsset $SetupExeName (Ensure-TempDir)
    } else {
        Write-Host "[1/3] Using local $SetupExe" -ForegroundColor Green
    }

    # Step 1b: Ensure glslang.exe / glslangValidator.exe is available on PATH (required by usvk-setup for DLSS & DLSSG)
    $HasGlslang = (Test-Path (Join-Path $ScriptDir "glslang.exe")) -or
                  (Test-Path (Join-Path $ScriptDir "glslangValidator.exe")) -or
                  (Get-Command glslang.exe -ErrorAction SilentlyContinue) -or
                  (Get-Command glslangValidator.exe -ErrorAction SilentlyContinue)
    if (-not $HasGlslang) {
        Write-Host "[1b/3] Downloading Khronos glslang 16.7.0 (required to compile DLSS 4 & DLSSG shaders)..." -ForegroundColor Cyan
        $gTmp = Ensure-TempDir
        $gZip = Join-Path $gTmp "glslang-windows-x64.zip"
        $gUrl = "https://github.com/KhronosGroup/glslang/releases/download/16.7.0/glslang-16.7.0-windows-x86_64-release.zip"
        $curl = Get-Command curl.exe -ErrorAction SilentlyContinue
        if ($curl) {
            & $curl.Source -fSL --retry 2 --retry-delay 1 -o $gZip $gUrl
            if ($LASTEXITCODE -ne 0) { throw "curl.exe failed ($LASTEXITCODE) downloading glslang" }
        } else {
            Invoke-WebRequest -Uri $gUrl -OutFile $gZip -UseBasicParsing
        }
        $gDir = Join-Path $gTmp "glslang"
        Expand-Archive -Path $gZip -DestinationPath $gDir -Force
        $gBin = Join-Path $gDir "bin"
        if (Test-Path $gBin) {
            $env:PATH = "$gBin;$env:PATH"
            Write-Host "[OK] Khronos glslang ready (temporary, added to PATH for setup)." -ForegroundColor Green
        }
    }

    # Step 2: Fetch & convert ALL vendor upscaler/FG assets directly from official vendor sources
    $Sets = @("fsr4", "fsr4_mlfg", "xess", "xefg", "dlss", "dlssg")
    if ($IncludeDlss5) { $Sets += "dlss5" }

    Write-Host ""
    Write-Host "[2/3] Fetching & converting vendor assets via usvk-setup: $($Sets -join ' ')" -ForegroundColor Cyan
    Write-Host "      NOTE: Converted files contain vendor code/data under vendor licenses; do NOT redistribute them." -ForegroundColor DarkYellow
    if (-not $Yes) {
        $confirm = Read-Host "Proceed with downloading ~230 MiB of official vendor assets? [y/N]"
        if ($confirm -notin @("y", "Y", "yes", "YES")) {
            Write-Host "Cancelled." -ForegroundColor Yellow
            exit 0
        }
    }

    & $SetupExe fetch @Sets
    if ($LASTEXITCODE -ne 0) {
        Write-Host ""
        Write-Host "[WARNING] Some optional vendor sets failed to convert (code $LASTEXITCODE)." -ForegroundColor Yellow
        Write-Host "          Note: DLSS/DLSSG require glslang.exe / glslangValidator.exe (Vulkan SDK) on PATH." -ForegroundColor Yellow
        Write-Host "          Continuing with HyperRender installation anyway..." -ForegroundColor Yellow
    }
    Write-Host ""
    Write-Host "=== USVK Asset Status ===" -ForegroundColor Cyan
    & $SetupExe

    if ($AssetsOnly) {
        Write-Host "Done (-AssetsOnly)." -ForegroundColor Green
        exit 0
    }

    # Step 3: Install sbox-hyperrender (reuses local install_windows.ps1 or downloads release zip)
    Write-Host ""
    Write-Host "[3/3] Installing sbox-hyperrender..." -ForegroundColor Cyan
    $InstallerPs1 = Join-Path $ScriptDir "install_windows.ps1"
    if (-not (Test-Path $InstallerPs1)) {
        $InstallerPs1 = Download-ReleaseAsset "install_windows.ps1" (Ensure-TempDir)
    }
    $argsList = @()
    if ($GameDir) { $argsList += "-GameDir"; $argsList += $GameDir }
    if ($Yes) { $argsList += "-Yes" }
    & $InstallerPs1 @argsList
}
finally {
    if ($TempDir -and (Test-Path $TempDir)) {
        Remove-Item -Recurse -Force $TempDir
    }
}
