# Third-party software

| Component | Used in | Licence |
|---|---|---|
| ngspice 42 | `ngspice/libngspice-0.dll` | mostly BSD, parts LGPL and MPL |
| FFTW 3.3.11 | `ngspice/libfftw3-3.dll` | GPL-2.0-or-later |
| GCC runtime | `ngspice/*.dll`, `CHIMERA_dsp.dll` | GPL-3.0 with the GCC Runtime Library Exception |
| winpthreads | `ngspice/libwinpthread-1.dll` | MIT-style |
| FreeBASIC runtime | `CHIMERA.clap` | LGPL with a static-linking exception |
| CLAP headers | build only | MIT |
| clap-wrapper 0.14.0, patched | `CHIMERA.vst3` | MIT |
| Steinberg VST 3 SDK 3.8.0 | `CHIMERA.vst3` | MIT |
| DarkBASIC Professional U5.5 runtime | `CHIMERA_gui.exe` and its DLLs | retail version, not the MIT-licensed 2016 release |
| Michroma, D-DIN, IBM Plex Mono | artwork | SIL Open Font License 1.1 |

Licence texts are in `vendor/` and in the GUI kit's `fonts/` folder. VST is a trademark of Steinberg Media
Technologies GmbH.

FFTW is only there because the MSYS2 build of ngspice needs it. To avoid the GPL, leave out the `ngspice`
folder (CHIMERA then uses its built-in circuit models) or build ngspice without FFTW.
