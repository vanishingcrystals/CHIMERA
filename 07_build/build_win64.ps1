# Builds CHIMERA, fills 08_bin and runs the tests.
#   build_win64.ps1 [-SkipTests] [-Scratch <folder without spaces>] [-ValidatorRuns 3] [-SkipEditorHost]
# Log: 07_build\last_build.log
param(
    [switch]$SkipTests,
    [switch]$SkipEditorHost,
    [string]$Scratch = "",
    [int]$ValidatorRuns = 3,
    [string]$FbcDir = "C:\FreeBASIC-1.10.1-winlibs-gcc-9.3.0",
    [string]$MingwDir = "C:\msys64\mingw64\bin",
    [string]$Python = "python"
)
$ErrorActionPreference = "Stop"
$BUILD    = $PSScriptRoot
$ROOT     = Split-Path $BUILD -Parent
$CENTER   = Split-Path $ROOT -Parent
$BRAIN    = Join-Path $ROOT "03_brain_fortran"
$SPINE    = Join-Path $ROOT "04_spine_freebasic"
$FACE     = Join-Path $ROOT "05_face_darkbasic"
$KIT      = Join-Path $ROOT "06_gui_assets\CHIMERA_GUI_v1.2"
$BIN      = Join-Path $ROOT "08_bin"
$STAGE    = Join-Path $BIN "CHIMERA"
$VST3DIR  = Join-Path $BIN "CHIMERA.vst3"
$VENDOR   = Join-Path $ROOT "vendor"
$WRAPPER  = Join-Path $VENDOR "clap-wrapper-0.14.0"
$NGVENDOR = Join-Path $VENDOR "ngspice-42-msys2"
if (-not $env:CLAP_INCLUDE -or -not $env:CLAP_VALIDATOR) { throw "set CLAP_INCLUDE and CLAP_VALIDATOR first (README.md)" }
$CLAPINC  = $env:CLAP_INCLUDE
$VALIDATOR  = $env:CLAP_VALIDATOR
$VST3VAL    = "C:\Development\clap-wrapper-0.14.0\clap-wrapper-0.14.0\build-x64\validator-build\bin\validator.exe"
$EDITORHOST = "C:\Development\clap-wrapper-0.14.0\clap-wrapper-0.14.0\build-x64\editorhost-build\bin\Release\editorhost.exe"
$LOG      = Join-Path $BUILD "last_build.log"

# third-party binaries, see vendor\*\PROVENANCE.txt
$WRAPPER_SHA = "DE9B99C2D1C4DFE4562EA8E541A2B6E50036A55A38271213BF68E0878633C0E8"
$NGSPICE_SHA = [ordered]@{
    "libngspice-0.dll"    = "624129DE7CED923ED65550D7DDF85783964860D5FE6C6536E26F70A5B798C54A"
    "libfftw3-3.dll"      = "56F649E95BEDCFB4BE26C5F63A2FA0632D25C89E85EBEF630C229585EE3B608A"
    "libgcc_s_seh-1.dll"  = "661F70DC19FDE8C25BB56387B807B7A9AB7E532CF58FA8AEEE078256C19D8980"
    "libgomp-1.dll"       = "D68F23CB133886921FF2200BC279E1FEA096C7EA2AE81EB8E48DA97CBD1AFD8D"
    "libstdc++-6.dll"     = "B720A96289BCD6D9EC6F5F1F5612F1B1A523CE15D3ADA20FE119791274CB512F"
    "libwinpthread-1.dll" = "55CC37EC4AC551C472D029A5CD9CEADCFAD5350C2A3C4C8F8A150BE9C0E58864"
}
$BRAIN_SRC = @("cx_kinds.F90", "cx_platform.F90", "cx_ngspice.F90", "cx_tierb.F90", "cx_halfband.F90",
               "cx_circuits.F90", "cx_core.F90", "cx_api.F90")

# ---------------------------------------------------------------------------- helpers
"CHIMERA v2.1 build  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  on $env:COMPUTERNAME (Windows $([Environment]::OSVersion.Version))" |
    Set-Content -Path $LOG -Encoding UTF8
