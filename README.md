# CHIMERA

A true-peak brickwall limiter for Windows, as a 64-bit CLAP and VST3 plugin, by Vanishing Crystals.

![The CHIMERA window, showing test data](05_face_darkbasic/results/face_screenshot_v2.1.png)

Behind every function sits a simulated circuit taken from one of three machines: a Commodore 64, an
IBM 350 RAMAC disk file from 1956, and a 1981 Toshiba inverter air conditioner. The RAMAC's head
positioning servo sets the attack. The Toshiba's inverter control sets the release. The C64's sound
chip colours the signal the limiter takes away before it is fed back in. Most circuits run per sample
in Fortran; the slow ones can run live in ngspice.

- Output true peak at or under the ceiling, on 4x and 8x meters and the ITU-R BS.1770-4 filter
- Up to 32x internal oversampling (16x at 44.1 and 48 kHz)
- Fixed latency: 346 samples at 44.1 kHz, 366 at 48 kHz, 532 at 96 kHz
- Sample-exact bypass, and a DELTA switch to hear only what is removed

## Download

Get the zip from [Releases](https://github.com/vanishingcrystals/CHIMERA/releases) and follow `INSTALL.txt`. Windows
10 or 11, 64-bit. The download uses the built-in circuit models; running circuits live in ngspice needs a
build from source.

## Controls

| Control | Range | What it does |
|---|---|---|
| INPUT | 0–100 % | drive into the limiter, up to +18 dB |
| CEILING | −3.0 to 0.0 dBTP | the level the output never passes |
| TWIN | 0–100 % | feeds the removed signal back in, coloured |
| INERTIA | 30–90 Hz | release speed; 90 is the fastest |
| MELT | 0–100 % | how much the plugin warms up and darkens under load |
| SEEK | 0.5–5.0 ms | attack time |
| LINK | 0–100 % | stereo link |
| RPM | 1200, 3600, 7200 | how often the release control reacts |
| DELTA | on, off | listen to the removed signal |
| BYPASS | on, off | latency-compensated bypass |

Drag a knob up or down. Hold Shift for fine steps, use the mouse wheel, and Ctrl-click or double-click
for the default.

## How it is built

Three programs, in three languages:

| Folder | Part | Language |
|---|---|---|
| `03_brain_fortran` | the sound engine and circuit models (`CHIMERA_dsp.dll`) | Fortran |
| `04_spine_freebasic` | the CLAP plugin (`CHIMERA.clap`) | FreeBASIC |
| `05_face_darkbasic` | the window, a separate program (`CHIMERA_gui.exe`) | DarkBASIC Professional |

`02_circuits` has the schematics, ngspice netlists and measurements. `06_gui_assets` has the artwork
and its sources. `09_docs` has the [architecture](09_docs/ARCHITECTURE.md). Changes are in the
[changelog](CHANGELOG.md). The VST3 is the CLAP inside
[clap-wrapper](https://github.com/free-audio/clap-wrapper).

## Building it

Windows only. See [07_build/README.md](07_build/README.md) for the tools. Two things are not in this
repository:

- **The ngspice DLLs.** `vendor/ngspice-42-msys2/PROVENANCE.txt` lists the six files and their
  hashes. They come from MSYS2's `mingw-w64-x86_64-ngspice` package, version 42, and its dependencies.
  Put them in that folder.
- **DarkBASIC Professional**, installed in `C:\DarkBasicPro`.

Tell the scripts where the test tools are, then build and install:

```powershell
$env:CLAP_INCLUDE   = "C:\path\to\clap\include"
$env:CLAP_VALIDATOR = "C:\path\to\clap-validator.exe"
powershell -ExecutionPolicy Bypass -File 07_build\build_win64.ps1 -SkipEditorHost
powershell -ExecutionPolicy Bypass -File 07_build\deploy_win64.ps1 -Elevate
```

The path to Steinberg's VST3 validator is set at the top of `build_win64.ps1`.

## Known limits

- Tested with clap-validator (0 failures), Steinberg's VST3 validator (47 of 47) and purpose-built
  test hosts, but not yet in a real DAW. Real mouse input is not covered by the tests either.
- A mathematically ideal reconstruction can read over the ceiling on material with strong energy near
  the top of the band: up to 1.35 dB in the harshest synthetic test.
- The window has one size, 1255 × 460, scaled by Windows.
- Sample rates outside 8–400 kHz pass through without limiting.

## Safety

The circuit bends on the RAMAC and the Toshiba unit involve mains voltage, a 150 V supply, valves and a
280 V DC bus. They exist in simulation only. Never try them on real equipment.

"Red Mercury", the material that melts behind the MELT knob, is a hoax. It is used here on purpose, as
fiction.

## Licence

CHIMERA's own code and artwork: see [LICENSE](LICENSE). Fonts, clap-wrapper, ngspice and the other
third-party parts keep their own licences: see [09_docs/THIRD_PARTY.md](09_docs/THIRD_PARTY.md).
