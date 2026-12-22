# Installs 08_bin to Common Files\CLAP\CHIMERA and Common Files\VST3\CHIMERA.vst3.
#   deploy_win64.ps1 -Elevate             asks for administrator rights
#   -NoPause                              do not wait for a key at the end
#   -IgnoreDuplicates                     allow a second CHIMERA elsewhere
# Replaces the old files. Log: 07_build\last_deploy.log
param([switch]$NoPause, [switch]$Elevate, [switch]$Elevated, [switch]$IgnoreDuplicates)
$ErrorActionPreference = "Stop"
$BUILD   = $PSScriptRoot
$ROOT    = Split-Path $BUILD -Parent
$BIN     = Join-Path $ROOT "08_bin"
$SRC     = Join-Path $BIN "CHIMERA"
$SRCV3   = Join-Path $BIN "CHIMERA.vst3"
$CLAPDIR = "C:\Program Files\Common Files\CLAP"
$VST3DIR = "C:\Program Files\Common Files\VST3"
$TARGET  = Join-Path $CLAPDIR "CHIMERA"
$TARGETV3 = Join-Path $VST3DIR "CHIMERA.vst3"
$LOG     = Join-Path $BUILD "last_deploy.log"
function Say($m) { Write-Host ("== " + $m) -ForegroundColor Cyan }

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
           ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
    if (-not $Elevate) {
        Write-Host "deploy_win64.ps1 needs administrator rights (it writes to C:\Program Files\Common Files)." -ForegroundColor Red
        Write-Host "Run it from an elevated PowerShell, or add -Elevate to be asked through UAC. Nothing was changed."
        exit 1
    }
    Write-Host "Elevation required - accept the UAC prompt." -ForegroundColor Yellow
    $a = @("-ExecutionPolicy", "Bypass", "-NoProfile", "-File", ('"' + $MyInvocation.MyCommand.Path + '"'), "-Elevated")
    if ($NoPause) { $a += "-NoPause" }
    if ($IgnoreDuplicates) { $a += "-IgnoreDuplicates" }
    Remove-Item $LOG -Force -ErrorAction SilentlyContinue
    try { $p = Start-Process powershell -Verb RunAs -Wait -PassThru -ArgumentList $a }
    catch { Write-Host "UAC was declined - nothing was changed." -ForegroundColor Red; exit 1 }
    if (Test-Path $LOG) { Get-Content $LOG }
    if (Select-String -Path $LOG -Pattern "^DEPLOY OK" -Quiet -ErrorAction SilentlyContinue) { exit 0 } else { exit 1 }
}

function Get-Tree([string]$dir) {
    # relative path -> SHA-256 of every file below $dir
    $h = @{}
    Get-ChildItem $dir -Recurse -File | ForEach-Object {
        $h[$_.FullName.Substring($dir.Length + 1)] = (Get-FileHash $_.FullName -Algorithm SHA256).Hash
    }
    return $h
}
function Compare-Trees([hashtable]$want, [hashtable]$got) {
    $bad = @()
    foreach ($k in $want.Keys) {
        if (-not $got.ContainsKey($k)) { $bad += "missing $k" }
        elseif ($got[$k] -ne $want[$k]) { $bad += "differs $k" }
    }
    foreach ($k in $got.Keys) { if (-not $want.ContainsKey($k)) { $bad += "extra $k" } }
    return $bad
}

