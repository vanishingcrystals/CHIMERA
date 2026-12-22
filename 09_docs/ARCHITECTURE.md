# Architecture

CHIMERA is three programs.

| | File | Language | Job |
|---|---|---|---|
| Brain | `CHIMERA_dsp.dll` | Fortran, 64-bit | sound engine and circuit models |
| Spine | `CHIMERA.clap` | FreeBASIC, 64-bit | the plugin: talks to the host, owns the parameters |
| Face | `CHIMERA_gui.exe` | DarkBASIC Pro, 32-bit | the window, a separate process |

The Spine loads the Brain and starts the Face. The Face can crash without stopping the audio. Shared
memory is never touched from the audio thread, and the Brain does not allocate, lock or read files there.

## Parameters

| ID | Name | Range | Default |
|---|---|---|---|
| 0 | INPUT | 0-100 % | 0 |
| 1 | CEILING | -3.0 to 0.0 dBTP | -1.0 |
| 2 | TWIN | 0-100 % | 30 |
| 3 | INERTIA | 30-90 Hz | 60 |
| 4 | MELT | 0-100 % | 25 |
| 5 | SEEK | 0.5-5.0 ms | 2.0 |
| 6 | LINK | 0-100 % | 100 |
| 7 | RPM | 1200, 3600, 7200 | 3600 |
| 8 | BYPASS | off, on | off |
| 9 | DELTA | off, on | off, not saved |

INPUT drive in dB is 18 * (INPUT/100)^1.35. All parameters except DELTA can be automated. INPUT also
takes CLAP modulation.

## Circuits

Each part of the limiter follows a circuit from one of three machines: a Commodore 64, an IBM 350 RAMAC
disk file and a Toshiba RAS-225PKHV air conditioner. The sheet numbers refer to
`02_circuits/docs/CHIMERA_schematics.pdf`.

| Part of the limiter | Circuit | Sheet |
|---|---|---|
| parameter smoothing | C64 serial bus line | 5 |
| fade-in after activation | C64 power-on reset (556) | 3 |
| attack, SEEK | RAMAC head positioning servo | 6 |
| level sensing, LINK | RAMAC read amplifier | 7 |
| control clock, RPM | RAMAC spindle motor | 8 |
| release, INERTIA | Toshiba control micros and inverter | 10, 11 |
| MELT | Toshiba heat path with a fictional "Red Mercury" slug | 12 |
| TWIN voice | C64 SID output stage and power supply | 2, 4 |
| TWIN diffusion | RAMAC clock oscillators, clocked by SID noise | 9 |

Circuits are modelled in two ways:

- **Tier A:** per-sample models in Fortran, always running. The constants come from the ngspice
  simulations in `02_circuits`.
- **Tier B:** the slow circuits run live in ngspice on its own thread and trade values with the Brain
  every 10 ms of audio. If ngspice is missing, late or stopped, Tier A takes over.

Some circuits are "bent", as in circuit bending. The bends are marked on the schematics. Those on the
RAMAC and the Toshiba unit run on mains or high voltage and exist in simulation only.

## Signal flow

1. INPUT drive, plus the TWIN signal from the previous sample, then the MELT tilt.
2. Upsampling to 705.6 or 768 kHz.
3. Peak detection with a 5 ms look-ahead. LINK mixes each channel with the louder one.
4. Gain: the servo model sets the attack over SEEK. The release time constant is 6 / f seconds, where f
   is the inverter frequency, up to INERTIA. Heavy work and long limiting slow it down; bass speeds it up.
5. Clamp and downsample.
6. True-peak stage: looks for peaks between the output samples and turns the gain down ahead of them.
   It does nothing when there is nothing to catch.
7. The removed signal goes through the SID stage and the diffusion, scaled by TWIN, back to step 1.

DELTA plays the removed signal. BYPASS plays the input, delayed by the plugin's latency.

| Sample rate | 44.1 kHz | 48 kHz | 88.2 kHz | 96 kHz | 176.4 kHz | 192 kHz |
|---|---|---|---|---|---|---|
| Latency in samples | 346 | 366 | 493 | 532 | 927 | 1005 |

## Window and VST3

The Face always floats. Placing a DarkBASIC window inside another program's window crashes it. VST3 hosts
only accept an embedded editor, so there the Spine draws a small panel that opens the floating window.

Without `CHIMERA_gui.exe` the host shows its own generic controls.

## Shared memory

8192 bytes, named `Local\CHIMERA_<pid>_<module>_<instance>`. Every field is 32 bits.

| Offset | Field | Written by |
|---|---|---|
| 0 | magic "CHMR" | Spine |
| 4 | version, 2 | Spine |
| 8 | instance number | Spine |
| 12 | Spine heartbeat | Spine |
| 16 | Face heartbeat | Face |
| 20 | quit request | Spine |
| 24 | Face ready | Face |
| 28, 32 | unused, 0 | |
| 36 | owner window | Spine |
| 40 | Face window | Face |
| 44 | DPI, always 100 | Spine |
| 48 | visible | Spine |
| 56 | parameter values, float[16] | Spine |
| 120 | parameter counters, uint[16] | Spine |
| 184 | values from the Face, float[16] | Face |
| 248 | counters from the Face, uint[16] | Face |
| 312 | gesture, uint[16]: 1 begin, 2 move, 3 end | Face |
| 376 | meter counter | Spine |
| 380 | gain reduction, dB | Spine |
| 384 | held gain reduction, dB | Spine |
| 388 | newest history bin | Spine |
| 392 | release time, ms | Spine |
| 400 | input history, float[512] | Spine |
| 2448 | output history, float[512] | Spine |
| 4496 | gain reduction history, float[512] | Spine |

The Face writes the value, then the gesture, then the counter. The Spine reads the counter first.

## Main sources

- T. Noyes and W. E. Dickinson, "The Random-Access Memory Accounting Machine, II", IBM Journal of
  Research and Development 1(1), 1957
- IBM 227-3534-0, customer engineering manual, 350 File
- Toshiba Review 36-9 (1981) and 37-7 (1982)
- M. Iida, Reito 56(644), 1981
- Commodore 64 schematic 326106 and the MOS 6581 datasheet
- ITU-R BS.1770-4
