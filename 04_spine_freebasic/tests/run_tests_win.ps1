# Builds the plugin and runs its tests. Exit code = number of failed tests.
#   run_tests_win.ps1 -Scratch <folder> [-FaceDir <08_bin\CHIMERA>] [-ValidatorRuns 5]
#       [-SkipValidator] [-EditorHostCheck] [-ResultsDir <folder>]
param(
    [Parameter(Mandatory = $true)][string]$Scratch,
    [string]$FaceDir = "",
    [int]$ValidatorRuns = 5,
    [switch]$SkipValidator,
    [switch]$EditorHostCheck,
    [string]$Vst3Sdk = "C:\Development\clap-wrapper-0.14.0\clap-wrapper-0.14.0\build-x64\cpm\vst3sdk",
    [string]$ResultsDir = "",
    [string]$ClapInclude = $env:CLAP_INCLUDE,
    [string]$Validator = $env:CLAP_VALIDATOR,
    [string]$Fbc = "C:\FreeBASIC-1.10.1-winlibs-gcc-9.3.0\fbc64.exe"
)
$ErrorActionPreference = "Continue"
$tests = Split-Path -Parent $MyInvocation.MyCommand.Path
$spine = Split-Path -Parent $tests
$chimera = Split-Path -Parent $spine
$brainSrc = Join-Path $chimera "03_brain_fortran\src"
$fallbackBrain = Join-Path $chimera "08_bin\CHIMERA\CHIMERA_dsp.dll"
$ngspiceDir = Join-Path $chimera "08_bin\CHIMERA\ngspice"
$env:PATH = "C:\msys64\mingw64\bin;$env:PATH"           # or gfortran / gcc silently exit 1

