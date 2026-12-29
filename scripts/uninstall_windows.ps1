# SPDX-License-Identifier: MIT
# One-click auto-uninstaller for sbox-hyperrender (Windows x64).
# Auto-detects the s&box folder (own folder or Steam libraryfolders.vdf), removes hyperrender_native.dll,
# re-enables bin\win64\managed (R2R), restores <GameDir>\.hyperrender-backup\ automatically,
# and asks before deleting downloaded USVK model assets (%LOCALAPPDATA%\UniversalScalers).

[CmdletBinding()]
param(
    [string]$GameDir = "",
    [string]$BackupDir = "",
    [switch]$RemoveAssets,
    [switch]$Yes
)

$ErrorActionPreference = "Stop"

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
    $ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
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
if (-not (Test-Path $GameDir)) {
    throw "Game directory not found: $GameDir"
}

$AutoBackup = Join-Path $GameDir ".hyperrender-backup"
if (-not $BackupDir -and (Test-Path $AutoBackup)) {
    $BackupDir = $AutoBackup
}

Write-Host "Target s&box folder: $GameDir" -ForegroundColor Cyan
if (-not $Yes) {
    $confirm = Read-Host "Uninstall sbox-hyperrender and restore stock files? [y/N]"
    if ($confirm -notin @("y", "Y", "yes", "YES")) {
        Write-Host "Cancelled." -ForegroundColor Yellow
        exit 0
    }
}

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

# 3. Restore overwritten files from automatic backup (or custom -BackupDir)
if ($BackupDir -and (Test-Path $BackupDir)) {
    Write-Host "Restoring stock managed DLLs, menu addon, and hud_composite shader from $BackupDir ..." -ForegroundColor Cyan
    if (Test-Path (Join-Path $BackupDir "bin\managed")) {
        Copy-Item -Force (Join-Path $BackupDir "bin\managed\*.dll") (Join-Path $GameDir "bin\managed\")
    }
    if (Test-Path (Join-Path $BackupDir "addons\menu\.bin")) {
        Copy-Item -Force (Join-Path $BackupDir "addons\menu\.bin\*") (Join-Path $GameDir "addons\menu\.bin\")
    }
    $HudRel = "addons\sandbox\Assets\shaders\hud_composite.shader_c"
    if (Test-Path (Join-Path $BackupDir $HudRel)) {
        Copy-Item -Force (Join-Path $BackupDir $HudRel) (Join-Path $GameDir $HudRel)
    }
    if (Test-Path (Join-Path $BackupDir "win64-stock")) {
        Write-Host "Restoring original stock bin\win64\ native DLLs & sbox-launcher.exe..." -ForegroundColor Cyan
        Copy-Item -Recurse -Force (Join-Path $BackupDir "win64-stock\*") $GameDir
    }
    if ($BackupDir -eq $AutoBackup) {
        Remove-Item -Recurse -Force $AutoBackup
    }
    Write-Host "[OK] Restored stock files and cleaned up backup." -ForegroundColor Green
} else {
    Write-Host "[INFO] No .hyperrender-backup found. To restore stock bin\managed\*.dll, menu addon, and shader:" -ForegroundColor Yellow
    Write-Host "       Run Steam 'Verify integrity of game files' (or delete the staged folder)." -ForegroundColor Yellow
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
