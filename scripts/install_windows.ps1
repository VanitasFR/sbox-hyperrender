# SPDX-License-Identifier: MIT
# One-click auto-installer for sbox-hyperrender (Windows x64).
# Auto-detects Steam s&box (via libraryfolders.vdf), backs up ONLY overwritten files (~65 MB) into
# <GameDir>\.hyperrender-backup\, disables bin\win64\managed (R2R), overlays HyperRender files,
# and drops Uninstall-HyperRender.bat right into <GameDir>\.

[CmdletBinding()]
param(
    [string]$GameDir = "",
    [switch]$Yes
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ReleaseRepo = "VanitasFR/sbox-hyperrender"
$ReleaseTag = "v1.0.0-pre.1"
$ZipName = "sbox-hyperrender-$ReleaseTag-win64.zip"

function Find-SteamSbox {
    $steamPaths = @()
    try {
        $reg = Get-ItemProperty -Path "HKCU:\Software\Valve\Steam" -Name "SteamPath" -ErrorAction SilentlyContinue
        if ($reg -and $reg.SteamPath) { $steamPaths += ($reg.SteamPath -replace '/', '\') }
    } catch {}
    $steamPaths += "C:\Program Files (x86)\Steam"
    $steamPaths += "C:\Program Files\Steam"

    $libraries = New-Object System.Collections.Generic.List[string]
    foreach ($sp in ($steamPaths | Select-Object -Unique)) {
        if (-not (Test-Path $sp)) { continue }
        $libraries.Add($sp)
        $vdf = Join-Path $sp "steamapps\libraryfolders.vdf"
        if (Test-Path $vdf) {
            foreach ($line in Get-Content $vdf) {
                if ($line -match '"path"\s+"([^"]+)"') {
                    $lib = $Matches[1] -replace '\\\\', '\'
                    if (-not $libraries.Contains($lib)) { $libraries.Add($lib) }
                }
            }
        }
    }

    foreach ($lib in $libraries) {
        $candidate = Join-Path $lib "steamapps\common\sbox"
        if (Test-Path (Join-Path $candidate "sbox.exe")) {
            return $candidate
        }
    }
    return ""
}

if (-not $GameDir) {
    if (Test-Path (Join-Path $ScriptDir "sbox.exe")) {
        $GameDir = $ScriptDir
    } elseif (Test-Path (Join-Path $ScriptDir "..\sbox-public\game\sbox.exe")) {
        $GameDir = (Resolve-Path (Join-Path $ScriptDir "..\sbox-public\game")).Path
    } else {
        $GameDir = Find-SteamSbox
    }
}
if (-not $GameDir) {
    $GameDir = Read-Host "Enter path to your s&box game folder (containing sbox.exe)"
}
if (-not (Test-Path (Join-Path $GameDir "sbox.exe"))) {
    throw "sbox.exe not found in: $GameDir"
}

Write-Host "Target s&box folder: $GameDir" -ForegroundColor Cyan

# Check native ABI compatibility (c074d7729 engine2.dll = 22038864 bytes vs Steam 26.12.26 = 22180168 bytes)
$Engine2 = Join-Path $GameDir "bin\win64\engine2.dll"
if (Test-Path $Engine2) {
    $sz = (Get-Item $Engine2).Length
    if ($sz -eq 22180168) {
        Write-Host "[WARNING] Detected Steam 26.12.26 engine2.dll ($sz bytes)." -ForegroundColor Yellow
        Write-Host "          v1.0.0-pre.1 matches base commit c074d7729 (engine2.dll = 22038864 bytes)." -ForegroundColor Yellow
        Write-Host "          Steam 26.12.26 may crash at startup (EXIT=5 / tier0.dll) until matched or built via scripts\build_windows.ps1." -ForegroundColor Yellow
    } elseif ($sz -eq 22038864) {
        Write-Host "[OK] Matched c074d7729 engine2.dll ($sz bytes)." -ForegroundColor Green
    }
}

if (-not $Yes) {
    $confirm = Read-Host "Install sbox-hyperrender $ReleaseTag into this folder? (A lightweight backup will be created) [y/N]"
    if ($confirm -notin @("y", "Y", "yes", "YES")) {
        Write-Host "Cancelled." -ForegroundColor Yellow
        exit 0
    }
}

if (Get-Process -Name "sbox", "sbox-dev" -ErrorAction SilentlyContinue) {
    throw "Please close s&box before installing."
}

# Locate payload folder (either extracted alongside this script, or auto-download from GitHub Releases)
$PayloadDir = $ScriptDir
$TempDir = ""
if (-not (Test-Path (Join-Path $PayloadDir "bin\win64\hyperrender_native.dll"))) {
    Write-Host "Payload not found beside script; downloading $ZipName from GitHub Releases..." -ForegroundColor Cyan
    $TempDir = Join-Path ([System.IO.Path]::GetTempPath()) ("sbox-hr-install-" + [Guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path $TempDir | Out-Null
    $ZipPath = Join-Path $TempDir $ZipName
    $Url = "https://github.com/$ReleaseRepo/releases/download/$ReleaseTag/$ZipName"
    if (Get-Command gh -ErrorAction SilentlyContinue) {
        gh release download $ReleaseTag -R $ReleaseRepo -p $ZipName -D $TempDir --clobber
    } else {
        Invoke-WebRequest -Uri $Url -OutFile $ZipPath -UseBasicParsing
    }
    $ExtractDir = Join-Path $TempDir "extract"
    Expand-Archive -Path $ZipPath -DestinationPath $ExtractDir -Force
    $PayloadDir = $ExtractDir
}

try {
    # 1. Lightweight backup of ONLY overwritten files (never overwrites an existing backup!)
    $BackupDir = Join-Path $GameDir ".hyperrender-backup"
    if (-not (Test-Path $BackupDir)) {
        Write-Host "[1/4] Creating lightweight backup at $BackupDir ..." -ForegroundColor Cyan
        New-Item -ItemType Directory -Force -Path (Join-Path $BackupDir "bin\managed") | Out-Null
        Copy-Item -Force (Join-Path $GameDir "bin\managed\*.dll") (Join-Path $BackupDir "bin\managed\")
        if (Test-Path (Join-Path $GameDir "addons\menu\.bin")) {
            New-Item -ItemType Directory -Force -Path (Join-Path $BackupDir "addons\menu\.bin") | Out-Null
            Copy-Item -Force (Join-Path $GameDir "addons\menu\.bin\*") (Join-Path $BackupDir "addons\menu\.bin\")
        }
        $HudRel = "addons\sandbox\Assets\shaders\hud_composite.shader_c"
        if (Test-Path (Join-Path $GameDir $HudRel)) {
            $HudBak = Join-Path $BackupDir $HudRel
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $HudBak) | Out-Null
            Copy-Item -Force (Join-Path $GameDir $HudRel) $HudBak
        }
        Write-Host "[OK] Backup created." -ForegroundColor Green
    } else {
        Write-Host "[KEEP] Existing backup found at $BackupDir (leaving untouched)." -ForegroundColor DarkGray
    }

    # 2. Disable stock ReadyToRun images so sbox.exe loads HyperRender IL DLLs from bin\managed\
    $R2RStock = Join-Path $GameDir "bin\win64\managed"
    $R2RDisabled = Join-Path $GameDir "bin\win64\managed.stock-r2r-disabled"
    if (Test-Path $R2RStock) {
        if (Test-Path $R2RDisabled) { Remove-Item -Recurse -Force $R2RDisabled }
        Move-Item -Path $R2RStock -Destination $R2RDisabled
        Write-Host "[2/4] Disabled stock ReadyToRun cache (bin\win64\managed -> managed.stock-r2r-disabled)." -ForegroundColor Green
    } else {
        Write-Host "[2/4] ReadyToRun cache already disabled." -ForegroundColor DarkGray
    }

    # 3. Copy HyperRender payload
    Write-Host "[3/4] Installing HyperRender files..." -ForegroundColor Cyan
    New-Item -ItemType Directory -Force -Path (Join-Path $GameDir "bin\win64") | Out-Null
    Copy-Item -Force (Join-Path $PayloadDir "bin\win64\hyperrender_native.dll") (Join-Path $GameDir "bin\win64\hyperrender_native.dll")
    Copy-Item -Force (Join-Path $PayloadDir "bin\managed\*.dll") (Join-Path $GameDir "bin\managed\")
    if (Test-Path (Join-Path $PayloadDir "addons\menu\.bin")) {
        New-Item -ItemType Directory -Force -Path (Join-Path $GameDir "addons\menu\.bin") | Out-Null
        Copy-Item -Force (Join-Path $PayloadDir "addons\menu\.bin\*") (Join-Path $GameDir "addons\menu\.bin\")
    }
    $HudRel = "addons\sandbox\Assets\shaders\hud_composite.shader_c"
    if (Test-Path (Join-Path $PayloadDir $HudRel)) {
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent (Join-Path $GameDir $HudRel)) | Out-Null
        Copy-Item -Force (Join-Path $PayloadDir $HudRel) (Join-Path $GameDir $HudRel)
    }

    # 4. Drop 1-click uninstaller right into GameDir
    Write-Host "[4/4] Installing 1-click uninstaller..." -ForegroundColor Cyan
    foreach ($u in @("Uninstall-HyperRender.bat", "uninstall_windows.ps1")) {
        $srcU = Join-Path $PayloadDir $u
        if (-not (Test-Path $srcU)) { $srcU = Join-Path $ScriptDir $u }
        if (Test-Path $srcU) {
            Copy-Item -Force $srcU (Join-Path $GameDir $u)
        }
    }

    Write-Host ""
    Write-Host "sbox-hyperrender $ReleaseTag installed successfully!" -ForegroundColor Green
    Write-Host "  - Launch: $GameDir\sbox.exe"
    Write-Host "  - Uninstall anytime: double-click $GameDir\Uninstall-HyperRender.bat"
    Write-Host "  - Optional ML models (FSR 4, XeSS, DLSS): not bundled; use usvk-setup -> %LOCALAPPDATA%\UniversalScalers"
}
finally {
    if ($TempDir -and (Test-Path $TempDir)) {
        Remove-Item -Recurse -Force $TempDir
    }
}