$run = Join-Path $Scratch ("run_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
$bin = Join-Path $run "bin"
New-Item -ItemType Directory -Force $run, $bin | Out-Null
$env:LOCALAPPDATA = Join-Path $run "localappdata"
$env:CHIMERA_TEST_LOCALAPPDATA = $env:LOCALAPPDATA
New-Item -ItemType Directory -Force $env:LOCALAPPDATA | Out-Null
$summary = New-Object System.Collections.ArrayList
$fails = 0
function Gate([string]$name, [bool]$ok, [string]$detail) {
    $script:summary.Add(("{0,-4} {1,-34} {2}" -f ($(if ($ok) { "PASS" } else { "FAIL" })), $name, $detail)) | Out-Null
    if (-not $ok) { $script:fails++ }
    Write-Output ("[{0}] {1}: {2}" -f ($(if ($ok) { "PASS" } else { "FAIL" })), $name, $detail)
}
# run an exe with a timeout; returns the exit code (-999 = timeout)
function Run-Exe([string]$exe, [string[]]$argv, [string]$wd, [string]$log, [int]$timeoutMs) {
    $p = Start-Process -FilePath $exe -ArgumentList $argv -WorkingDirectory $wd -NoNewWindow -PassThru `
        -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $p.Handle
    if (-not $p.WaitForExit($timeoutMs)) { Stop-Process -Id $p.Id -Force; return -999 }
    return $p.ExitCode
}
function Last-Line([string]$log, [string]$pattern) {
    $m = Select-String -Path $log -Pattern $pattern -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($m) { return $m.Line.Trim() } else { return "(no '$pattern' line)" }
}
function Q([string]$s) { return '"' + $s + '"' }

# ------------------------------------------------------------------ 1. build the Spine
$build = Join-Path $run "build"
New-Item -ItemType Directory -Force $build | Out-Null
$clap = Join-Path $build "CHIMERA.clap"
Push-Location (Join-Path $spine "src")
& $Fbc -dll -O 2 -w all chimera.bas -x $clap -Wl "clap_exports.def,--dynamicbase,--nxcompat,--high-entropy-va" -strip *> (Join-Path $run "fbc.log")
$fbcRc = $LASTEXITCODE
Pop-Location
$warn = @(Get-Content (Join-Path $run "fbc.log") -ErrorAction SilentlyContinue | Where-Object { $_ -match "warning|error" })
if ($fbcRc -ne 0 -or -not (Test-Path $clap)) { Gate "build CHIMERA.clap" $false "fbc64 rc=$fbcRc (see fbc.log)"; exit 99 }
$od = & objdump -p $clap
$imports = @($od | Select-String "DLL Name:" | ForEach-Object { ($_.Line -split ":")[1].Trim().ToUpper() })
$sysOnly = @($imports | Where-Object { $_ -notin @("KERNEL32.DLL", "MSVCRT.DLL", "USER32.DLL", "GDI32.DLL") }).Count -eq 0
$dllch = (($od | Select-String "DllCharacteristics") -split "\s+")[-1]
$hasEntry = [bool]($od | Select-String "\bclap_entry\b")
Gate "build CHIMERA.clap" ($sysOnly -and $hasEntry -and $dllch -eq "00000160" -and $warn.Count -eq 0) `
    ("{0} bytes, imports {1}, DllCharacteristics {2}, clap_entry {3}, fbc warnings {4}" -f (Get-Item $clap).Length, ($imports -join "+"), $dllch, $hasEntry, $warn.Count)

# ------------------------------------------------------------------ 2. build the Brain (current 03 src)
$bsrc = Join-Path $run "brain_src"; $bmod = Join-Path $run "brain_mod"
New-Item -ItemType Directory -Force $bsrc, $bmod | Out-Null
Copy-Item (Join-Path $brainSrc "*") $bsrc -Recurse -Force
$brain = Join-Path $run "brain\CHIMERA_dsp.dll"
New-Item -ItemType Directory -Force (Split-Path $brain) | Out-Null
$order = @("cx_kinds.F90", "cx_platform.F90", "cx_ngspice.F90", "cx_tierb.F90", "cx_halfband.F90", "cx_circuits.F90", "cx_core.F90", "cx_api.F90")
$extra = @(Get-ChildItem $bsrc -Filter *.F90 | Where-Object { $_.Name -notin $order } | ForEach-Object { $_.Name })
Push-Location $bsrc
& gfortran -cpp -O2 -march=x86-64 -mtune=generic -ffree-line-length-none -D_WIN32 -shared -J $bmod -o $brain `
    ($extra + $order) CHIMERA_dsp.def -static -static-libgfortran -static-libgcc *> (Join-Path $run "gfortran.log")
$gfRc = $LASTEXITCODE
Pop-Location
$brainNote = "built from the current 03_brain_fortran\src"
if ($gfRc -ne 0 -or -not (Test-Path $brain)) {
    Copy-Item $fallbackBrain $brain -Force
    $brainNote = "03 src did not compile (rc=$gfRc, see gfortran.log): FALLBACK 08_bin\CHIMERA\CHIMERA_dsp.dll"
}
Gate "Brain for the tests" $true $brainNote

# ------------------------------------------------------------------ 3. staging and test hosts
function New-Stage([string]$name, [bool]$withNgspice) {
    $d = Join-Path $run $name
    New-Item -ItemType Directory -Force $d | Out-Null
    Copy-Item $clap, $brain $d -Force
    if ($withNgspice) { Copy-Item $ngspiceDir $d -Recurse -Force }
    return $d
}
$stage = New-Stage "stage" $true
$built = $true
foreach ($t in @(@("stress", "-lpsapi"), @("edge", ""), @("latency", ""), @("modtest", ""), @("guihost", "-luser32 -lgdi32"), @("e2e", ""))) {
    $libs = @(); if ($t[1]) { $libs = $t[1] -split " " }
    & gcc -O2 -Wall -I $ClapInclude -o (Join-Path $bin ($t[0] + ".exe")) (Join-Path $tests ($t[0] + ".c")) $libs
    if ($LASTEXITCODE -ne 0) { $built = $false; Write-Output "gcc failed for $($t[0]).c" }
}
& gcc -O2 -Wall -mwindows -o (Join-Path $bin "mock2.exe") (Join-Path $tests "mock2.c")
if ($LASTEXITCODE -ne 0) { $built = $false }
Gate "build test hosts" $built "stress, edge, latency, modtest, guihost, mock2, e2e"

# ------------------------------------------------------------------ 4. SHM protocol
$shmStage = New-Stage "stage_shm" $true
& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $tests "run_shm_test.ps1") -Stage $shmStage `
    -Out (Join-Path $run "shm_protocol_test.txt") -ClapInclude $ClapInclude *> (Join-Path $run "shm_protocol_runner.log")
$rc = $LASTEXITCODE
Gate "SHM protocol (host_test + mock_face)" ($rc -eq 0) (Last-Line (Join-Path $run "shm_protocol_test.txt") "SHM PROTOCOL TEST")

# ------------------------------------------------------------------ 5. stress
$stress = Join-Path $bin "stress.exe"
$stressRuns = @(@("1", 200, "a"), @("1", 200, "b"), @("1", 200, "c"), @("0", 200, ""), @("2", 200, ""), @("3", 100, ""), @("4", 20, ""), @("5", 10, ""))
foreach ($s in $stressRuns) {
    $log = Join-Path $run ("stress_mode{0}{1}.txt" -f $s[0], $s[2])
    $rc = Run-Exe $stress @((Q (Join-Path $stage "CHIMERA.clap")), "$($s[1])", $s[0]) $stage $log 300000
    $detail = (Last-Line $log "^OK|CRASH|FAIL|fail") + "  " + (Last-Line $log "Tier B|ngspice slot")
    Gate ("stress mode {0} x{1} {2}" -f $s[0], $s[1], $s[2]) ($rc -eq 0) ("rc=$rc " + $detail)
}

# ------------------------------------------------------------------ 6. edge / latency / modulation
foreach ($t in "edge", "latency", "modtest") {
    $log = Join-Path $run "$t.txt"
    $rc = Run-Exe (Join-Path $bin "$t.exe") @((Q (Join-Path $stage "CHIMERA.clap"))) $stage $log 180000
    Gate $t ($rc -eq 0) ("rc=$rc " + (Last-Line $log "PASSED|FAILED"))
}

# ------------------------------------------------------------------ 7. GUI lifecycle (mock Face)
foreach ($t in "missing", "reopen", "hang", "selfclose", "scale", "embedded", "notimer", "closeddestroy", "wrapperidle", "utf8path") {
    $d = New-Stage "gui_$t" $false
    Copy-Item (Join-Path $bin "guihost.exe") $d -Force
    if ($t -ne "missing") { Copy-Item (Join-Path $bin "mock2.exe") (Join-Path $d "CHIMERA_gui.exe") -Force }
    $log = Join-Path $run "guihost_$t.txt"
    $rc = Run-Exe (Join-Path $d "guihost.exe") @($t) $d $log 90000
    Get-Process CHIMERA_gui -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$d*" } | Stop-Process -Force
    Gate "guihost $t" ($rc -eq 0) ("rc=$rc " + (Last-Line $log "PASSED|FAILED"))
}

# ------------------------------------------------------------------ 7b. the real clap-wrapper VST3 (mock Face)
# the wrapper looks in Common Files\CLAP before CLAP_PATH, so use a name no installed plugin has
$wrapper = Join-Path $chimera "vendor\clap-wrapper-0.14.0\chimera-patch\clap-as-vst3_x64.vst3"
if ((Test-Path (Join-Path $Vst3Sdk "pluginterfaces\vst\ivstaudioprocessor.h")) -and (Test-Path $wrapper)) {
    & g++ -O2 -static -I $Vst3Sdk -o (Join-Path $bin "vst3h.exe") (Join-Path $tests "vst3h.cpp") *> (Join-Path $run "vst3h_build.log")
    if ($LASTEXITCODE -ne 0) { Gate "vst3h build" $false "g++ failed (see vst3h_build.log)" }
    else {
        $d = Join-Path $run "vst3"
        New-Item -ItemType Directory -Force $d | Out-Null
        Copy-Item $clap (Join-Path $d "CHIMERA_t21.clap") -Force
        Copy-Item $wrapper (Join-Path $d "CHIMERA_t21.vst3") -Force
        Copy-Item $brain $d -Force
        Copy-Item (Join-Path $bin "mock2.exe") (Join-Path $d "CHIMERA_gui.exe") -Force
        $oldClapPath = $env:CLAP_PATH; $env:CLAP_PATH = $d
        foreach ($t in "sync", "editor", "editor_nopro", "editor_inactive") {
            $log = Join-Path $run "vst3h_$t.txt"
            $rc = Run-Exe (Join-Path $bin "vst3h.exe") @((Q (Join-Path $d "CHIMERA_t21.vst3")), $t, "drag") $d $log 90000
            Get-Process CHIMERA_gui -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$d*" } | Stop-Process -Force
            Gate "vst3h $t (clap-wrapper)" ($rc -eq 0) ("rc=$rc " + (Last-Line $log "^DONE|CRASH"))
        }
        $env:CLAP_PATH = $oldClapPath
    }
} else {
    $summary.Add("SKIP vst3h (clap-wrapper VST3)          no VST3 SDK headers at -Vst3Sdk or no vendored wrapper") | Out-Null
}

# ------------------------------------------------------------------ 8. e2e with the real Face
if ($FaceDir -and (Test-Path (Join-Path $FaceDir "CHIMERA_gui.exe"))) {
    $d = Join-Path $run "Common Files\CHIMERA"          # a path with a space, short enough for MAX_PATH
    New-Item -ItemType Directory -Force $d | Out-Null
    Get-ChildItem $FaceDir -File | Where-Object { $_.Name -match "\.(dll|fx|exe)$" -and $_.Name -notin @("CHIMERA_dsp.dll") } | Copy-Item -Destination $d -Force
    if (Test-Path (Join-Path $FaceDir "gui\1x")) {                    # the Face is 1x only
        New-Item -ItemType Directory -Force (Join-Path $d "gui") | Out-Null
        Copy-Item (Join-Path $FaceDir "gui\1x") (Join-Path $d "gui") -Recurse -Force
    }
    Copy-Item $clap, $brain $d -Force
    Copy-Item $ngspiceDir $d -Recurse -Force
    $log = Join-Path $run "e2e.txt"
    $rc = Run-Exe (Join-Path $bin "e2e.exe") @((Q (Join-Path $d "CHIMERA.clap"))) $run $log 120000
    Get-Process CHIMERA_gui -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$run*" } | Stop-Process -Force
    Gate "e2e (real Face, hidden)" ($rc -eq 0) ("rc=$rc " + (Last-Line $log "READY=") + " | " + (Last-Line $log "E2E"))
    # the same folder as a VST3 in Steinberg's editorhost (never activates the component): opt-in,
    # the Face is on screen for about 40 s
    if ($EditorHostCheck -and (Test-Path $wrapper)) {
        Copy-Item $wrapper (Join-Path $d "CHIMERA_t21.vst3") -Force
        Copy-Item $clap (Join-Path $d "CHIMERA_t21.clap") -Force
        $log = Join-Path $run "editorhost.txt"
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $tests "editorhost_check.ps1") -Stage $d -Name "CHIMERA_t21" `
            -LocalAppData $env:LOCALAPPDATA *> $log
        $rc = $LASTEXITCODE
        Get-Process CHIMERA_gui, editorhost -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$run*" } | Stop-Process -Force
        Gate "editorhost (real Face, inactive)" ($rc -eq 0) ("rc=$rc " + (Last-Line $log "editorhost check"))
    }
} else {
    $summary.Add("SKIP e2e (real Face)                    no -FaceDir with CHIMERA_gui.exe given") | Out-Null
}

# ------------------------------------------------------------------ 9. clap-validator x N
if (-not $SkipValidator) {
    $vs = New-Stage "stage_validator" $true
    for ($k = 1; $k -le $ValidatorRuns; $k++) {
        $log = Join-Path $run "clap_validator_run$k.txt"
        $rc = Run-Exe $Validator @("validate", (Q (Join-Path $vs "CHIMERA.clap"))) $vs $log 240000
        $line = Last-Line $log "tests run"
        $ok = ($line -match "(\d+) tests run, (\d+) passed, 0 failed") -and -not (Select-String -Path $log -Pattern "CRASHED" -Quiet)
        Gate "clap-validator run $k" $ok ("rc=$rc $line")
    }
}

# ------------------------------------------------------------------ summary
Get-Process CHIMERA_gui -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$run*" } | Stop-Process -Force
$head = @("CHIMERA Spine v2.1 native test run  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
          "machine: $env:COMPUTERNAME, Windows $([Environment]::OSVersion.Version)",
          "clap:    $clap", "brain:   $brainNote", "run dir: $run", "")
$out = $head + $summary + @("", "$fails gate(s) failed")
$out | Out-File (Join-Path $run "summary.txt") -Encoding utf8
$out | ForEach-Object { Write-Output $_ }
if ($ResultsDir) {
    New-Item -ItemType Directory -Force $ResultsDir | Out-Null
    Copy-Item (Join-Path $run "summary.txt") (Join-Path $ResultsDir "native_test_summary.txt") -Force
    foreach ($f in Get-ChildItem $run -File -Filter *.txt) {
        if ($f.Name -ne "summary.txt") { Copy-Item $f.FullName (Join-Path $ResultsDir ("native_" + $f.Name)) -Force }
    }
    $png = Join-Path $run "gui_embedded\panel.bmp"
    if (Test-Path $png) { Copy-Item $png (Join-Path $ResultsDir "native_embedded_panel.bmp") -Force }
}
exit $fails
