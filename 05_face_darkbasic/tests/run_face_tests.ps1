# Builds the window and runs its tests. Exit code 0 = all passed.
#   run_face_tests.ps1 -Out <folder> [-SkipFlash] [-SkipSweep] [-SkipE2E] [-Kit <GUI kit>]
# The window appears on screen for a few seconds at a time.
param(
    [Parameter(Mandatory = $true)][string]$Out,
    [string]$Kit = "",
    [switch]$SkipFlash,
    [switch]$SkipSweep,
    [switch]$SkipE2E,
    [string]$ClapInclude = $env:CLAP_INCLUDE,
    [string]$Fbc = "C:\FreeBASIC-1.10.1-winlibs-gcc-9.3.0\fbc64.exe",
    [string]$Python = "python"
)
$ErrorActionPreference = "Stop"
$FACE = Split-Path -Parent $PSScriptRoot
$CHIMERA = Split-Path -Parent $FACE
if ($Kit -eq "") { $Kit = Join-Path $CHIMERA "06_gui_assets\CHIMERA_GUI_v1.2" }
$env:PATH = "C:\msys64\mingw64\bin;" + $env:PATH
New-Item -ItemType Directory -Force $Out | Out-Null
$Out = (Resolve-Path $Out).Path
$env:LOCALAPPDATA = Join-Path $Out "localappdata"
New-Item -ItemType Directory -Force $env:LOCALAPPDATA | Out-Null
$gates = New-Object System.Collections.ArrayList
function Gate([string]$name, [bool]$ok, [string]$note) {
    [void]$gates.Add([pscustomobject]@{ Gate = $name; Result = $(if ($ok) { "PASS" } else { "FAIL" }); Note = $note })
    Write-Host ("[{0}] {1}  {2}" -f $(if ($ok) { "PASS" } else { "FAIL" }), $name, $note)
}
function Q([string]$s) { return '"' + $s + '"' }
function Run-Exe([string]$exe, [string[]]$arguments, [string]$cwd, [string]$log, [int]$ms) {
    $p = Start-Process $exe -ArgumentList $arguments -WorkingDirectory $cwd -NoNewWindow -PassThru -RedirectStandardOutput $log
    $null = $p.Handle      # PowerShell 5.1: without touching the handle now, ExitCode comes back empty
    if (-not $p.WaitForExit($ms)) { try { $p.Kill() } catch {}; Add-Content $log "TIMEOUT after $ms ms"; return 124 }
    $p.WaitForExit()
    return $p.ExitCode
}
function Kill-Faces { Get-Process CHIMERA_gui, tip_sweep -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Out, [StringComparison]::OrdinalIgnoreCase) } | Stop-Process -Force -ErrorAction SilentlyContinue }
function Short([string]$p) { $fso = New-Object -ComObject Scripting.FileSystemObject; return $fso.GetFolder($p).ShortPath }

