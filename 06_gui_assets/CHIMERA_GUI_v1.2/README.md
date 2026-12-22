# CHIMERA GUI kit 1.2

Artwork for the CHIMERA window. POV-Ray renders the hardware, Julia works out the dial scales, and Python
prints, lights and cuts the sheets.

`1x` is 1255 x 460 pixels and `2x` is 2510 x 920. The panel is a 4U rack face, 482.6 x 177 mm at 2.6 pixels
per mm. All positions are in `manifest.json`.

## Layers, bottom to top

1. `body/panel_background.png`
2. level history, drawn by the program inside `display.plot`
3. `display/glass_overlay.png`
4. `display/gr_bar_sheet.png` and `display/gr_hold.png`
5. knobs, switch and buttons
6. gain reduction readout and tooltip

## Sheets

Frames run left to right, top to bottom, starting at 1.

| Sheet | Grid | Cell at 1x | Frames |
|---|---|---|---|
| `knobs/knob_hero_sheet.png` | 16 x 8 | 124 | 128 |
| `knobs/knob_small_sheet.png` | 16 x 8 | 58 | 128 |
| `switches/rpm_toggle_sheet.png` | 3 x 1 | 58 | 1200, 3600, 7200 |
| `buttons/delta_sheet.png`, `buttons/bypass_sheet.png` | 2 x 1 | 58 | off, on |
| `display/gr_bar_sheet.png` | 65 x 1 | 20 x 192 | lit segments + 1 |

Knob frame: `1 + round(127 * (value - min) / (max - min))`. The pointer turns 300 degrees.

Gain reduction segments: `ceil(64 * log10(1 + dB) / log10(21))`. The thresholds are in the manifest.

## Colours

| Name | sRGB |
|---|---|
| panel | 214 205 186 |
| ink | 40 38 35 |
| cherry | 194 8 20 |
| glass | 27 26 24 |
| phosphor | 228 216 188 |

## Fonts

Michroma, D-DIN and IBM Plex Mono, all under the SIL Open Font License. The licences are in `fonts/`.

## Rebuilding

The scripts expect `spec.json` and `fonts/` in the project root, code in `src/` and temporary files in
`build/`. Here `source/` holds what was in `src/`.

```
julia  src/julia/scales.jl .
julia  src/julia/demo.jl .
julia  src/julia/demo.jl . 92 -0.3 demo_signal_hard.json
python src/python/geom.py
bash   src/pov/render_knobs.sh
bash   src/pov/render_static.sh
python src/python/build.py
python src/python/verify.py <kit>
```
