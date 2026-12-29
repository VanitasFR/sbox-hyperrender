# SPDX-License-Identifier: MIT
# Safe uninstaller for sbox-hyperrender (Windows x64).
# Removes hyperrender_native.dll, re-enables stock ReadyToRun images (bin\win64\managed),
# optionally restores from a backup directory or removes USVK downloaded assets.

[CmdletBinding()]
param(
    [string]$GameDir = "",
    [string]$BackupDir = "",
    [switch]$RemoveAssets,
    [switch]$Yes
)

$ErrorActionPreference = "Stop"

if (-not $GameDir) {
    $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
    if (Test-Path (Join-Path $ScriptDir "sbox.exe")) {
        $GameDir = $ScriptDir
    } elseif (Test-Path (Join-Path $ScriptDir "..\sbox-public\game\sbox.exe")) {
        $GameDir = (Resolve-Path (Join-Path $ScriptDir "..\sbox-public\game")).Path
    } else {
        $GameDir = Read-Host "Enter path to your staged s&box game folder (containing sbox.exe)"
    }
}

if (-not (Test-Path $GameDir)) {
    throw "Game directory not found: $GameDir"
}

Write-Host "Target s&box folder: $GameDir" -ForegroundColor Cyan
if (-not $Yes) {
    $confirm = Read-Host "Uninstall sbox-hyperrender from this folder? [y/N]"
    if ($confirm -notin @("y", "Y", "yes", "YES")) {
        Write-Host "Cancelled." -ForegroundColor Yellow
        exit 0
    }
}

# Stop running s&box processes check
if (Get-Process -Name "sbox", "sbox-dev" -ErrorAction SilentlyContinue) {
    throw "Please close s&box before uninstalling."
}

# 1. Remove HyperRender native bridge DLL
$HrDll = Join-Path $GameDir "bin\win64\hyperrender_native.dll"
if (Test-Path $HrDll) {
    Remove-Item -Force $HrDll
    Write-Host "[OK] Removed $HrDll" -ForegroundColor Green
} else {
    Write-Host "[SKIP] hyperrender_native.dll not found." -ForegroundColor DarkGray
}

# 2. Re-enable stock ReadyToRun cache
$R2RDisabled = Join-Path $GameDir "bin\win64\managed.stock-r2r-disabled"
$R2RStock = Join-Path $GameDir "bin\win64\managed"
if (Test-Path $R2RDisabled) {
    if (Test-Path $R2RStock) { Remove-Item -Recurse -Force $R2RStock }
    Move-Item -Path $R2RDisabled -Destination $R2RStock
    Write-Host "[OK] Restored stock R2R cache (bin\win64\managed)" -ForegroundColor Green
}

# 3. Restore overwritten files if BackupDir provided
if ($BackupDir) {
    if (-not (Test-Path $BackupDir)) { throw "Backup directory not found: $BackupDir" }
    Write-Host "Restoring stock managed DLLs, menu addon, and hud_composite shader from $BackupDir ..." -ForegroundColor Cyan
    Copy-Item -Force (Join-Path $BackupDir "bin\managed\*.dll") (Join-Path $GameDir "bin\managed\")
    if (Test-Path (Join-Path $BackupDir "addons\menu\.bin")) {
        Copy-Item -Force (Join-Path $BackupDir "addons\menu\.bin\*") (Join-Path $GameDir "addons\menu\.bin\")
    }
    $HudRel = "addons\sandbox\Assets\shaders\hud_composite.shader_c"
    if (Test-Path (Join-Path $BackupDir $HudRel)) {
        Copy-Item -Force (Join-Path $BackupDir $HudRel) (Join-Path $GameDir $HudRel)
    }
    Write-Host "[OK] Restored files from backup." -ForegroundColor Green
} else {
    Write-Host "[INFO] To restore stock bin\managed\*.dll, menu addon, and hud_composite.shader_c:" -ForegroundColor Yellow
    Write-Host "       - Staged copy: delete the staged folder (your original install is untouched)." -ForegroundColor Yellow
    Write-Host "       - Otherwise: pass -BackupDir <stock-backup> or run Steam 'Verify integrity of game files'." -ForegroundColor Yellow
}

# 4. Optionally remove USVK model assets (%LOCALAPPDATA%\UniversalScalers)
$AssetDir = if ($env:USVK_DATA_DIR) { $env:USVK_DATA_DIR } elseif ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA "UniversalScalers" } else { "" }
if ($AssetDir -and (Test-Path $AssetDir)) {
    $doRemoveAssets = $RemoveAssets.IsPresent
    if (-not $doRemoveAssets -and -not $Yes) {
        $ans = Read-Host "Also delete downloaded USVK model assets at '$AssetDir'? [y/N]"
        $doRemoveAssets = $ans -in @("y", "Y", "yes", "YES")
    }
    if ($doRemoveAssets) {
        Remove-Item -Recurse -Force $AssetDir
        Write-Host "[OK] Removed USVK assets: $AssetDir" -ForegroundColor Green
    } else {
        Write-Host "[KEEP] Kept USVK assets at $AssetDir" -ForegroundColor DarkGray
    }
}

Write-Host "HyperRender uninstall complete." -ForegroundColor Green
