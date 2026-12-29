# SPDX-License-Identifier: MIT
# One-click auto-installer for sbox-hyperrender (Windows x64).
# 1) Auto-detects Steam s&box (via libraryfolders.vdf).
# 2) Backs up ONLY overwritten files into <GameDir>\.hyperrender-backup\.
# 3) If Steam's native bin\win64\ ABI does not match c074d7729 (e.g. Steam 26.12.26, which crashes with 0xc0000005),
#    automatically downloads the matching c074d7729 runtime binaries directly from Facepunch's official public
#    R2 feed (https://artifacts.sbox.game) after backing up the originals to .hyperrender-backup\win64-stock\.
# 4) Disables bin\win64\managed (R2R), overlays HyperRender files, and drops Uninstall-HyperRender.bat in <GameDir>\.

[CmdletBinding()]
param(
    [string]$GameDir = "",
    [switch]$SkipNativeMatch,
    [switch]$Yes
)

$ErrorActionPreference = "Stop"
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ReleaseRepo = "VanitasFR/sbox-hyperrender"
$ReleaseTag = "v1.0.0-pre.2"
$ZipName = "sbox-hyperrender-$ReleaseTag-win64.zip"
$BaseCommit = "c074d7729f51d877097468c0a2936fce4309c40f"
$ArtifactsBase = "https://artifacts.sbox.game"
$ExpectedEngine2Size = 22038864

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

