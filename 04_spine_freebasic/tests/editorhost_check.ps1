# Opens CHIMERA.vst3 with the real window in Steinberg's editorhost, which never activates the
# plugin, and checks that the window still works. Exit code = number of failed checks.
#   editorhost_check.ps1 -Stage <folder> [-Name CHIMERA] [-Hold 36] [-EditorHost <exe>]
# If CHIMERA is installed, use another -Name: the wrapper looks in Common Files\CLAP first.
param(
    [Parameter(Mandatory = $true)][string]$Stage,
    [string]$Name = "CHIMERA",
    [int]$Hold = 36,
    [string]$EditorHost = "C:\Development\clap-wrapper-0.14.0\clap-wrapper-0.14.0\build-x64\editorhost-build\bin\Release\editorhost.exe",
    [string]$LocalAppData = ""
)
$st = (Resolve-Path $Stage).Path
if ($LocalAppData -eq "") { $LocalAppData = Join-Path $st "_localappdata" }
New-Item -ItemType Directory -Force $LocalAppData | Out-Null
$env:LOCALAPPDATA = $LocalAppData          # ngspice slot copies stay inside the stage
$env:CLAP_PATH = $st
$fails = 0
function V([bool]$ok, [string]$msg) { if ($ok) { "PASS  $msg" } else { $script:fails++; "FAIL  $msg" } }
Add-Type @'
using System; using System.Runtime.InteropServices;
public class ChimeraEhWin {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int l, t, r, b; }
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] public static extern bool SystemParametersInfo(uint a, uint b, out RECT r, uint d);
}
'@
foreach ($f in $EditorHost, "$st\$Name.vst3", "$st\$Name.clap", "$st\CHIMERA_dsp.dll", "$st\CHIMERA_gui.exe") {
    if (-not (Test-Path $f)) { "FAIL  missing: $f"; exit 99 }
}
$p = Start-Process $EditorHost -ArgumentList ('"' + "$st\$Name.vst3" + '"') -WorkingDirectory $st -PassThru
$null = $p.Handle
$face = $null; $t0 = Get-Date
while (-not $face -and ((Get-Date) - $t0).TotalSeconds -lt 20) {
    Start-Sleep -Milliseconds 300
    $face = Get-CimInstance Win32_Process -Filter "Name='CHIMERA_gui.exe'" | Where-Object { $_.ExecutablePath -like "$st*" } | Select-Object -First 1
}
if (-not $face) {
    "FAIL  no Face started by editorhost (editorhost alive: $(-not $p.HasExited))"
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    exit 1
}
$name = ($face.CommandLine -split ' ')[-1]
"Face pid $($face.ProcessId), mapping $name, editorhost pid $($p.Id)"
$mm = [System.IO.MemoryMappedFiles.MemoryMappedFile]::OpenExisting($name)
$v = $mm.CreateViewAccessor(0, 8192)
function U([int]$o) { return $v.ReadUInt32($o) }
$t1 = Get-Date
while ((U 24) -eq 0 -and ((Get-Date) - $t1).TotalSeconds -lt 20) { Start-Sleep -Milliseconds 200 }
"READY=$(U 24) after $([int]((Get-Date) - $t0).TotalMilliseconds) ms, VISIBLE=$(U 48), OWNER=$('{0:x8}' -f (U 36)), EMBED=$(U 28), PARENT=$(U 32)"
$a = U 12; $g = U 16; Start-Sleep -Seconds 2; $b = U 12; $g2 = U 16
"plugin heartbeat (offset 12): $a -> $b in 2 s ; Face heartbeat (offset 16): $g -> $g2"
V ($b - $a -gt 30) "plugin heartbeat runs in editorhost (component never activated): +$($b - $a) in 2 s"
# one BYPASS drag, written the way the Face writes it (value, gesture, then sequence)
$before = $v.ReadSingle(56 + 32)
foreach ($ge in 1, 2, 3) {
    $v.Write(184 + 32, [single]1.0); $v.Write(312 + 32, [uint32]$ge); $v.Write(248 + 32, [uint32]((U (248 + 32)) + 1))
    Start-Sleep -Milliseconds 80
}
Start-Sleep -Milliseconds 400
$after = $v.ReadSingle(56 + 32)
V ($before -eq 0 -and $after -eq 1) "a GUI edit reaches the plugin and comes back as the authoritative value: BYPASS $before -> $after"
# window placement: DBPro's SET WINDOW SIZE / SET DISPLAY MODE put the window back at 0,0, so the
# Face has to centre itself after them
$hw = [IntPtr][int64][int32](U 40)
$rc = New-Object ChimeraEhWin+RECT; $wa = New-Object ChimeraEhWin+RECT
[void][ChimeraEhWin]::GetWindowRect($hw, [ref]$rc); [void][ChimeraEhWin]::SystemParametersInfo(0x30, 0, [ref]$wa, 0)
$dx = (($rc.l + $rc.r) - ($wa.l + $wa.r)) / 2; $dy = (($rc.t + $rc.b) - ($wa.t + $wa.b)) / 2
$own = [ChimeraEhWin]::GetWindow($hw, 4)
$vis = [ChimeraEhWin]::IsWindowVisible($hw)
"Face window $($rc.l),$($rc.t) .. $($rc.r),$($rc.b) visible $vis; work area $($wa.l),$($wa.t) .. $($wa.r),$($wa.b); offset from centre $dx,$dy; owner window $('{0:x}' -f $own.ToInt64())"
V ($vis -and [math]::Abs($dx) -le 8 -and [math]::Abs($dy) -le 8 -and -not ($rc.l -eq 0 -and $rc.t -eq 0)) "the Face is shown, centred on the work area (host on the primary monitor), not left at 0,0"
V (($own.ToInt64() -band 0xFFFFFFFFL) -eq (U 36) -and (U 36) -ne 0) "the Face is owned by the host's top-level window ($('{0:x8}' -f (U 36)))"
# past the Face's 30 s plugin watchdog
while (((Get-Date) - $t0).TotalSeconds -lt $Hold) { Start-Sleep -Milliseconds 500 }
$alive = [bool](Get-Process -Id $face.ProcessId -ErrorAction SilentlyContinue)
$c = U 12; Start-Sleep -Seconds 1; $d = U 12
V ($alive -and $d -gt $c) "after $Hold s inactive: Face alive $alive, plugin heartbeat still moving ($c -> $d)"
$v.Dispose(); $mm.Dispose()
# close the host the way a user does
$p.Refresh(); $closed = $p.CloseMainWindow()
if (-not $p.WaitForExit(10000)) { Stop-Process -Id $p.Id -Force; V $false "editorhost did not exit on WM_CLOSE (killed)" }
else { V ($p.ExitCode -eq 0) "editorhost closed by WM_CLOSE (CloseMainWindow $closed), exit code $($p.ExitCode)" }
Start-Sleep -Milliseconds 1800
$left = @(Get-Process CHIMERA_gui -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$st*" })
V ($left.Count -eq 0) "Face processes left after the host closed: $($left.Count)"
$left | Stop-Process -Force
""
"editorhost check: $fails failed"
exit $fails
