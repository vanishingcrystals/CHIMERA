# Brain

`CHIMERA_dsp.dll`: the limiter, the circuit models and the link to ngspice.

| File | |
|---|---|
| `src/cx_core.F90` | limiter |
| `src/cx_halfband.F90` | oversampling filters, true-peak stage |
| `src/cx_circuits.F90` | circuit models (Tier A) |
| `src/cx_tierb.F90` | live ngspice circuits (Tier B) |
| `src/cx_ngspice.F90` | ngspice library interface |
| `src/cx_platform.F90` | Windows and Linux calls |
| `src/cx_api.F90` | exported functions |
| `src/cx_kinds.F90` | shared helpers |
| `design/` | scripts that generate the two `.inc` files |

## Build

```powershell
$env:PATH = "C:\msys64\mingw64\bin;$env:PATH"
cd src
gfortran -cpp -O2 -march=x86-64 -mtune=generic -Wall -Wno-unused-dummy-argument -ffree-line-length-none `
  -D_WIN32 -Wframe-larger-than=65536 -shared -o CHIMERA_dsp.dll `
  cx_kinds.F90 cx_platform.F90 cx_ngspice.F90 cx_tierb.F90 cx_halfband.F90 cx_circuits.F90 cx_core.F90 cx_api.F90 `
  CHIMERA_dsp.def -static -static-libgfortran -static-libgcc
```

A frame size warning means a large array ended up on the stack, which can crash a host.

## Tests

`<ng>` is `libngspice-0.dll` with its DLLs beside it. Each script returns 1 if it fails. Point
`LOCALAPPDATA` at a temporary folder first, because each instance copies ngspice there.

| Command | Checks |
|---|---|
| `python tests/brain_tests.py <dll> <ng>` | null, bypass, true peak, distortion, repeatability |
| `python tests/tp_adversarial.py <dll>` | true peak on difficult signals |
| `python tests/tierb_stress.py <dll> <ng>` | opening and closing ngspice quickly |
| `python tests/tierb_memory.py <dll> <ng>` | memory use |
| `python tests/tierb_realtime.py <dll> <ng>` | timing at real speed |
| `python tests/tierb_offline_fail.py <dll> <ng>` | ngspice stopping during a render |
| `python tests/tierb_race.py <dll> <ng>` | timer and render thread at once |
| `stacktest.exe <dll> 128` | small thread stacks |

`compare_circuits.py` compares the Tier A models with ngspice. It needs the waveform files that
`02_circuits/spice/run_all.sh` writes.