function Sync-MatchingWin64Runtime([string]$TargetDir, [string]$BackupDir) {
    Write-Host "[ABI] Fetching Facepunch official public manifest for $BaseCommit ..." -ForegroundColor Cyan
    $manifestUrl = "$ArtifactsBase/manifests/$BaseCommit.json"
    $manifest = Invoke-RestMethod -Uri $manifestUrl -UseBasicParsing
    $wanted = $manifest.files | Where-Object {
        (($_.path -like "game/bin/win64/*") -and ($_.path -notlike "game/bin/win64/logs/*") -and ($_.path -notlike "*.exp") -and ($_.path -notlike "*.lib")) -or
        ($_.path -eq "game/sbox-launcher.exe")
    }

    $stockBackupRoot = Join-Path $BackupDir "win64-stock"
    $total = $wanted.Count
    $idx = 0
    $downloaded = 0
    foreach ($entry in $wanted) {
        $idx++
        $rel = $entry.path.Substring(5) -replace '/', '\'
        $dest = Join-Path $TargetDir $rel
        $wantSize = [long]$entry.size
        $wantHash = ([string]$entry.sha256).ToLowerInvariant()

        $needsDl = $true
        if (Test-Path $dest) {
            $fi = Get-Item $dest
            if ($fi.Length -eq $wantSize) {
                $curHash = (Get-FileHash -Path $dest -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($curHash -eq $wantHash) { $needsDl = $false }
            }
        }
        if (-not $needsDl) { continue }

        # Back up original stock file before replacing (once)
        if (Test-Path $dest) {
            $bak = Join-Path $stockBackupRoot $rel
            if (-not (Test-Path $bak)) {
                New-Item -ItemType Directory -Force -Path (Split-Path -Parent $bak) | Out-Null
                Copy-Item -Force $dest $bak
            }
        }

        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $dest) | Out-Null
        $tmp = "$dest.hrtmp"
        Write-Host ("  [{0}/{1}] Downloading {2} ({3:N1} MB)" -f $idx, $total, $rel, ($wantSize / 1MB))
        Invoke-WebRequest -Uri "$ArtifactsBase/artifacts/$wantHash" -OutFile $tmp -UseBasicParsing
        $gotHash = (Get-FileHash -Path $tmp -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($gotHash -ne $wantHash) {
            Remove-Item -Force $tmp -ErrorAction SilentlyContinue
            throw "SHA-256 mismatch downloading $rel"
        }
        Move-Item -Force $tmp $dest
        $downloaded++
    }
    Write-Host "[OK] Synced $downloaded matching c074d7729 win64 native file(s) from artifacts.sbox.game." -ForegroundColor Green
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

$Engine2 = Join-Path $GameDir "bin\win64\engine2.dll"
$NeedsNativeSync = $false
if ((Test-Path $Engine2) -and -not $SkipNativeMatch) {
    $sz = (Get-Item $Engine2).Length
    if ($sz -ne $ExpectedEngine2Size) {
        $NeedsNativeSync = $true
        Write-Host "[INFO] engine2.dll size ($sz B) differs from c074d7729 ($ExpectedEngine2Size B) — this causes 0xc0000005 if mismatched." -ForegroundColor Yellow
        Write-Host "       Installer will auto-back up originals and fetch matching c074d7729 win64 DLLs from artifacts.sbox.game (~450 MB)." -ForegroundColor Yellow
    } else {
        Write-Host "[OK] Matched c074d7729 engine2.dll ($sz B)." -ForegroundColor Green
    }
}

if (-not $Yes) {
    $confirm = Read-Host "Install sbox-hyperrender $ReleaseTag into this folder? (Original files are backed up automatically) [y/N]"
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
    if (Get-Command gh -ErrorAction SilentlyContinue) {
        gh release download $ReleaseTag -R $ReleaseRepo -p $ZipName -D $TempDir --clobber
    } else {
        $Url = "https://github.com/$ReleaseRepo/releases/download/$ReleaseTag/$ZipName"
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
        Write-Host "[1/5] Creating backup at $BackupDir ..." -ForegroundColor Cyan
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
        Write-Host "[OK] Managed/menu/shader backup created." -ForegroundColor Green
    } else {
        Write-Host "[KEEP] Existing backup found at $BackupDir (leaving untouched)." -ForegroundColor DarkGray
    }

    # 2. Match win64 native ABI (prevents 0xc0000005 / tier0.dll crash on Steam 26.12.26!)
    if ($NeedsNativeSync) {
        Write-Host "[2/5] Syncing matching c074d7729 win64 native binaries from Facepunch R2..." -ForegroundColor Cyan
        Sync-MatchingWin64Runtime -TargetDir $GameDir -BackupDir $BackupDir
    } else {
        Write-Host "[2/5] Native win64 ABI already matches (or skipped)." -ForegroundColor DarkGray
    }

    # 3. Disable stock ReadyToRun images so sbox.exe loads HyperRender IL DLLs from bin\managed\
    $R2RStock = Join-Path $GameDir "bin\win64\managed"
    $R2RDisabled = Join-Path $GameDir "bin\win64\managed.stock-r2r-disabled"
    if (Test-Path $R2RStock) {
        if (Test-Path $R2RDisabled) { Remove-Item -Recurse -Force $R2RDisabled }
        Move-Item -Path $R2RStock -Destination $R2RDisabled
        Write-Host "[3/5] Disabled stock ReadyToRun cache (bin\win64\managed -> managed.stock-r2r-disabled)." -ForegroundColor Green
    } else {
        Write-Host "[3/5] ReadyToRun cache already disabled." -ForegroundColor DarkGray
    }

    # 4. Copy HyperRender payload
    Write-Host "[4/5] Installing HyperRender files..." -ForegroundColor Cyan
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

    # 5. Drop 1-click uninstaller right into GameDir
    Write-Host "[5/5] Installing 1-click uninstaller..." -ForegroundColor Cyan
    foreach ($u in @("Uninstall-HyperRender.bat", "uninstall_windows.ps1")) {
        $srcU = Join-Path $PayloadDir $u
        if (-not (Test-Path $srcU)) { $srcU = Join-Path $ScriptDir $u }
        if (Test-Path $srcU) {
            Copy-Item -Force $srcU (Join-Path $GameDir $u)
        }
    }

    Write-Host ""
    Write-Host "sbox-hyperrender $ReleaseTag installed successfully!" -ForegroundColor Green
    Write-Host "  - Launch: $GameDir\sbox.exe (or Steam Play)"
    Write-Host "  - Uninstall anytime: double-click $GameDir\Uninstall-HyperRender.bat"
}
finally {
    if ($TempDir -and (Test-Path $TempDir)) {
        Remove-Item -Recurse -Force $TempDir
    }
}
