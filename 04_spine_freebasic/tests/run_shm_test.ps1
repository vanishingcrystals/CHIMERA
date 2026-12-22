# Shared memory test: host_test.c with mock_face.c as CHIMERA_gui.exe.
#   run_shm_test.ps1 -Stage <folder with CHIMERA.clap and CHIMERA_dsp.dll> [-Out <txt>]
param(
    [Parameter(Mandatory = $true)][string]$Stage,
    [string]$Out = "",
    [string]$ClapInclude = $env:CLAP_INCLUDE,
    [string]$Snapshot = ""
)
$ErrorActionPreference = "Stop"
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$env:PATH = "C:\msys64\mingw64\bin;$env:PATH"          # or gcc silently fails
if (-not $env:CHIMERA_TEST_LOCALAPPDATA) { $env:CHIMERA_TEST_LOCALAPPDATA = Join-Path $Stage "localappdata" }
New-Item -ItemType Directory -Force $env:CHIMERA_TEST_LOCALAPPDATA | Out-Null
$env:LOCALAPPDATA = $env:CHIMERA_TEST_LOCALAPPDATA      # ngspice slot copies stay in the stage

& gcc -O2 -Wall -mwindows -o (Join-Path $Stage "CHIMERA_gui.exe") (Join-Path $here "mock_face.c")
if ($LASTEXITCODE -ne 0) { Write-Output "FAIL: mock_face.c did not build"; exit 1 }
& gcc -O2 -Wall -I $ClapInclude -o (Join-Path $Stage "host_test.exe") (Join-Path $here "host_test.c")
if ($LASTEXITCODE -ne 0) { Write-Output "FAIL: host_test.c did not build"; exit 1 }

$log = Join-Path $Stage "host_test_console.txt"
$p = Start-Process -FilePath (Join-Path $Stage "host_test.exe") -WorkingDirectory $Stage -NoNewWindow -PassThru `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err"
$h = $p.Handle
if (-not $p.WaitForExit(60000)) { Stop-Process -Id $p.Id -Force; Write-Output "FAIL: host_test timed out"; exit 1 }
$rc = $p.ExitCode
Get-Process CHIMERA_gui -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$Stage*" } | Stop-Process -Force
$text = Get-Content $log -Raw
if ($Out) { $text | Out-File -FilePath $Out -Encoding utf8 }
Write-Output $text
if ($Snapshot -and (Test-Path (Join-Path $Stage "shm_snapshot.bin"))) { Copy-Item (Join-Path $Stage "shm_snapshot.bin") $Snapshot -Force }
exit $rc
