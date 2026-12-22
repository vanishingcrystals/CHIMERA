# 02 · Circuits

The circuitry behind CHIMERA: a Commodore 64 (primary), an IBM 350 RAMAC disk file (secondary) and a
Toshiba RAS-225PKHV inverter air conditioner (tertiary), fused and circuit-bent. Every function of
the limiter is driven by one of these circuits (see `09_docs/ARCHITECTURE.md`).

| Folder | Contents |
|---|---|
| `docs/CHIMERA_schematics.pdf` | 12 A3 sheets drawn in LaTeX/circuitikz; `docs/png/` has a PNG of each |
| `docs/CIRCUITS_TEST_REPORT.md` | what each netlist was tested for, against which source, and the results |
| `docs/plots/` | one figure per circuit, made from the simulation data |
| `tikz/` | the schematic sources (`CHIMERA_schematics.tex` + `sheets/s01…s12`) |
| `spice/` | eleven ngspice netlists, `lib/parts.lib`, `run_all.sh`, and `results/` (summaries) |
| `analysis/` | post-processing: NTC fit, motor analysis, rail table, plots |

Bends are drawn in red dashed boxes and labelled B-P1…B-T1. **Bends on the RAMAC and the Toshiba
unit (mains, a 150 V servo supply, valves, a ~280 V DC bus) exist in simulation only. Never try
them on real hardware.**

## Re-running

```
cd spice && ./run_all.sh                 # ngspice 42+, python3 with numpy, scipy, matplotlib
cd ../tikz && xelatex CHIMERA_schematics.tex && xelatex CHIMERA_schematics.tex
```
The schematics use the fonts in `06_gui_assets/CHIMERA_GUI_v1.2/fonts` (D-DIN, IBM Plex Mono).
`run_all.sh` writes the raw waveform files (`results/*.dat`, about 130 MB); they are not included.

## Where each number comes from

Each sheet's notes block separates **documented** values (with the document and page), **ASSUMED**
values (engineering estimates where no source gives one) and the **measured** results. The Red
Mercury slug is fictional by design.
