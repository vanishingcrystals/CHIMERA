# Compiles CHIMERA_gui.exe without the DarkBASIC Pro editor.
#   compile_face.ps1 -OutDir <folder> [-WorkDir <folder without spaces>] [-Probe]
# -Probe makes the test build that takes mouse input from shared memory. Do not ship it.
#
# DBPCompiler takes the source file as its argument and splits it at spaces. It writes
# default.exe and then crashes; that is normal. It ignores the .dbpro file, so the start-up
# display mode is patched to hidden here (0 hidden, 1 window, 2 desktop, 3 fullscreen,
# 4 fulldesktop). Errors are in C:\DarkBasicPro\TEMP\ErrorReport.txt.
param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [string]$WorkDir = "",
    [string]$Source = "",
    [string]$ExeName = "CHIMERA_gui.exe",
    [string]$Compiler = "C:\DarkBasicPro\Compiler\DBPCompiler.exe",
    [string]$Python = "python",
    [int]$TimeoutSec = 170,
    [switch]$Probe,
    [switch]$KeepStartupWindow
)
$ErrorActionPreference = "Stop"
$FACE = Split-Path -Parent $PSScriptRoot
$src = $Source
if ($src -eq "") { $src = Join-Path $FACE "CHIMERA_gui.dba" }
$lay = Join-Path $FACE "chimera_layout.dba"
$laa = Join-Path $PSScriptRoot "set_largeaddressaware.py"
function Fail([string]$msg) { Write-Host "compile_face: FAILED - $msg" -ForegroundColor Red; exit 1 }
foreach ($p in @($Compiler, $src, $lay, $laa)) { if (-not (Test-Path $p)) { Fail "missing $p" } }

# ---- work folder without spaces
if ($WorkDir -eq "") {
    $base = $env:TEMP
    $fso = New-Object -ComObject Scripting.FileSystemObject
    $base = $fso.GetFolder($base).ShortPath
    $WorkDir = Join-Path $base ("chimera_face_build_" + [Guid]::NewGuid().ToString("N").Substring(0, 8))
}
if ($WorkDir -match ' ') { Fail "work folder '$WorkDir' contains a space; pass -WorkDir <no-space folder>" }
New-Item -ItemType Directory -Force $WorkDir | Out-Null

# ---- sources: ASCII + CRLF (the compiler reads _Temp.dbsource as the final source)
function Put-Ascii([string]$from, [string]$to, [bool]$probe) {
    $t = [IO.File]::ReadAllText($from)
    $t = ($t -replace "`r`n", "`n") -replace "`n", "`r`n"
    if ($t -match '[^\x00-\x7F]') { Fail "$from contains non-ASCII characters" }
    if ($probe) {
        if ($t -notmatch '(?m)^#CONSTANT FACE_PROBE 0\r$') { Fail "-Probe: '#CONSTANT FACE_PROBE 0' not found in $from" }
        $t = $t -replace '(?m)^#CONSTANT FACE_PROBE 0\r$', "#CONSTANT FACE_PROBE 1`r"
        Write-Host "compile_face: PROBE build (FACE_PROBE 1) - for tests only"
    }
    [IO.File]::WriteAllText($to, $t, [Text.Encoding]::ASCII)
}
Put-Ascii $src (Join-Path $WorkDir "_Temp.dbsource") $Probe.IsPresent
Put-Ascii $lay (Join-Path $WorkDir "chimera_layout.dba") $false
$exe = Join-Path $WorkDir "default.exe"
if (Test-Path $exe) { Remove-Item $exe -Force }

# ---- one DBPro compile at a time, machine-wide
$waited = 0
while (Get-Process DBPCompiler -ErrorAction SilentlyContinue) {
    if ($waited -ge 300) { Fail "another DBPCompiler.exe has been running for 5 minutes" }
    if ($waited -eq 0) { Write-Host "compile_face: waiting for another DBPCompiler.exe to finish" }
    Start-Sleep -Seconds 5; $waited += 5
}

# ---- compile
$report = "C:\DarkBasicPro\TEMP\ErrorReport.txt"
$t0 = Get-Date
Write-Host "compile_face: DBPCompiler $WorkDir\_Temp.dbsource"
$p = $null
foreach ($try in 1..2) {
    # (once seen: Start-Process refused with "The operation was canceled by the user"; a retry worked)
    try { $p = Start-Process $Compiler -ArgumentList "$WorkDir\_Temp.dbsource" -WorkingDirectory $WorkDir -PassThru; break }
    catch { Write-Host "compile_face: could not start the compiler ($($_.Exception.Message))"; Start-Sleep -Seconds 3 }
}
if ($null -eq $p) { Fail "DBPCompiler.exe could not be started" }
if (-not $p.WaitForExit($TimeoutSec * 1000)) {
    Write-Host "compile_face: compiler still running after $TimeoutSec s - stopping it"
    try { $p.Kill() } catch {}
}
$secs = [int]((Get-Date) - $t0).TotalSeconds
if (-not (Test-Path $exe) -or (Get-Item $exe).LastWriteTime -lt $t0) {
    Write-Host "compile_face: no default.exe after $secs s"
    if ((Test-Path $report) -and (Get-Item $report).LastWriteTime -gt $t0) {
        Write-Host "---- C:\DarkBasicPro\TEMP\ErrorReport.txt (command-table lines omitted) ----"
        Get-Content $report | Where-Object { $_ -notmatch 'duplicated' -and $_.Trim() -ne '' } | Select-Object -Last 30 | ForEach-Object { Write-Host "   $_" }
    } else {
        Write-Host "   (ErrorReport.txt was not rewritten)"
    }
    Fail "DBPro compile error"
}
Write-Host ("compile_face: default.exe {0} bytes in {1} s (compiler exit code {2}; -1073741819 after the exe is written is normal)" -f (Get-Item $exe).Length, $secs, $p.ExitCode)

