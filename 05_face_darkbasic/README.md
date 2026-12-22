# Face

`CHIMERA_gui.exe`: the window. The plugin starts it and shares a block of memory with it.

| File | |
|---|---|
| `CHIMERA_gui.dba` | the program |
| `chimera_layout.dba` | positions, generated from the GUI kit |
| `CHIMERA_gui.dbpro` | project file for the DarkBASIC Pro editor |
| `runtime_bundle.txt` | DarkBASIC DLLs that must sit beside the exe |

## Build

Needs DarkBASIC Professional U5.5 in `C:\DarkBasicPro`.

```
powershell -ExecutionPolicy Bypass -File tools\compile_face.ps1 -OutDir <folder>
```

If you build in the editor instead, keep `graphics mode=hidden` in the project file, or a black window
flashes at every start. Then run `tools\set_largeaddressaware.py` on the exe.

These go beside `CHIMERA.clap`: the exe, the DLLs from `runtime_bundle.txt`, and `gui\1x` from the GUI kit.
Without the DLLs the window does not open in FL Studio.

After changing the kit, regenerate the layout:

```
python tools\make_layout.py ..\06_gui_assets\CHIMERA_GUI_v1.2\manifest.json chimera_layout.dba
```

## Using it

- Drag a knob up or down. Shift for fine, mouse wheel for steps, Ctrl-click or double-click to reset.
- RPM: click the upper, middle or lower third for 7200, 3600 or 1200.
- DELTA and BYPASS: click to switch.

The window has one size, 1255 x 460. DarkBASIC Pro cannot open a window wider than the screen, so the
double-size artwork is not used.

## Tests

```
powershell -ExecutionPolicy Bypass -File tests\run_face_tests.ps1 -Out <temporary folder>
```

This opens the window several times. Leave the mouse alone while it runs. Real mouse input has to be
tried by hand; the tests feed the mouse code through shared memory in a special build.