# ------------------------------------------------------------------ 1. compile + stage
$bundle = @(Get-Content (Join-Path $FACE "runtime_bundle.txt") | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' } | ForEach-Object { , ($_ -split "`t") })
function Stage([string]$dir) {
    New-Item -ItemType Directory -Force $dir | Out-Null
    foreach ($b in $bundle) { Copy-Item (Join-Path $b[1] $b[0]) $dir -Force }
    $g = Join-Path $dir "gui"; if (Test-Path $g) { Remove-Item -Recurse -Force $g }
    New-Item -ItemType Directory -Force $g | Out-Null
    Copy-Item -Recurse (Join-Path $Kit "1x") $g
    $layers = Join-Path $g "1x\body\layers"; if (Test-Path $layers) { Remove-Item -Recurse -Force $layers }
}
$run = Join-Path $Out "run"; $runp = Join-Path $Out "run_probe"
Stage $run; Stage $runp
$work = Join-Path $Out "build"; New-Item -ItemType Directory -Force $work | Out-Null
$workS = Short $work
$compile = Join-Path $FACE "tools\compile_face.ps1"
& powershell -NoProfile -ExecutionPolicy Bypass -File $compile -OutDir $run -WorkDir $workS *> (Join-Path $Out "compile_release.log")
Gate "compile release Face (headless DBPCompiler + LAA)" ($LASTEXITCODE -eq 0) "log: compile_release.log"
if ($LASTEXITCODE -ne 0) { Get-Content (Join-Path $Out "compile_release.log") | Select-Object -Last 15; exit 1 }
& powershell -NoProfile -ExecutionPolicy Bypass -File $compile -OutDir $runp -WorkDir $workS -Probe *> (Join-Path $Out "compile_probe.log")
Gate "compile probe Face (FACE_PROBE 1)" ($LASTEXITCODE -eq 0) "log: compile_probe.log"

# ------------------------------------------------------------------ 2. test tools
$bin = Join-Path $Out "bin"; New-Item -ItemType Directory -Force $bin | Out-Null
$t = Join-Path $FACE "tests"
& gcc -O1 -Wall -o (Join-Path $bin "face_harness.exe") (Join-Path $t "face_harness.c") -luser32 -lgdi32 -lpsapi -lwinmm -ldwmapi
$ok1 = $LASTEXITCODE -eq 0
& gcc -O1 -Wall -o (Join-Path $bin "face_modules.exe") (Join-Path $t "face_modules.c") -lpsapi
$ok2 = $LASTEXITCODE -eq 0
$ok3 = $true
if (-not $SkipE2E) { & gcc -O2 -Wall -I $ClapInclude -o (Join-Path $bin "face_e2e.exe") (Join-Path $t "face_e2e.c") -luser32 -lgdi32; $ok3 = $LASTEXITCODE -eq 0 }
Gate "build test tools (gcc)" ($ok1 -and $ok2 -and $ok3) "face_harness, face_modules, face_e2e"

# ------------------------------------------------------------------ 3. runtime modules
$rc = Run-Exe (Join-Path $bin "face_modules.exe") @((Q $run), (Q (Join-Path $Out "modules_loaded.txt"))) $run (Join-Path $Out "face_modules.log") 90000
Kill-Faces
$loaded = @(Get-Content (Join-Path $Out "modules_loaded.txt") -ErrorAction SilentlyContinue | ForEach-Object { ($_ -split "`t")[0].ToLower() } | Sort-Object)
$listed = @($bundle | ForEach-Object { $_[0].ToLower() } | Sort-Object)
$same = ($loaded.Count -gt 0) -and ((Compare-Object $loaded $listed | Measure-Object).Count -eq 0)
Gate "runtime: every DBPro DLL from the exe folder, none from dbpdata" ($rc -eq 0) "face_modules.log"
Gate "runtime: the loaded set = runtime_bundle.txt" $same ("loaded {0}, listed {1}" -f $loaded.Count, $listed.Count)

# ------------------------------------------------------------------ 4. harness scenarios
$snap = Join-Path $FACE "results\shm_snapshot.bin"
$scen = @("float", "embed", "dpi150", "frame", "pid", "hb", "close")
if (-not $SkipFlash) { $scen += "flash" }
foreach ($s in $scen) {
    $log = Join-Path $Out "harness_$s.log"
    $rc = Run-Exe (Join-Path $bin "face_harness.exe") @((Q $run), $s, (Q $snap)) $Out $log 240000
    Kill-Faces
    $nf = @(Select-String -Path $log -Pattern '^RESULT FAIL' -ErrorAction SilentlyContinue).Count
    $np = @(Select-String -Path $log -Pattern '^RESULT PASS' -ErrorAction SilentlyContinue).Count
    Gate "face_harness $s" ($rc -eq 0) "$np passed, $nf failed (harness_$s.log)"
}
$log = Join-Path $Out "harness_mouse.log"
$rc = Run-Exe (Join-Path $bin "face_harness.exe") @((Q $runp), "mouse", (Q $snap)) $Out $log 240000
Kill-Faces
$nf = @(Select-String -Path $log -Pattern '^RESULT FAIL' -ErrorAction SilentlyContinue).Count
$np = @(Select-String -Path $log -Pattern '^RESULT PASS' -ErrorAction SilentlyContinue).Count
Gate "face_harness mouse (probe build)" ($rc -eq 0) "$np passed, $nf failed (harness_mouse.log)"

# ------------------------------------------------------------------ 5. screenshot vs face_preview.py
$cmp = Join-Path $Out "compare"
& $Python -I (Join-Path $t "compare_shot.py") $Kit (Join-Path $FACE "chimera_layout.dba") (Join-Path $run "shot_shm.bin") (Join-Path $run "shot_client.bmp") $cmp *> (Join-Path $Out "compare_shot.log")
$rcc = $LASTEXITCODE
$mad = (Select-String -Path (Join-Path $Out "compare_shot.log") -Pattern 'mean \|diff\| whole panel: ([\d.]+)' | Select-Object -First 1)
Gate "screenshot vs face_preview.py" ($rcc -eq 0) ("{0} (compare_shot.log, compare\diff.png)" -f $(if ($mad) { $mad.Matches[0].Value } else { "no result" }))

# ------------------------------------------------------------------ 5b. TIMER() negative
# the release Face with a winmm.dll beside it that adds 2^31 to timeGetTime (tests\winmm_timer_shift.c):
# what a machine shows after 24.86 days of uptime. The knobs must still follow the plugin's values.
$fbBin = Join-Path (Split-Path -Parent $Fbc) "bin\win32"
$fbLib = Join-Path (Split-Path -Parent $Fbc) "lib\win32\libkernel32.dll.a"
$tw = Join-Path $Out "timer"; Stage $tw
Copy-Item (Join-Path $run "CHIMERA_gui.exe") $tw -Force
$real = Join-Path $env:WINDIR "SysWOW64\winmm.dll"
Copy-Item $real (Join-Path $tw "winmm_real.dll") -Force
$def = @("LIBRARY winmm", "EXPORTS")
foreach ($l in @(& objdump -p $real)) { if ($l -match '^\s+\[\s*\d+\] \+base\[\s*\d+\]\s+[0-9a-f]{4} (\S+)') { $def += $(if ($Matches[1] -eq "timeGetTime") { "  timeGetTime=my_timeGetTime@0" } else { "  $($Matches[1])=winmm_real.$($Matches[1])" }) } }
Set-Content -Encoding ascii (Join-Path $tw "winmm.def") $def
$oldPath = $env:PATH; $env:PATH = "$fbBin;" + $env:PATH
Push-Location $tw
& (Join-Path $fbBin "gcc.exe") -m32 -c -O1 (Join-Path $t "winmm_timer_shift.c") -o winmm_timer_shift.o
$okw = $LASTEXITCODE -eq 0
& (Join-Path $fbBin "ld.exe") -m i386pe --shared -e "_DllMainCRTStartup@12" --enable-stdcall-fixup -o winmm.dll winmm_timer_shift.o winmm.def $fbLib
$okw = $okw -and ($LASTEXITCODE -eq 0)
Pop-Location; $env:PATH = $oldPath
$rc = 1; $rcc = 1
if ($okw) {
    $rc = Run-Exe (Join-Path $bin "face_harness.exe") @((Q $tw), "float", (Q $snap)) $Out (Join-Path $Out "harness_timer.log") 240000
    Kill-Faces
    & $Python -I (Join-Path $t "compare_shot.py") $Kit (Join-Path $FACE "chimera_layout.dba") (Join-Path $tw "shot_shm.bin") (Join-Path $tw "shot_client.bmp") (Join-Path $Out "compare_timer") *> (Join-Path $Out "compare_timer.log")
    $rcc = $LASTEXITCODE
}
Gate "TIMER() negative (24.86+ days of uptime): knobs follow the plugin" ($okw -and $rc -eq 0 -and $rcc -eq 0) "shim built $okw, harness rc $rc, compare_shot rc $rcc (harness_timer.log, compare_timer.log)"

# ------------------------------------------------------------------ 6. tooltip sweep
if (-not $SkipSweep) {
    $tip = Join-Path $Out "tip"; New-Item -ItemType Directory -Force $tip | Out-Null
    $ts = Join-Path $t "tip_sweep.py"
    & $Python -I $ts gen $tip | Out-Null
    & $Python -I $ts dba (Join-Path $FACE "CHIMERA_gui.dba") $tip | Out-Null
    & $Python -I $ts fbref (Join-Path $CHIMERA "04_spine_freebasic\src\chimera.bas") $tip | Out-Null
    foreach ($b in $bundle) { Copy-Item (Join-Path $b[1] $b[0]) $tip -Force }
    & powershell -NoProfile -ExecutionPolicy Bypass -File $compile -OutDir $tip -WorkDir $workS -Source (Join-Path $tip "tip_sweep.dba") -ExeName tip_sweep.exe *> (Join-Path $Out "compile_tip.log")
    $okc = $LASTEXITCODE -eq 0
    Push-Location $tip; & $Fbc -w all host_ref.bas *> (Join-Path $Out "fbc_host_ref.log"); $okf = $LASTEXITCODE -eq 0; Pop-Location
    $tmp = Join-Path $tip "tmp"; New-Item -ItemType Directory -Force $tmp | Out-Null
    $oldT = $env:TEMP; $oldTmp = $env:TMP; $env:TEMP = $tmp; $env:TMP = $tmp
    if (Test-Path (Join-Path $tip "face_out.txt")) { Remove-Item (Join-Path $tip "face_out.txt") }
    $p = Start-Process (Join-Path $tip "tip_sweep.exe") -WorkingDirectory $tip -PassThru
    if (-not $p.WaitForExit(170000)) { try { $p.Kill() } catch {} }
    $env:TEMP = $oldT; $env:TMP = $oldTmp
    $rch = Run-Exe (Join-Path $tip "host_ref.exe") @((Q (Join-Path $tip "sweep_face.bin")), (Q (Join-Path $tip "host_fb.txt"))) $tip (Join-Path $Out "host_ref.log") 120000
    & $Python -I $ts compare $tip (Join-Path $FACE "chimera_layout.dba") *> (Join-Path $Out "tip_sweep.log")
    $rcs = $LASTEXITCODE
    $line = Select-String -Path (Join-Path $Out "tip_sweep.log") -Pattern 'tooltip sweep:' | Select-Object -First 1
    Gate "tooltip sweep vs the Spine's param_text" ($okc -and $okf -and $rch -eq 0 -and $rcs -eq 0) $(if ($line) { $line.Line } else { "see tip_sweep.log" })
}

# ------------------------------------------------------------------ 7. end to end with the real Spine
if (-not $SkipE2E) {
    $sp = Join-Path $Out "spine_src"; New-Item -ItemType Directory -Force $sp | Out-Null
    Copy-Item (Join-Path $CHIMERA "04_spine_freebasic\src\*") $sp -Force
    $e2e = Join-Path $Out "e2e"; Stage $e2e
    Copy-Item (Join-Path $run "CHIMERA_gui.exe") $e2e -Force
    Copy-Item (Join-Path $CHIMERA "08_bin\CHIMERA\CHIMERA_dsp.dll") $e2e -Force
    Push-Location $sp
    & $Fbc -dll -O 2 -w all chimera.bas -x (Join-Path $e2e "CHIMERA.clap") -Wl "clap_exports.def,--dynamicbase,--nxcompat,--high-entropy-va" -strip *> (Join-Path $Out "fbc_spine.log")
    $okb = $LASTEXITCODE -eq 0
    Pop-Location
    $rc = 1
    if ($okb) { $rc = Run-Exe (Join-Path $bin "face_e2e.exe") @((Q (Join-Path $e2e "CHIMERA.clap"))) $e2e (Join-Path $Out "face_e2e.log") 180000 }
    Kill-Faces
    Gate "face_e2e: real Spine + release Face (show, [X], reopen, destroy)" ($okb -and $rc -eq 0) "face_e2e.log (Brain: 08_bin CHIMERA_dsp.dll)"
}

Kill-Faces
$sum = Join-Path $Out "summary.txt"
$gates | Format-Table -AutoSize | Out-String -Width 250 | Set-Content -Encoding utf8 $sum
$failed = @($gates | Where-Object { $_.Result -eq "FAIL" }).Count
Add-Content -Encoding utf8 $sum ("{0} gates, {1} failed" -f $gates.Count, $failed)
Write-Host ("`n{0} gates, {1} failed  (summary: {2})" -f $gates.Count, $failed, $sum)
if ($failed -gt 0) { exit 1 }
exit 0