# user plugins can replace core commands and pull in DLLs that crash the exe: refuse them
$exeText = [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($exe)).ToLower()
$thirdParty = @()
foreach ($d in @("C:\DarkBasicPro\Compiler\plugins-user", "C:\DarkBasicPro\Compiler\plugins-licensed")) {
    if (Test-Path $d) { $thirdParty += Get-ChildItem $d -Filter *.dll -Recurse | ForEach-Object { $_.Name.ToLower() } }
}
$thirdParty += @("msvcr71.dll", "msvcp71.dll")
$hits = @($thirdParty | Sort-Object -Unique | Where-Object { $exeText.Contains($_) })
if ($hits.Count -gt 0) { Fail ("the exe embeds third-party DBPro plugin DLL(s): " + ($hits -join ", ") + " - a command resolved to a user plugin (e.g. ABS on an integer); use core commands only") }
Write-Host "compile_face: no third-party plugin DLL embedded"

# ---- stage + LARGEADDRESSAWARE
New-Item -ItemType Directory -Force $OutDir | Out-Null
$out = Join-Path $OutDir $ExeName
Copy-Item $exe $out -Force
& $Python -I $laa $out
if ($LASTEXITCODE -ne 0) { Fail "set_largeaddressaware.py failed" }
$bak = "$out.pre-laa.bak"
if (Test-Path $bak) { Remove-Item $bak -Force }
$b = [IO.File]::ReadAllBytes($out)
$pe = [BitConverter]::ToInt32($b, 0x3C)
$mach = [BitConverter]::ToUInt16($b, $pe + 4)
$ch = [BitConverter]::ToUInt16($b, $pe + 4 + 18)
if ($mach -ne 0x14C) { Fail ("unexpected machine 0x{0:X4}" -f $mach) }
if (($ch -band 0x20) -eq 0) { Fail ("LARGEADDRESSAWARE not set (characteristics 0x{0:X4})" -f $ch) }

# ---- start-up display mode: hidden (see 5. above)
if (-not $KeepStartupWindow) {
    $name = [Text.Encoding]::ASCII.GetBytes("_virtual.dat")
    # the record follows the PE image (the overlay): scan from the end of the last section
    $nsec = [BitConverter]::ToUInt16($b, $pe + 6); $optsz = [BitConverter]::ToUInt16($b, $pe + 20)
    $imgEnd = 0
    for ($s = 0; $s -lt $nsec; $s++) {
        $sh = $pe + 24 + $optsz + 40 * $s
        $e = [BitConverter]::ToUInt32($b, $sh + 20) + [BitConverter]::ToUInt32($b, $sh + 16)
        if ($e -gt $imgEnd) { $imgEnd = $e }
    }
    $from = [Math]::Max(0, $imgEnd - 64); $to = [Math]::Min($b.Length - 40, $imgEnd + 1048576)
    $found = @()
    for ($i = $from; $i -le $to; $i++) {
        if ($b[$i] -ne 12 -or $b[$i + 1] -ne 0 -or $b[$i + 2] -ne 0 -or $b[$i + 3] -ne 0 -or $b[$i + 4] -ne 0x5F) { continue }
        $m = $true
        for ($k = 0; $k -lt 12; $k++) { if ($b[$i + 4 + $k] -ne $name[$k]) { $m = $false; break } }
        if (-not $m) { continue }
        $d = $i + 4 + 12 + 4
        $mode = [BitConverter]::ToUInt32($b, $d); $w = [BitConverter]::ToUInt32($b, $d + 4); $h = [BitConverter]::ToUInt32($b, $d + 8)
        if ($mode -le 4 -and $w -eq 640 -and $h -eq 480) { $found += , @($d, $mode) }
    }
    if ($found.Count -ne 1) { Fail ("start-up display mode: expected exactly one _virtual.dat header, found {0}" -f $found.Count) }
    $off = $found[0][0]
    Write-Host ("compile_face: start-up display mode {0} -> 0 (hidden) at file offset 0x{1:X}" -f $found[0][1], $off)
    $b[$off] = 0; $b[$off + 1] = 0; $b[$off + 2] = 0; $b[$off + 3] = 0
    [IO.File]::WriteAllBytes($out, $b)
}
Write-Host ("compile_face: OK  {0}  ({1} bytes, i386, characteristics 0x{2:X4} = LARGEADDRESSAWARE)" -f $out, $b.Length, $ch)
exit 0
