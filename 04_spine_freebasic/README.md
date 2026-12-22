# Spine

`CHIMERA.clap`: the plugin the host loads.

| File | |
|---|---|
| `src/chimera.bas` | the plugin |
| `src/clap.bi` | CLAP structures for FreeBASIC |
| `src/shm_layout.bi` | shared memory offsets |
| `src/clap_exports.def` | exports `clap_entry` |

## Build

Run this inside `src`. The `.def` path has to be relative, or the linker fails on folders with spaces.

```
fbc64 -dll -O 2 -w all chimera.bas -x CHIMERA.clap -Wl "clap_exports.def,--dynamicbase,--nxcompat,--high-entropy-va" -strip
```

`CHIMERA_dsp.dll` must sit beside `CHIMERA.clap`. ngspice is loaded from `ngspice\libngspice-0.dll` in the
same folder, or from the path in `CHIMERA_NGSPICE`.

## Tests

```
powershell -ExecutionPolicy Bypass -File tests\run_tests_win.ps1 -Scratch <temporary folder> [-FaceDir <08_bin\CHIMERA>]
```

Set `CLAP_INCLUDE` and `CLAP_VALIDATOR` first. The exit code is the number of failed tests.

| File | Checks |
|---|---|
| `host_test.c`, `mock_face.c` | shared memory and gestures |
| `stress.c` | loading and unloading quickly |
| `edge.c` | odd block sizes, text conversion, damaged states |
| `latency.c` | latency reports |
| `modtest.c` | modulation |
| `guihost.c`, `mock2.c` | opening, closing and restarting the window |
| `vst3h.cpp` | the VST3 version |
| `e2e.c` | the plugin with the real window |
