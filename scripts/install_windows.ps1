# SPDX-License-Identifier: MIT
# One-click auto-installer for sbox-hyperrender (Windows x64).
# Works on BOTH Windows PowerShell 5.1 and PowerShell 7+.
# Uses parallel curl.exe (up to 12 concurrent downloads) for fast R2 & GitHub downloads.

[CmdletBinding()]
param(
    [string]$GameDir = "",
    [int]$MaxParallel = 12,
    [switch]$SkipNativeMatch,
    [switch]$Yes
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue" # Eliminates PowerShell 5.1's massive progress-bar slowdown

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$ReleaseRepo = "VanitasFR/sbox-hyperrender"
$ReleaseTag = "v1.0.0-pre.2"
$ZipName = "sbox-hyperrender-$ReleaseTag-win64.zip"
$BaseCommit = "c074d7729f51d877097468c0a2936fce4309c40f"
$ArtifactsBase = "https://artifacts.sbox.game"
$ExpectedEngine2Size = 22038864

$CurlExe = ""
$curlCmd = Get-Command curl.exe -ErrorAction SilentlyContinue
if ($curlCmd) { $CurlExe = $curlCmd.Source }

function Fast-DownloadFile([string]$Url, [string]$OutFile) {
    if ($CurlExe) {
        & $CurlExe -fSL --retry 2 --retry-delay 1 -o $OutFile $Url
        if ($LASTEXITCODE -ne 0) {
            throw "curl.exe failed ($LASTEXITCODE) downloading $Url"
        }
    } else {
        Invoke-WebRequest -Uri $Url -OutFile $OutFile -UseBasicParsing
    }
}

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

function Sync-MatchingWin64Runtime([string]$TargetDir, [string]$BackupDir, [int]$Workers) {
    Write-Host "[ABI] Fetching Facepunch official public manifest for $BaseCommit ..." -ForegroundColor Cyan
    $manifestTmp = Join-Path ([System.IO.Path]::GetTempPath()) ("sbox-manifest-" + [Guid]::NewGuid().ToString("N") + ".json")
    try {
        Fast-DownloadFile "$ArtifactsBase/manifests/$BaseCommit.json" $manifestTmp
        $manifest = Get-Content -Path $manifestTmp -Raw | ConvertFrom-Json
    }
    finally {
        Remove-Item -Force $manifestTmp -ErrorAction SilentlyContinue
    }

    $wanted = @($manifest.files | Where-Object {
        (($_.path -like "game/bin/win64/*") -and ($_.path -notlike "game/bin/win64/logs/*") -and ($_.path -notlike "*.exp") -and ($_.path -notlike "*.lib")) -or
        ($_.path -eq "game/sbox-launcher.exe")
    })

    $stockBackupRoot = Join-Path $BackupDir "win64-stock"
    $queue = New-Object System.Collections.Generic.List[object]
    $totalBytes = [long]0

    Write-Host "[ABI] Checking $($wanted.Count) runtime file(s)..." -ForegroundColor Cyan
    foreach ($entry in $wanted) {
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
        $queue.Add([PSCustomObject]@{
            Rel      = $rel
            Dest     = $dest
            Tmp      = "$dest.hrtmp"
            Url      = "$ArtifactsBase/artifacts/$wantHash"
            WantSize = $wantSize
            WantHash = $wantHash
        })
        $totalBytes += $wantSize
    }

    if ($queue.Count -eq 0) {
        Write-Host "[OK] All c074d7729 win64 runtime files are already up to date." -ForegroundColor Green
        return
    }

    if ($Workers -lt 1) { $Workers = 1 }
    Write-Host ("[ABI] Downloading {0} file(s) ({1:N1} MB) with up to {2} parallel threads..." -f $queue.Count, ($totalBytes / 1MB), $Workers) -ForegroundColor Cyan
    $sw = [System.Diagnostics.Stopwatch]::StartNew()

    if ($CurlExe) {
        $active = New-Object System.Collections.Generic.List[object]
        $nextIdx = 0
        $doneCount = 0
        $failed = New-Object System.Collections.Generic.List[string]

        while ($nextIdx -lt $queue.Count -or $active.Count -gt 0) {
            while ($active.Count -lt $Workers -and $nextIdx -lt $queue.Count) {
                $item = $queue[$nextIdx]
                $nextIdx++
                $psi = New-Object System.Diagnostics.ProcessStartInfo
                $psi.FileName = $CurlExe
                $psi.Arguments = "-fsSL --retry 2 --retry-delay 1 -o `"$($item.Tmp)`" `"$($item.Url)`""
                $psi.UseShellExecute = $false
                $psi.CreateNoWindow = $true
                $proc = [System.Diagnostics.Process]::Start($psi)
                $active.Add([PSCustomObject]@{ Item = $item; Proc = $proc })
            }

            $stillRunning = New-Object System.Collections.Generic.List[object]
            foreach ($job in $active) {
                if (-not $job.Proc.HasExited) {
                    $stillRunning.Add($job)
                    continue
                }
                $item = $job.Item
                $exit = $job.Proc.ExitCode
                $job.Proc.Dispose()
                $doneCount++

                if ($exit -ne 0 -or -not (Test-Path $item.Tmp)) {
                    Remove-Item -Force $item.Tmp -ErrorAction SilentlyContinue
                    $failed.Add("$($item.Rel) (curl exit $exit)")
                    continue
                }
                $gotSize = (Get-Item $item.Tmp).Length
                if ($gotSize -ne $item.WantSize) {
                    Remove-Item -Force $item.Tmp -ErrorAction SilentlyContinue
                    $failed.Add("$($item.Rel) (size $gotSize != $($item.WantSize))")
                    continue
                }
                $gotHash = (Get-FileHash -Path $item.Tmp -Algorithm SHA256).Hash.ToLowerInvariant()
                if ($gotHash -ne $item.WantHash) {
                    Remove-Item -Force $item.Tmp -ErrorAction SilentlyContinue
                    $failed.Add("$($item.Rel) (sha256 mismatch)")
                    continue
                }
                Move-Item -Force $item.Tmp $item.Dest
                Write-Host ("  [{0}/{1}] OK {2} ({3:N1} MB)" -f $doneCount, $queue.Count, $item.Rel, ($item.WantSize / 1MB))
            }
            $active = $stillRunning
            if ($active.Count -gt 0) {
                Start-Sleep -Milliseconds 100
            }
        }

        if ($failed.Count -gt 0) {
            throw ("Failed downloading {0} file(s): {1}" -f $failed.Count, ($failed -join "; "))
        }
    } else {
        # Fallback when curl.exe is unavailable (progress bar disabled for speed)
        $doneCount = 0
        foreach ($item in $queue) {
            $doneCount++
            Write-Host ("  [{0}/{1}] Downloading {2} ({3:N1} MB)" -f $doneCount, $queue.Count, $item.Rel, ($item.WantSize / 1MB))
            Invoke-WebRequest -Uri $item.Url -OutFile $item.Tmp -UseBasicParsing
            $gotHash = (Get-FileHash -Path $item.Tmp -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($gotHash -ne $item.WantHash) {
                Remove-Item -Force $item.Tmp -ErrorAction SilentlyContinue
                throw "SHA-256 mismatch downloading $($item.Rel)"
            }
            Move-Item -Force $item.Tmp $item.Dest
        }
    }

    $sw.Stop()
    $mbPerSec = if ($sw.Elapsed.TotalSeconds -gt 0) { ($totalBytes / 1MB) / $sw.Elapsed.TotalSeconds } else { 0 }
    Write-Host ("[OK] Synced {0} c074d7729 win64 file(s) in {1:N1}s ({2:N1} MB/s)." -f $queue.Count, $sw.Elapsed.TotalSeconds, $mbPerSec) -ForegroundColor Green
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
        Write-Host "       Will back up originals and fetch matching c074d7729 win64 DLLs in parallel from artifacts.sbox.game (~450 MB)." -ForegroundColor Yellow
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

# Locate payload folder (either extracted alongside this script, or fast-download from GitHub Releases)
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
        Fast-DownloadFile "https://github.com/$ReleaseRepo/releases/download/$ReleaseTag/$ZipName" $ZipPath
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

    # 2. Match win64 native ABI in parallel (prevents 0xc0000005 / tier0.dll crash on Steam 26.12.26!)
    if ($NeedsNativeSync) {
        Write-Host "[2/5] Syncing matching c074d7729 win64 native binaries from Facepunch R2..." -ForegroundColor Cyan
        Sync-MatchingWin64Runtime -TargetDir $GameDir -BackupDir $BackupDir -Workers $MaxParallel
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
