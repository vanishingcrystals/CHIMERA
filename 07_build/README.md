# Build

```
powershell -ExecutionPolicy Bypass -File 07_build\build_win64.ps1 [-SkipTests]
powershell -ExecutionPolicy Bypass -File 07_build\deploy_win64.ps1 -Elevate
```

The first builds everything into `08_bin` and runs the tests, about 15 minutes. The second installs it
and needs administrator rights.

| Needed | Expected in |
|---|---|
| MSYS2 mingw-w64 gcc and gfortran | `C:\msys64\mingw64\bin` |
| FreeBASIC 1.10.1 win64 | `C:\FreeBASIC-1.10.1-winlibs-gcc-9.3.0` |
| DarkBASIC Professional U5.5 | `C:\DarkBasicPro` |
| Python 3 with numpy, scipy and Pillow | `python` on the path |
| CLAP headers | `CLAP_INCLUDE` |
| clap-validator 0.3.2 | `CLAP_VALIDATOR` |
| Steinberg's VST3 validator | path at the top of `build_win64.ps1` |
| ngspice 42 DLLs | `vendor\ngspice-42-msys2` |

Leave out `-Scratch`, or keep the folder path short: Windows limits paths to 260 characters.
