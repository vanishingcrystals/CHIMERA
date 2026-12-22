# build_patched_wrapper.ps1 - rebuild chimera-patch\clap-as-vst3_x64.vst3 from clap-wrapper 0.14.0 sources
# plus null-component-handler.patch, with the toolchain the original wrapper was built with.
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File build_patched_wrapper.ps1 [-Source <clap-wrapper dir>]
#        [-SdkRoot <dir holding clap\ and vst3sdk\>] [-Work <short folder>] [-Out <folder>]
#
# Needs: Visual Studio 2026 (generator "Visual Studio 18 2026", MSVC 14.51) and CMake. No network:
# the CLAP 1.2.6 and VST3 3.8.0 SDK sources are taken from -SdkRoot (default: the cpm\ folder of the
# wrapper build). Keep -Work short; default 07_build\_wb, deleted at the end.
param(
    [string]$Source = "C:\Development\clap-wrapper-0.14.0\clap-wrapper-0.14.0",
    [string]$SdkRoot = "",
    [string]$Work = "",
    [string]$Out = $PSScriptRoot,
    [string]$CMake = "C:\Program Files\CMake\bin\cmake.exe",
    [switch]$KeepWork,
    [switch]$PatchOnly          # copy + patch the sources into -Work and stop (checks the patch sites)
)
$ErrorActionPreference = "Stop"
if ($SdkRoot -eq "") { $SdkRoot = Join-Path $Source "build-x64\cpm" }
if ($Work -eq "") { $Work = Join-Path (Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent) "07_build\_wb" }
foreach ($p in @($CMake, (Join-Path $Source "src\wrapasvst3.cpp"), (Join-Path $SdkRoot "clap\include\clap\clap.h"),
                 (Join-Path $SdkRoot "vst3sdk\public.sdk\source\main\pluginfactory.cpp"))) {
    if (-not (Test-Path $p)) { throw "missing: $p" }
}
if (Test-Path $Work) { Remove-Item $Work -Recurse -Force }
$src = Join-Path $Work "src"; $bld = Join-Path $Work "b"
New-Item -ItemType Directory -Force -Path $src | Out-Null
Get-ChildItem $Source -Force | Where-Object { $_.Name -notmatch '^build' -and $_.Name -ne '.git' } | ForEach-Object { Copy-Item $_.FullName $src -Recurse -Force }

# ---- the patch (null-component-handler.patch), applied by exact replacement
$f = Join-Path $src "src\wrapasvst3.cpp"
$t = [IO.File]::ReadAllText($f)
$nl = if ($t.Contains("`r`n")) { "`r`n" } else { "`n" }
$edits = @(
    @("  this->componentHandler->restartComponent(vstflags);$nl}",
      "  // CHIMERA patch: a host may load state before it sets a component handler (the Steinberg$nl  // validator's `"Parameter Bypass persistence`" test does) - latency_changed() already checks$nl  if (this->componentHandler) this->componentHandler->restartComponent(vstflags);$nl}"),
    @("  // TODO: this could also be kIoChanged, we have to check this$nl  this->componentHandler->restartComponent(Vst::RestartFlags::kLatencyChanged);",
      "  // TODO: this could also be kIoChanged, we have to check this$nl  if (this->componentHandler)  // CHIMERA patch: as in latency_changed()$nl    this->componentHandler->restartComponent(Vst::RestartFlags::kLatencyChanged);"))
# already patched sources are accepted
$guarded = @(
    'if \(this->componentHandler\)\s*this->componentHandler->restartComponent\(vstflags\);',
    'void ClapAsVst3::tail_changed\(\)\s*\{[^}]*?if \(this->componentHandler\)[^;{}]*this->componentHandler->restartComponent\(Vst::RestartFlags::kLatencyChanged\);')
for ($k = 0; $k -lt $edits.Count; $k++) {
    $e = $edits[$k]
    $n = ([regex]::Matches($t, [regex]::Escape($e[0]))).Count
    if ($n -eq 0 -and [regex]::IsMatch($t, $guarded[$k])) { Write-Host "patch site $($k + 1): already guarded in the source tree, left as it is"; continue }
    if ($n -ne 1) { throw "patch site $($k + 1) found $n times (expected 1): $($e[0].Substring(0, [Math]::Min(50, $e[0].Length)))" }
    $t = $t.Replace($e[0], $e[1])
    Write-Host "patch site $($k + 1): patched"
}
[IO.File]::WriteAllText($f, $t)
Write-Host "patched $f"
if ($PatchOnly) { Write-Host "(-PatchOnly: no build; the patched copy is in $src)"; return }

# ---- configure + build (Release, static CRT, single-file VST3 like the original)
$sdkC = (Join-Path $SdkRoot "clap") -replace '\\', '/'; $sdkV = (Join-Path $SdkRoot "vst3sdk") -replace '\\', '/'
& $CMake -S $src -B $bld -G "Visual Studio 18 2026" -A x64 "-DCLAP_WRAPPER_OUTPUT_NAME=CHIMERA" "-DCLAP_SDK_ROOT=$sdkC" "-DVST3_SDK_ROOT=$sdkV" "-DCLAP_WRAPPER_WINDOWS_SINGLE_FILE=ON"
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }
& $CMake --build $bld --config Release --target CHIMERA_as_vst3 -- /m
if ($LASTEXITCODE -ne 0) { throw "cmake build failed" }
$bin = Join-Path $bld "Release\CHIMERA.vst3\Contents\x86_64-win\CHIMERA.vst3"
if (-not (Test-Path $bin)) { throw "no output at $bin" }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
Copy-Item $bin (Join-Path $Out "clap-as-vst3_x64.vst3") -Force
Write-Host ("built {0}  {1} bytes  SHA-256 {2}" -f (Join-Path $Out "clap-as-vst3_x64.vst3"), (Get-Item $bin).Length, (Get-FileHash $bin -Algorithm SHA256).Hash)
Write-Host "(MSVC output is not bit-reproducible: a rebuild differs in timestamps/PDB GUID; update the SHA-256 pinned in 07_build\build_win64.ps1 and PROVENANCE.txt if you replace the vendored binary)"
if (-not $KeepWork) { Remove-Item $Work -Recurse -Force }