function Log([string]$m) { Add-Content -Path $LOG -Value $m -Encoding UTF8; Write-Host $m }
function Say([string]$m) { Add-Content -Path $LOG -Value ("`r`n== " + $m) -Encoding UTF8; Write-Host ("== " + $m) -ForegroundColor Cyan }
function Q([string]$s) { if ($s -match '[\s"]') { return '"' + $s + '"' } return $s }
$GATES = New-Object System.Collections.ArrayList
function Gate([string]$name, [bool]$ok, [string]$detail) {
    [void]$GATES.Add(("{0}  {1,-46} {2}" -f $(if ($ok) { "PASS" } else { "FAIL" }), $name, $detail))
    Log ("[{0}] {1}: {2}" -f $(if ($ok) { "PASS" } else { "FAIL" }), $name, $detail)
    if (-not $ok) { throw "gate failed: $name - $detail" }
}
# Runs a tool with a timeout, stdout+stderr to <logs>\<name>.txt, appended to the build log.
# Returns the exit code (-999 = timed out and killed with its whole process tree).
function Run-Tool([string]$name, [string]$exe, [string[]]$argv, [string]$wd, [int]$timeoutSec, [switch]$Quiet) {
    $out = Join-Path $script:LOGS "$name.txt"
    $err = Join-Path $script:LOGS "$name.err.txt"
    $sp = @{ FilePath = $exe; WorkingDirectory = $wd; NoNewWindow = $true; PassThru = $true
             RedirectStandardOutput = $out; RedirectStandardError = $err }
    if ($argv -and $argv.Count) { $sp.ArgumentList = ($argv | ForEach-Object { Q $_ }) -join " " }
    $t0 = Get-Date
    $p = Start-Process @sp
    $null = $p.Handle          # Windows PowerShell 5.1: without this, ExitCode comes back empty
    if (-not $p.WaitForExit($timeoutSec * 1000)) {
        & taskkill.exe /T /F /PID $p.Id *> $null
        $rc = -999
    } else { $p.WaitForExit(); $rc = $p.ExitCode }
    $secs = ((Get-Date) - $t0).TotalSeconds
    $text = @()
    if (Test-Path $out) { $text += Get-Content $out }
    if ((Test-Path $err) -and (Get-Item $err).Length -gt 0) { $text += "--- stderr ---"; $text += Get-Content $err }
    Add-Content -Path $LOG -Value ("   > " + $name + ": " + $exe + " " + ($argv -join " ")) -Encoding UTF8
    Add-Content -Path $LOG -Value ($text | ForEach-Object { "     " + $_ }) -Encoding UTF8
    Add-Content -Path $LOG -Value ("   < rc={0} in {1:N1} s" -f $rc, $secs) -Encoding UTF8
    if (-not $Quiet) { $text | Select-Object -Last 12 | ForEach-Object { Write-Host ("     " + $_) } }
    Write-Host ("   rc={0} in {1:N1} s  ({2})" -f $rc, $secs, $out)
    $script:LastSecs = $secs
    return $rc
}
function Last-Line([string]$file, [string]$pattern) {
    $m = Select-String -Path $file -Pattern $pattern -ErrorAction SilentlyContinue | Select-Object -Last 1
    if ($m) { return $m.Line.Trim() } return "(no '$pattern' line)"
}
function Get-Imports([string]$file) {
    return @(& "$MingwDir\objdump.exe" -p $file | Select-String "DLL Name:" | ForEach-Object { ($_.Line -split ":")[1].Trim() })
}
function Assert-Imports([string]$file, [string[]]$allowed) {
    $imp = Get-Imports $file
    $bad = @($imp | Where-Object { $_.ToUpper() -notin ($allowed | ForEach-Object { $_.ToUpper() }) })
    if ($imp.Count -eq 0 -or $bad.Count) { throw ("{0} imports {1} - only {2} are allowed" -f (Split-Path $file -Leaf), ($imp -join ", "), ($allowed -join ", ")) }
    return ($imp -join ", ")
}
function Kill-Faces([string]$under) {
    Get-Process CHIMERA_gui -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($under, [StringComparison]::OrdinalIgnoreCase) } |
        Stop-Process -Force -ErrorAction SilentlyContinue
}
function Get-Manifest([string]$dir) {
    return @(Get-ChildItem $dir -Recurse -File | Sort-Object FullName | ForEach-Object {
        "{0}  {1,9}  {2}" -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash, $_.Length, $_.FullName.Substring($BIN.Length + 1) })
}