Start-Transcript -Path $LOG -Force | Out-Null
$code = 1
try {
    Write-Host "CHIMERA v2.1 deploy  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  user $env:USERNAME (elevated)"

    # ---- preflight: 08_bin complete and exactly what build_win64.ps1 staged --------------------
    Say "checking 08_bin against MANIFEST.txt"
    $man = Join-Path $BIN "MANIFEST.txt"
    foreach ($p in @($SRC, $SRCV3, $man, (Join-Path $SRC "CHIMERA.clap"), (Join-Path $SRC "CHIMERA_dsp.dll"),
                     (Join-Path $SRC "CHIMERA_gui.exe"), (Join-Path $SRC "dbprocore.dll"), (Join-Path $SRC "ngspice\libngspice-0.dll"),
                     (Join-Path $SRC "gui\1x\body\panel_background.png"), (Join-Path $SRCV3 "Contents\x86_64-win\CHIMERA.vst3"))) {
        if (-not (Test-Path $p)) { throw "08_bin incomplete, missing: $p - run 07_build\build_win64.ps1" }
    }
    $listed = @{}
    Get-Content $man | Where-Object { $_ -match '^([0-9A-F]{64})\s+\d+\s+(.+)$' } | ForEach-Object {
        if ($_ -match '^([0-9A-F]{64})\s+\d+\s+(.+)$') { $listed[$Matches[2].Trim()] = $Matches[1] }
    }
    $staged = @{}
    foreach ($d in @($SRC, $SRCV3)) {
        Get-ChildItem $d -Recurse -File | ForEach-Object { $staged[$_.FullName.Substring($BIN.Length + 1)] = (Get-FileHash $_.FullName -Algorithm SHA256).Hash }
    }
    $bad = Compare-Trees $listed $staged
    if ($listed.Count -eq 0 -or $bad.Count) { throw ("08_bin does not match MANIFEST.txt (" + ($bad -join "; ") + ") - re-run build_win64.ps1") }
    Write-Host "   $($staged.Count) files match the manifest"
    if (Get-ChildItem $SRC -Recurse -Filter "*.MISSING.txt") { throw "a .MISSING.txt placeholder is staged" }
    if (Test-Path (Join-Path $SRC "gui\2x")) { throw "gui\2x is staged (the Face is 1x-only)" }
    $b = [IO.File]::ReadAllBytes((Join-Path $SRC "CHIMERA_gui.exe"))
    $pe = [BitConverter]::ToInt32($b, 0x3C)
    if (([BitConverter]::ToUInt16($b, $pe + 22) -band 0x20) -eq 0) { throw "CHIMERA_gui.exe is not LARGEADDRESSAWARE - re-run build_win64.ps1" }

    # ---- nothing may have CHIMERA loaded -------------------------------------------------------
    Say "checking for running processes that use CHIMERA"
    $users = @()
    foreach ($pr in Get-Process) {
        if ($pr.Id -eq $PID) { continue }
        $hit = $null
        try {
            if ($pr.ProcessName -eq "CHIMERA_gui") { $hit = "CHIMERA_gui.exe" }
            else {
                $m = $pr.Modules | Where-Object { $_.ModuleName -match '^CHIMERA(\.clap|\.vst3|_dsp\.dll)$' -or
                                                  ($_.FileName -and ($_.FileName.StartsWith($TARGET, [StringComparison]::OrdinalIgnoreCase) -or
                                                                      $_.FileName.StartsWith($TARGETV3, [StringComparison]::OrdinalIgnoreCase))) } |
                     Select-Object -First 1
                if ($m) { $hit = $m.FileName }
            }
        } catch {}
        if ($hit) { $users += ("{0} (pid {1}): {2}" -f $pr.ProcessName, $pr.Id, $hit) }
    }
    if ($users.Count) { throw ("CHIMERA is in use - close these first: " + ($users -join "; ")) }
    $daws = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -match '^(FL64|FL|Cakewalk|Ableton Live.*|reaper|Bitwig Studio|BitwigStudio|Studio One|Cubase.*|Nuendo.*|Ardour.*|Waveform.*)$' } |
              ForEach-Object { "$($_.ProcessName) (pid $($_.Id))" })
    if ($daws.Count) { Write-Warning ("a DAW is running without CHIMERA loaded: " + ($daws -join ", ") + " - rescan its plugins after the deploy") }
    else { Write-Host "   no process uses CHIMERA, no DAW running" }

    # ---- one copy only ---------------------------------------------------------------------------
    $dups = @()
    if (Test-Path $CLAPDIR) { $dups += @(Get-ChildItem $CLAPDIR -Recurse -Filter "CHIMERA.clap" -ErrorAction SilentlyContinue | Where-Object { -not $_.FullName.StartsWith($TARGET + "\", [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { $_.FullName }) }
    if (Test-Path $VST3DIR) { $dups += @(Get-ChildItem $VST3DIR -Recurse -Filter "CHIMERA.vst3" -ErrorAction SilentlyContinue | Where-Object { -not $_.FullName.StartsWith($TARGETV3, [StringComparison]::OrdinalIgnoreCase) } | ForEach-Object { $_.FullName }) }
    $userClap = Join-Path $env:LOCALAPPDATA "Programs\Common\CLAP"
    if (Test-Path $userClap) { $dups += @(Get-ChildItem $userClap -Recurse -Filter "CHIMERA.clap" -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName }) }
    if ($dups.Count) {
        $msg = "another CHIMERA is installed: " + ($dups -join "; ")
        if ($IgnoreDuplicates) { Write-Warning ($msg + " (kept: -IgnoreDuplicates)") } else { throw ($msg + " - remove it, or re-run with -IgnoreDuplicates") }
    }

    # ---- install: delete, copy ---------------------------------------------------------------------
    foreach ($pair in @(@($SRC, $TARGET, $CLAPDIR), @($SRCV3, $TARGETV3, $VST3DIR))) {
        $from = $pair[0]; $to = $pair[1]
        Say "installing $to"
        if (Test-Path $to) {
            $old = @(Get-ChildItem $to -Recurse -File).Count
            try { Remove-Item $to -Recurse -Force } catch { throw "cannot remove the old $to (a file is in use - close your DAW): $($_.Exception.Message)" }
            Write-Host "   removed the previous install ($old files)"
        }
        New-Item -ItemType Directory -Force -Path $pair[2] | Out-Null
        Copy-Item $from $pair[2] -Recurse -Force
    }

    # ---- verify every file by hash ---------------------------------------------------------------
    Say "verifying (SHA-256, file by file)"
    foreach ($pair in @(@($SRC, $TARGET), @($SRCV3, $TARGETV3))) {
        $bad = Compare-Trees (Get-Tree $pair[0]) (Get-Tree $pair[1])
        if ($bad.Count) { throw ("verification failed for " + $pair[1] + ": " + ($bad -join "; ")) }
        Write-Host ("   {0}: {1} files identical to 08_bin" -f $pair[1], @(Get-ChildItem $pair[1] -Recurse -File).Count)
    }
    Get-ChildItem $TARGET -File | Select-Object Name, Length, LastWriteTime | Format-Table -AutoSize | Out-String | Write-Host
    Write-Host "FL Studio: Options > Manage plugins > Find more plugins (rescan), then add CHIMERA (CLAP)." -ForegroundColor Yellow
    Write-Host "VST3 hosts (Cakewalk...): rescan VST3 plugins; CHIMERA.vst3 loads the CLAP install above." -ForegroundColor Yellow
    Write-Host "At run time each user's ngspice slot copies go to %LOCALAPPDATA%\Vanishing Crystals\CHIMERA\slots (about 15 MB per slot; safe to delete when no DAW runs)."
    Write-Host "DEPLOY OK"
    $code = 0
} catch {
    Write-Host ("DEPLOY FAILED: " + $_.Exception.Message) -ForegroundColor Red
    $code = 1
}
Stop-Transcript | Out-Null
if ($Elevated -and -not $NoPause) { Write-Host "`nPress Enter to close..."; [void][Console]::ReadLine() }
exit $code
