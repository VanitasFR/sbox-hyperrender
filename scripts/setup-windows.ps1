param(
    [switch]$Bootstrap
)

$ErrorActionPreference = "Stop"

$RootDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$DepsDir = Join-Path $RootDir "deps"

function Clone-IfMissing {
    param(
        [string]$Url,
        [string]$Dest
    )
    if (Test-Path (Join-Path $Dest ".git")) {
        Write-Host "[skip] $(Split-Path -Leaf $Dest) already cloned"
    } elseif (Test-Path $Dest) {
        Write-Warning "$Dest exists and is not a git repo; skipping"
    } else {
        Write-Host "[clone] $Url -> $Dest"
        git clone $Url $Dest
    }
}

New-Item -ItemType Directory -Force -Path $DepsDir | Out-Null

# Core engine
Clone-IfMissing "https://github.com/Facepunch/sbox-public.git" (Join-Path $RootDir "sbox-public")

# Upscalers, frame generation & neural rendering
Clone-IfMissing "https://github.com/NVIDIAGameWorks/Streamline.git" (Join-Path $DepsDir "Streamline")
Clone-IfMissing "https://github.com/NVIDIA-RTX/Streamline_Sample.git" (Join-Path $DepsDir "Streamline_Sample")
Clone-IfMissing "https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK.git" (Join-Path $DepsDir "FidelityFX-SDK")
Clone-IfMissing "https://github.com/intel/xess.git" (Join-Path $DepsDir "xess")
Clone-IfMissing "https://github.com/apex-compute/ANR.git" (Join-Path $DepsDir "ANR")
Clone-IfMissing "https://github.com/NVIDIAGameWorks/NVIDIAImageScaling.git" (Join-Path $DepsDir "NVIDIAImageScaling")
Clone-IfMissing "https://github.com/quic/snapdragon-gsr.git" (Join-Path $DepsDir "snapdragon-gsr")
Clone-IfMissing "https://github.com/NVIDIAGameWorks/RayTracingDenoiser.git" (Join-Path $DepsDir "RayTracingDenoiser")

# Low-latency & frame pacing
Clone-IfMissing "https://github.com/GPUOpen-LibrariesAndSDKs/AntiLag2-SDK.git" (Join-Path $DepsDir "AntiLag2-SDK")
Clone-IfMissing "https://github.com/ishitatsuyuki/LatencyFleX.git" (Join-Path $DepsDir "LatencyFleX")
Clone-IfMissing "https://github.com/ishitatsuyuki/latencyflex2.git" (Join-Path $DepsDir "latencyflex2")

# Prepare ANR binary drop-in directory
$AnrDir = Join-Path $DepsDir "ANR"
if (Test-Path $AnrDir) {
    New-Item -ItemType Directory -Force -Path (Join-Path $AnrDir "bin") | Out-Null
}

Write-Host ""
Write-Host "Manual step: extract the latest anr-fg-*-full.zip from"
Write-Host "  https://github.com/apex-compute/ANR/releases"
Write-Host "into $(Join-Path $DepsDir 'ANR\bin')"

if ($Bootstrap) {
    $SetupBat = Join-Path $RootDir "sbox-public\Setup.bat"
    if (Test-Path $SetupBat) {
        Write-Host ""
        Write-Host "[bootstrap] Running sbox-public\Setup.bat..."
        Push-Location (Join-Path $RootDir "sbox-public")
        try {
            & .\Setup.bat
        } finally {
            Pop-Location
        }
    } else {
        Write-Warning "sbox-public\Setup.bat not found; skipping bootstrap"
    }
}

Write-Host ""
Write-Host "Done."