try {
    # ------------------------------------------------------------------------ 0. preflight
    Say "preflight"
    foreach ($t in @("$MingwDir\gfortran.exe", "$MingwDir\gcc.exe", "$MingwDir\objdump.exe", "$FbcDir\fbc64.exe",
                     "C:\DarkBasicPro\Compiler\DBPCompiler.exe", (Join-Path $CLAPINC "clap\clap.h"),
                     (Join-Path $FACE "tools\compile_face.ps1"), (Join-Path $FACE "runtime_bundle.txt"),
                     (Join-Path $KIT "1x\body\panel_background.png"))) {
        if (-not (Test-Path $t)) { throw "toolchain/input missing: $t" }
    }
    $env:PATH = "$MingwDir;$env:PATH"                    # or gfortran silently exits 1
    & $Python -I -c "import numpy, scipy" 2>$null
    if ($LASTEXITCODE -ne 0) { throw "python with numpy+scipy not found ($Python)" }
    if ($Scratch -eq "") {
        $fso = New-Object -ComObject Scripting.FileSystemObject
        $Scratch = Join-Path $fso.GetFolder($env:TEMP).ShortPath "CHIMERA_build"
    }
    if ($Scratch -match ' ') { throw "-Scratch '$Scratch' contains a space (DBPCompiler/ld split arguments at spaces)" }
    $RUN  = Join-Path $Scratch ("run_" + (Get-Date -Format "yyyyMMdd_HHmmss"))
    $OBJ  = Join-Path $RUN "obj"
    $LOGS = Join-Path $RUN "logs"
    New-Item -ItemType Directory -Force -Path $RUN, $OBJ, $LOGS | Out-Null
    $env:LOCALAPPDATA = Join-Path $RUN "localappdata"   # ngspice slot copies stay in scratch
    New-Item -ItemType Directory -Force -Path $env:LOCALAPPDATA | Out-Null
    Remove-Item Env:\CLAP_PATH -ErrorAction SilentlyContinue
    Log "   scratch run folder: $RUN"
    Log "   LOCALAPPDATA      : $env:LOCALAPPDATA"
    Log ("   gfortran          : " + ((& "$MingwDir\gfortran.exe" --version) | Select-Object -First 1))
    Log ("   fbc64             : " + ((& "$FbcDir\fbc64.exe" -version) | Select-Object -First 1))
    # an old CHIMERA already installed? (reported only; deploy_win64.ps1 replaces it)
    $inst = @()
    foreach ($d in @("C:\Program Files\Common Files\CLAP", "C:\Program Files\Common Files\VST3")) {
        if (Test-Path $d) { $inst += @(Get-ChildItem $d -Recurse -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "CHIMERA*" } | ForEach-Object { $_.FullName }) }
    }
    if ($inst.Count) { Log ("   installed CHIMERA files found (deploy will replace them): " + ($inst -join "; ")) }
    else { Log "   no CHIMERA installed under Common Files\CLAP or Common Files\VST3" }

    # ------------------------------------------------------------------------ 1. Brain
    Say "Brain  (gfortran -> CHIMERA_dsp.dll, 64-bit, static runtime)"
    $bdir = Join-Path $OBJ "brain"; $bmod = Join-Path $OBJ "brain_mod"
    New-Item -ItemType Directory -Force -Path $bdir, $bmod | Out-Null
    $brainDll = Join-Path $bdir "CHIMERA_dsp.dll"
    $fargs = @("-cpp", "-O2", "-march=x86-64", "-mtune=generic", "-Wall", "-Wno-unused-dummy-argument",
               "-ffree-line-length-none", "-D_WIN32", "-Wframe-larger-than=65536", "-shared", "-J", $bmod,
               "-o", $brainDll) + $BRAIN_SRC + @("CHIMERA_dsp.def", "-static", "-static-libgfortran", "-static-libgcc")
    $rc = Run-Tool "gfortran_brain" "$MingwDir\gfortran.exe" $fargs (Join-Path $BRAIN "src") 600
    $blog = @(Get-Content (Join-Path $LOGS "gfortran_brain.txt"), (Join-Path $LOGS "gfortran_brain.err.txt") -ErrorAction SilentlyContinue)
    $frame = @($blog | Where-Object { $_ -match "frame size|larger than" })
    $warns = @($blog | Where-Object { $_ -match "Warning:|warning:" })
    if ($rc -ne 0 -or -not (Test-Path $brainDll)) { throw "gfortran failed (rc=$rc), see $LOGS\gfortran_brain.err.txt" }
    if ($frame.Count) { throw ("stack frame over 64 KB: " + ($frame -join " | ")) }
    if ($warns.Count) { throw ("gfortran warnings (treated as defects): " + ($warns -join " | ")) }
    $imp = Assert-Imports $brainDll @("KERNEL32.dll", "msvcrt.dll")
    $defExports = @(Get-Content (Join-Path $BRAIN "src\CHIMERA_dsp.def") | Where-Object { $_ -match '^\s+chimera_\w+' } | ForEach-Object { $_.Trim() })
    $od = & "$MingwDir\objdump.exe" -p $brainDll
    $missing = @($defExports | Where-Object { -not ($od | Select-String "\b$_\b" -Quiet) })
    if ($defExports.Count -ne 21 -or $missing.Count) { throw ("Brain exports: expected the 21 of CHIMERA_dsp.def, missing " + ($missing -join ", ")) }
    Gate "build Brain" $true ("{0} bytes, 0 warnings (-Wframe-larger-than=65536), imports {1}, 21/21 exports" -f (Get-Item $brainDll).Length, $imp)

    # ------------------------------------------------------------------------ 2. Spine
    Say "Spine  (fbc64 -> CHIMERA.clap, 64-bit, clap_entry DATA export)"
    $sdir = Join-Path $OBJ "spine"; New-Item -ItemType Directory -Force -Path $sdir | Out-Null
    $clap = Join-Path $sdir "CHIMERA.clap"
    # from src, RELATIVE .def (an absolute -Wl path with spaces breaks ld); hardened + stripped
    $rc = Run-Tool "fbc64_spine" "$FbcDir\fbc64.exe" @("-dll", "-O", "2", "-w", "all", "chimera.bas", "-x", $clap,
        "-Wl", "clap_exports.def,--dynamicbase,--nxcompat,--high-entropy-va", "-strip") (Join-Path $SPINE "src") 600
    $slog = @(Get-Content (Join-Path $LOGS "fbc64_spine.txt"), (Join-Path $LOGS "fbc64_spine.err.txt") -ErrorAction SilentlyContinue)
    $warns = @($slog | Where-Object { $_ -match "warning|error" })
    if ($rc -ne 0 -or -not (Test-Path $clap)) { throw "fbc64 failed (rc=$rc), see $LOGS\fbc64_spine.txt" }
    if ($warns.Count) { throw ("fbc64 warnings: " + ($warns -join " | ")) }
    $imp = Assert-Imports $clap @("KERNEL32.dll", "msvcrt.dll", "USER32.dll", "GDI32.dll")
    $od = & "$MingwDir\objdump.exe" -p $clap
    if (-not ($od | Select-String "\bclap_entry\b" -Quiet)) { throw "CHIMERA.clap does not export clap_entry" }
    $dllch = (($od | Select-String "DllCharacteristics") -split "\s+")[-1]
    if ($dllch -ne "00000160") { throw "CHIMERA.clap DllCharacteristics $dllch, expected 00000160 (HIGH_ENTROPY_VA|DYNAMIC_BASE|NX_COMPAT)" }
    Gate "build Spine" $true ("{0} bytes, 0 warnings, imports {1}, clap_entry exported, DllCharacteristics 0x160" -f (Get-Item $clap).Length, $imp)

    # ------------------------------------------------------------------------ 3. Face
    Say "Face   (headless DBPCompiler -> CHIMERA_gui.exe, 32-bit, LARGEADDRESSAWARE, hidden start)"
    $fdir = Join-Path $OBJ "face"; $fwork = Join-Path $OBJ "face_work"
    $rc = Run-Tool "compile_face" "powershell.exe" @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
        (Join-Path $FACE "tools\compile_face.ps1"), "-OutDir", $fdir, "-WorkDir", $fwork, "-Python", $Python) $BUILD 900
    $gui = Join-Path $fdir "CHIMERA_gui.exe"
    if ($rc -ne 0 -or -not (Test-Path $gui)) { throw "Face compile failed (rc=$rc), see $LOGS\compile_face.txt" }
    if (Select-String -Path (Join-Path $LOGS "compile_face.txt") -Pattern "PROBE build" -Quiet) { throw "a PROBE Face was built - never ship it" }
    $b = [IO.File]::ReadAllBytes($gui)
    $pe = [BitConverter]::ToInt32($b, 0x3C)
    $mach = [BitConverter]::ToUInt16($b, $pe + 4); $ch = [BitConverter]::ToUInt16($b, $pe + 22)
    if ($mach -ne 0x14C -or ($ch -band 0x20) -eq 0) { throw ("CHIMERA_gui.exe: machine 0x{0:X4} characteristics 0x{1:X4} (need i386 + LARGEADDRESSAWARE)" -f $mach, $ch) }
    $faceImp = (Get-Imports $gui) -join ", "     # 32-bit: recorded, not restricted
    Gate "build Face" $true ("{0} bytes, i386, characteristics 0x{1:X4} (LAA), start-up mode hidden, imports {2}; {3}" -f $b.Length, $ch, $faceImp,
        (Last-Line (Join-Path $LOGS "compile_face.txt") "start-up display mode"))

    # ------------------------------------------------------------------------ 4. stage 08_bin
    Say "staging 08_bin\CHIMERA and 08_bin\CHIMERA.vst3 (fresh)"
    # vendored binaries: bootstrap the ngspice copy from an old 08_bin once, then always check hashes
    if (-not (Test-Path (Join-Path $NGVENDOR "libngspice-0.dll")) -and (Test-Path (Join-Path $STAGE "ngspice\libngspice-0.dll"))) {
        New-Item -ItemType Directory -Force -Path $NGVENDOR | Out-Null
        Copy-Item (Join-Path $STAGE "ngspice\*") $NGVENDOR -Recurse -Force
        Log "   vendor\ngspice-42-msys2 bootstrapped from the old 08_bin\CHIMERA\ngspice"
    }
    foreach ($k in $NGSPICE_SHA.Keys) {
        $f = Join-Path $NGVENDOR $k
        if (-not (Test-Path $f) -or (Get-FileHash $f -Algorithm SHA256).Hash -ne $NGSPICE_SHA[$k]) { throw "vendored ngspice file missing or changed: $f" }
    }
    if (-not (Test-Path (Join-Path $NGVENDOR "licenses\ngspice\LICENSE"))) { throw "vendor\ngspice-42-msys2\licenses missing" }
    $wrapBin = Join-Path $WRAPPER "chimera-patch\clap-as-vst3_x64.vst3"
    if (-not (Test-Path $wrapBin) -or (Get-FileHash $wrapBin -Algorithm SHA256).Hash -ne $WRAPPER_SHA) { throw "VST3 wrapper missing or not the pinned build: $wrapBin" }

    foreach ($d in @($STAGE, $VST3DIR)) {
        if (Test-Path $d) {
            try { Remove-Item $d -Recurse -Force } catch { throw "cannot clear $d (a file is in use - close whatever loaded it): $($_.Exception.Message)" }
        }
    }
    Remove-Item (Join-Path $BIN "MANIFEST.txt") -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory -Force -Path $STAGE | Out-Null
    Copy-Item $clap, $brainDll, $gui $STAGE
    # ngspice\: the 6 DLLs + licences (PROVENANCE.txt stays in vendor\)
    New-Item -ItemType Directory -Force -Path (Join-Path $STAGE "ngspice") | Out-Null
    foreach ($k in $NGSPICE_SHA.Keys) { Copy-Item (Join-Path $NGVENDOR $k) (Join-Path $STAGE "ngspice") }
    Copy-Item (Join-Path $NGVENDOR "licenses") (Join-Path $STAGE "ngspice") -Recurse
    # the DBPro runtime the Face loads (05\runtime_bundle.txt: name TAB source folder)
    $bundle = @(Get-Content (Join-Path $FACE "runtime_bundle.txt") | Where-Object { $_ -match '\S' -and $_ -notmatch '^\s*#' } | ForEach-Object { , ($_ -split "`t") })
    if ($bundle.Count -ne 20) { throw "runtime_bundle.txt lists $($bundle.Count) DLLs, expected 20" }
    foreach ($e in $bundle) {
        $src = Join-Path $e[1].Trim() $e[0].Trim()
        if (-not (Test-Path $src)) { throw "DBPro runtime DLL missing: $src" }
        Copy-Item $src $STAGE
    }
    # gui\1x only, without the kit's body\layers (source art the Face never loads)
    New-Item -ItemType Directory -Force -Path (Join-Path $STAGE "gui") | Out-Null
    Copy-Item (Join-Path $KIT "1x") (Join-Path $STAGE "gui") -Recurse
    Remove-Item (Join-Path $STAGE "gui\1x\body\layers") -Recurse -Force -ErrorAction SilentlyContinue
    # VST3 bundle: the generic wrapper renamed after the plugin, + its licence notes
    $vbin = Join-Path $VST3DIR "Contents\x86_64-win"; $vres = Join-Path $VST3DIR "Contents\Resources"
    New-Item -ItemType Directory -Force -Path $vbin, $vres | Out-Null
    Copy-Item $wrapBin (Join-Path $vbin "CHIMERA.vst3")
    Copy-Item (Join-Path $WRAPPER "licenses") $vres -Recurse
    Copy-Item (Join-Path $WRAPPER "PROVENANCE.txt"), (Join-Path $WRAPPER "chimera-patch\null-component-handler.patch") $vres

    # staged-content checks
    $top = @(Get-ChildItem $STAGE -File | ForEach-Object { $_.Name })
    $want = @("CHIMERA.clap", "CHIMERA_dsp.dll", "CHIMERA_gui.exe") + @($bundle | ForEach-Object { $_[0].Trim() })
    $extra = @($top | Where-Object { $_ -notin $want }); $lack = @($want | Where-Object { $_ -notin $top })
    if ($extra.Count -or $lack.Count) { throw ("staged top level wrong: extra [" + ($extra -join ", ") + "] missing [" + ($lack -join ", ") + "]") }
    if (Get-ChildItem $STAGE -Recurse -Filter "*.MISSING.txt") { throw "a .MISSING.txt placeholder was staged" }
    if (Test-Path (Join-Path $STAGE "gui\2x")) { throw "gui\2x staged (the Face is 1x-only)" }
    $dirs = @(Get-ChildItem $STAGE -Directory | ForEach-Object { $_.Name } | Sort-Object)
    if (($dirs -join ",") -ne "gui,ngspice") { throw ("staged folders: " + ($dirs -join ", ")) }
    $pngs = @(Select-String -Path (Join-Path $FACE "chimera_layout.dba"), (Join-Path $FACE "CHIMERA_gui.dba") -Pattern '"(gui\\1x\\[^"]+\.png)"' -AllMatches |
              ForEach-Object { $_.Matches } | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    $nopng = @($pngs | Where-Object { -not (Test-Path (Join-Path $STAGE $_)) })
    if ($pngs.Count -lt 10 -or $nopng.Count) { throw ("Face artwork missing from the stage: " + ($nopng -join ", ")) }
    $nGui = @(Get-ChildItem (Join-Path $STAGE "gui") -Recurse -File).Count
    $nNg = @(Get-ChildItem (Join-Path $STAGE "ngspice") -File).Count
    $manifest = @("CHIMERA v2.1 staged by 07_build\build_win64.ps1 on $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
                  "SHA-256                                                           size  path (relative to 08_bin)") +
                (Get-Manifest $STAGE) + (Get-Manifest $VST3DIR)
    $manifest | Set-Content -Path (Join-Path $BIN "MANIFEST.txt") -Encoding UTF8
    $stageManifest = Get-Manifest $STAGE
    Gate "stage 08_bin" $true ("CHIMERA\: {0} files (clap, brain, Face, 20 DBPro DLLs), ngspice\ {1} DLLs + licences, gui\1x {2} files (all {3} Face images present); CHIMERA.vst3 wrapper SHA {4}..." -f
        $top.Count, $nNg, $nGui, $pngs.Count, $WRAPPER_SHA.Substring(0, 12))

    if ($SkipTests) {
        Say "gates skipped (-SkipTests)"
    } else {
        $GL = Join-Path $RUN "gates"; New-Item -ItemType Directory -Force -Path $GL | Out-Null
        $sDll = Join-Path $STAGE "CHIMERA_dsp.dll"; $sNg = Join-Path $STAGE "ngspice\libngspice-0.dll"
        $sClap = Join-Path $STAGE "CHIMERA.clap"
        $BT = Join-Path $BRAIN "tests"

        # -------------------------------------------------------------------- 5. Brain gates
        Say "gate group 1/6: Brain (03 tests) on the STAGED CHIMERA_dsp.dll + ngspice"
        $bo = Join-Path $GL "brain"; New-Item -ItemType Directory -Force -Path $bo | Out-Null
        $rc = Run-Tool "brain_tests" $Python @("-I", (Join-Path $BT "brain_tests.py"), $sDll, $sNg, "--out", $bo) $bo 900 -Quiet
        $f = Join-Path $LOGS "brain_tests.txt"
        Gate "brain_tests.py" ($rc -eq 0) ("rc=$rc; " + (Last-Line $f "latency") + " | " + (Last-Line $f "worst") + " | " + (Last-Line $f "PASS|FAIL"))
        $rc = Run-Tool "tp_adversarial" $Python @("-I", (Join-Path $BT "tp_adversarial.py"), $sDll, "--out", $bo) $bo 900 -Quiet
        Gate "tp_adversarial.py (53 cases)" ($rc -eq 0) ("rc=$rc; " + (Last-Line (Join-Path $LOGS "tp_adversarial.txt") "PASS|FAIL"))
        foreach ($t in @(@("tierb_stress", "tierb_stress.py", "600", "", 600), @("tierb_memory", "tierb_memory.py", "480", "", 600),
                         @("tierb_realtime", "tierb_realtime.py", "1", "20", 300), @("tierb_offline_fail", "tierb_offline_fail.py", "", "", 300),
                         @("tierb_race", "tierb_race.py", "4", "", 600))) {
            $a = @("-I", (Join-Path $BT $t[1]), $sDll, $sNg); if ($t[2]) { $a += $t[2] }; if ($t[3]) { $a += $t[3] }
            $rc = Run-Tool $t[0] $Python $a $bo $t[4] -Quiet
            $f = Join-Path $LOGS ($t[0] + ".txt")
            $gname = ($t[1] + " " + $t[2] + " " + $t[3]).Trim()
            Gate $gname ($rc -eq 0) ("rc=$rc; " + (Last-Line $f "^OK|late|growth|finish|identical") + " | " + (Last-Line $f "PASS|FAIL"))
        }
        $st = Join-Path $OBJ "stacktest.exe"
        & "$MingwDir\gcc.exe" -O1 -o $st (Join-Path $BT "stacktest.c")
        if ($LASTEXITCODE -ne 0) { throw "gcc stacktest.c failed" }
        foreach ($kb in @("128", "256")) {
            $rc = Run-Tool "stacktest_$kb" $st @($sDll, $kb) $bo 120 -Quiet
            Gate "stacktest $kb KB thread" ($rc -eq 0) ("rc=$rc; " + (Last-Line (Join-Path $LOGS "stacktest_$kb.txt") "PASS|FAIL"))
        }

        # -------------------------------------------------------------------- 6. Spine gates
        Say "gate group 2/6: Spine (04 tests\run_tests_win.ps1; e2e with the STAGED Face folder)"
        $rc = Run-Tool "spine_tests" "powershell.exe" @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
            (Join-Path $SPINE "tests\run_tests_win.ps1"), "-Scratch", (Join-Path $GL "spine"), "-FaceDir", $STAGE,
            "-ValidatorRuns", "1") $BUILD 3600 -Quiet
        $f = Join-Path $LOGS "spine_tests.txt"
        $np = @(Select-String -Path $f -Pattern '^PASS ' -ErrorAction SilentlyContinue).Count
        $e2eSpine = @(Select-String -Path $f -Pattern '^PASS e2e' -ErrorAction SilentlyContinue).Count
        Gate "Spine run_tests_win.ps1" ($rc -eq 0 -and $e2eSpine -eq 1) ("rc=$rc (= failed gates); $np PASS lines incl. e2e with the staged Face; " + (Last-Line $f "gate\(s\) failed"))
        Kill-Faces $Scratch

        # -------------------------------------------------------------------- 7. Face gates
        Say "gate group 3/6: Face (05 tests\run_face_tests.ps1; Face windows appear briefly)"
        $rc = Run-Tool "face_tests" "powershell.exe" @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
            (Join-Path $FACE "tests\run_face_tests.ps1"), "-Out", (Join-Path $GL "face"), "-Python", $Python) $BUILD 3600 -Quiet
        $f = Join-Path $LOGS "face_tests.txt"
        Gate "Face run_face_tests.ps1" ($rc -eq 0) ("rc=$rc; " + (Last-Line $f "gates, \d+ failed"))
        Kill-Faces $Scratch

        # -------------------------------------------------------------------- 8. staged folder end to end
        Say "gate group 4/6: end to end on the STAGED 08_bin\CHIMERA folder"
        $tb = Join-Path $OBJ "tests"; New-Item -ItemType Directory -Force -Path $tb | Out-Null
        foreach ($t in @(@("e2e", (Join-Path $SPINE "tests\e2e.c"), @()), @("stress", (Join-Path $SPINE "tests\stress.c"), @("-lpsapi")),
                         @("face_e2e", (Join-Path $FACE "tests\face_e2e.c"), @("-luser32", "-lgdi32")))) {
            & "$MingwDir\gcc.exe" -O2 -Wall -I $CLAPINC -o (Join-Path $tb ($t[0] + ".exe")) $t[1] $t[2]
            if ($LASTEXITCODE -ne 0) { throw "gcc failed for $($t[1])" }
        }
        $eo = Join-Path $GL "staged"; New-Item -ItemType Directory -Force -Path $eo | Out-Null
        $rc = Run-Tool "staged_e2e" (Join-Path $tb "e2e.exe") @($sClap) $eo 120 -Quiet
        Kill-Faces $STAGE
        $f = Join-Path $LOGS "staged_e2e.txt"
        Gate "staged e2e (real Face hidden)" ($rc -eq 0) ("rc=$rc; " + (Last-Line $f "READY=") + " | " + (Last-Line $f "gui.destroy") + " | " + (Last-Line $f "E2E"))
        $rc = Run-Tool "staged_face_e2e" (Join-Path $tb "face_e2e.exe") @($sClap) $eo 180 -Quiet
        Kill-Faces $STAGE
        $f = Join-Path $LOGS "staged_face_e2e.txt"
        Gate "staged face_e2e (shown, [X], reopen, destroy)" ($rc -eq 0) ("rc=$rc; " + (Last-Line $f "\[X\]: host") + " | " + (Last-Line $f "gui.destroy returned") + " | " + (Last-Line $f "SUMMARY"))
        foreach ($s in @(@("0", "100"), @("2", "50"), @("4", "10"))) {
            $rc = Run-Tool ("staged_stress_mode" + $s[0]) (Join-Path $tb "stress.exe") @($sClap, $s[1], $s[0]) $eo 600 -Quiet
            $f = Join-Path $LOGS ("staged_stress_mode" + $s[0] + ".txt")
            Gate ("staged stress mode {0} x{1}" -f $s[0], $s[1]) ($rc -eq 0) ("rc=$rc; " + (Last-Line $f "^OK|CRASH|FAIL") + " | " + (Last-Line $f "Tier B|ngspice slot"))
        }
        $after = Get-Manifest $STAGE
        $diff = @(Compare-Object $stageManifest $after)
        Gate "staged folder untouched by the tests" ($diff.Count -eq 0) $(if ($diff.Count) { ($diff | ForEach-Object { $_.SideIndicator + " " + $_.InputObject }) -join "; " } else { "$($after.Count) files, hashes unchanged" })

        # -------------------------------------------------------------------- 9. clap-validator
        Say "gate group 5/6: clap-validator 0.3.2 x$ValidatorRuns on the STAGED folder"
        if (-not (Test-Path $VALIDATOR)) { throw "clap-validator not found: $VALIDATOR" }
        for ($k = 1; $k -le $ValidatorRuns; $k++) {
            # with a timeout: when a test fails mid-processing, 0.3.2 can panic and never exit
            $rc = Run-Tool "clap_validator_$k" $VALIDATOR @("validate", $sClap) $eo 240 -Quiet
            $f = Join-Path $LOGS "clap_validator_$k.txt"
            $line = Last-Line $f "tests run"
            $ok = ($line -match "(\d+) tests run, (\d+) passed, 0 failed") -and -not (Select-String -Path $f -Pattern "CRASHED|panicked" -Quiet)
            Gate "clap-validator run $k" $ok ("rc=$rc; $line")
        }

        # -------------------------------------------------------------------- 10. VST3
        Say "gate group 6/6: Steinberg VST3 validator on 08_bin\CHIMERA.vst3 (CLAP_PATH = 08_bin\CHIMERA)"
        if (-not (Test-Path $VST3VAL)) { throw "VST3 validator not found: $VST3VAL" }
        # the wrapper searches Common Files\CLAP (+ subfolders) and %LOCALAPPDATA%\Programs\Common\CLAP
        # BEFORE CLAP_PATH: an installed CHIMERA.clap would be tested instead of the staged one
        $shadow = @(Get-ChildItem "C:\Program Files\Common Files\CLAP" -Recurse -Filter "CHIMERA.clap" -ErrorAction SilentlyContinue)
        if ($shadow.Count) { Log ("   NOTE: an installed CHIMERA.clap shadows the staged one for the VST3 gates: " + ($shadow.FullName -join "; ")) }
        $env:CLAP_PATH = $STAGE
        try {
            $rc = Run-Tool "vst3_validator" $VST3VAL @($VST3DIR) $eo 600 -Quiet
        } finally { Remove-Item Env:\CLAP_PATH -ErrorAction SilentlyContinue }
        Kill-Faces $STAGE
        $f = Join-Path $LOGS "vst3_validator.txt"
        $res = Last-Line $f "Result:"
        $nPass = 0; $nFail = -1
        if ($res -match "(\d+) tests passed, (\d+) tests failed") { $nPass = [int]$Matches[1]; $nFail = [int]$Matches[2] }
        $named = Select-String -Path $f -Pattern "CHIMERA" -Quiet
        Gate "VST3 validator (clap-as-vst3 -> staged CHIMERA.clap)" ($rc -eq 0 -and $nFail -eq 0 -and $nPass -ge 40 -and $named) ("rc=$rc; $res; plug-in named CHIMERA in the report: $named")

        if (-not $SkipEditorHost -and (Test-Path $EDITORHOST)) {
            # informational: Steinberg's editorhost opens the VST3 editor (clap-wrapper -> the Spine's
            # embedded panel, which also shows the floating Face beside it). Nothing to click: the
            # windows appear for 8 s, then this script ends the process tree (the Face with it).
            Say "info: editorhost.exe (the VST3 editor = the Spine's wrapper panel + floating Face), closed after 8 s"
            if (-not ("ChimeraWin" -as [type])) {
                Add-Type @"
using System; using System.Runtime.InteropServices; using System.Text; using System.Collections.Generic;
public class ChimeraWin {
    public delegate bool EP(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumWindows(EP f, IntPtr l);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr p, EP f, IntPtr l);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
    public static List<string> ChildClasses(uint pid) {
        var r = new List<string>();
        EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p);
            if (p == pid) EnumChildWindows(h, (c, l2) => { var s = new StringBuilder(256); GetClassName(c, s, 256); r.Add(s.ToString()); return true; }, IntPtr.Zero);
            return true; }, IntPtr.Zero);
        return r;
    }
}
"@
            }
            $env:CLAP_PATH = $STAGE
            try {
                $eh = Start-Process $EDITORHOST -ArgumentList (Q $VST3DIR) -WorkingDirectory $eo -PassThru
            } finally { Remove-Item Env:\CLAP_PATH -ErrorAction SilentlyContinue }
            $null = $eh.Handle
            Start-Sleep -Seconds 8
            $alive = -not $eh.HasExited
            $mods = @(); $panel = $false
            if ($alive) {
                try { $mods = @($eh.Modules | Where-Object { $_.ModuleName -match "^CHIMERA" } | ForEach-Object { $_.ModuleName }) } catch {}
                $panel = [bool](@([ChimeraWin]::ChildClasses([uint32]$eh.Id)) -match "^CHIMERA\d*_Panel")
            }
            $faces = @(Get-Process CHIMERA_gui -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($STAGE, [StringComparison]::OrdinalIgnoreCase) }).Count
            if ($alive) { & taskkill.exe /T /F /PID $eh.Id *> $null }
            Start-Sleep -Milliseconds 500
            Kill-Faces $STAGE
            $info = "running after 8 s: $alive; modules: " + ($mods -join ", ") + "; embedded panel window: $panel; floating Face processes: $faces"
            [void]$GATES.Add(("INFO  {0,-46} {1}" -f "editorhost (VST3 editor, not a gate)", $info))
            Log "[INFO] editorhost: $info"
        }
    }

    Say "summary"
    $GATES | ForEach-Object { Log ("   " + $_) }
    Log ""
    Get-ChildItem $STAGE -File | Sort-Object Name | ForEach-Object { Log ("   {0,-28} {1,10}" -f $_.Name, $_.Length) }
    Log ("   ngspice\ {0} files, gui\1x\ {1} files; CHIMERA.vst3\Contents\x86_64-win\CHIMERA.vst3" -f
        @(Get-ChildItem (Join-Path $STAGE "ngspice") -Recurse -File).Count, @(Get-ChildItem (Join-Path $STAGE "gui") -Recurse -File).Count)
    Log "   manifest: $BIN\MANIFEST.txt"
    Log "BUILD OK$(if ($SkipTests) { ' (gates skipped)' })"
    Write-Host "Next: from an ELEVATED PowerShell run 07_build\deploy_win64.ps1" -ForegroundColor Yellow
    exit 0
} catch {
    Remove-Item Env:\CLAP_PATH -ErrorAction SilentlyContinue
    Log ""
    Log ("BUILD FAILED: " + $_.Exception.Message)
    if ($GATES.Count) { Log "gates so far:"; $GATES | ForEach-Object { Log ("   " + $_) } }
    exit 1
}
