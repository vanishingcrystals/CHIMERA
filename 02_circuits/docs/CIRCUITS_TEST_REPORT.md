# CHIMERA circuits: test report

All netlists ran in ngspice 42 (batch mode) on Linux; `spice/run_all.sh` reproduces every number
below in about 20 seconds, then the post-processing (`analysis/*.py`) and the plots in
`docs/plots/`. Each section gives what was tested, what was expected and from where, and what came
out. Values marked ASSUMED are engineering estimates where no source gives the number (they are
also marked on the schematic sheets).

## P1: C64 power tree with the rail-starve bend (sheet 2) · `c64_psu.cir`

Source: C64 schematic 326106 sheet 1 (9 VAC from CN7, CR4 bridge, C19 2200 µF, 7805 VR2; CR5/CR6
charge pump with C88/C90 470 µF feeding the 7812 VR1). Load: SID VDD 25 mA (6581 datasheet typical),
+5 V 150 mA lumped. Bend B-P1: a resistor in series with the 7812's input.

| Starve | 7812 input (avg) | +12 V (avg / min) |
|---|---|---|
| stock | 20.87 V | 11.999 / 11.999 V |
| 120 Ω | 17.27 V | 11.999 / 11.999 V |
| 220 Ω | 14.27 V | 11.991 / 11.923 V |
| 330 Ω | 10.96 V | 8.962 / 8.716 V |

The regulator holds until its input falls to about 14 V (2 V dropout, ASSUMED), so dropout starts
near 200 Ω. `analysis/rail_table.py` measures the same circuit as the plugin runs it (starve
0.5 + 220·MELT Ω, SID 25–40 mA with load) on a 7 × 5 grid; the Brain interpolates that table. The
7812 only drops out above MELT ≈ 0.6 under load; at MELT 100 % and full load the rail is 8.05 V.
Plot: `p1_c64_psu.png`.

## P2: 556 power-on reset (sheet 3) · `c64_reset556.cir`

Source: 326106 sheet 1, U20 NE556 timer 2, R34 47k, C24 10 µF, R50 1M / C105 0.1 µF on the
trigger, U8 7406 to /RESET. Expected 1.1·R·C.

| | Expected | Measured |
|---|---|---|
| stock, R34 47k | 517 ms | 516.9 ms |
| bent, R34 1k, R50 100k | 11.0 ms | 11.49 ms |

The bend also needs R50 at 100k: with 1M the trigger RC holds the latch for R50·C105·ln 1.5 =
40.5 ms, longer than the timing itself. CHIMERA mutes for 11.49 ms after activation, then fades in
over 33 ms. Plot: `p2_c64_reset556.png` (the ramp before 0.6 ms is the 1 ms supply rise).

## P3 / P5: SID output stage and filter capacitors (sheet 4) · `c64_sid_out.cir`

Source: 326106 sheet 2 (U18 6581 AUDIO OUT, R6 1k, FB13, R7, C37 1000 pF, Q8 PN2222 follower, R38,
C13 10 µF), 6581 datasheet (6 V DC on AUDIO OUT, 3 V p-p, 1 kΩ source, EXT IN 100k). Load 10k
(ASSUMED). Bend B-P3: R7 on a pot. −3 dB points are measured 3 dB below the 1 kHz gain.

| R7 | gain at 1 kHz | −3 dB high | −3 dB low | Q8 emitter (DC) |
|---|---|---|---|---|
| 10k | −1.40 dB | 16 661 Hz | 1.58 Hz | 4.52 V |
| 22k | −2.01 dB | 8 207 Hz | 1.56 Hz | 4.26 V |
| 47k | −3.23 dB | 4 506 Hz | 1.49 Hz | 3.79 V |
| 100k | −5.52 dB | 2 866 Hz | 1.34 Hz | 3.07 V |

Bend B-P5 is the datasheet's own law, FCmax = 2.6·10⁻⁵ / C: 55.3 kHz at the stock 470 pF, 2.6 kHz
at 10 nF. Plot: `p3_c64_sid_out.png`.

## P4: IEC bus line as a CV line (sheet 5) · `c64_iec_cv.cir`

Source: 326106 sheet 1 CN4, RP3 3.3k pull-ups, U8 7406 drivers. Bend B-P4: 4.7 µF at the
listener, 100k listener load (ASSUMED). Expected tau = (3.3k ∥ 100k)·4.7 µF = 15.01 ms.
Measured: **15.0087 ms**; a 5 V step settles at 4.83 V (the 100k divider). Plot: `p4_c64_iec_cv.png`.

## R1: RAMAC spindle motor (sheet 8) · `ramac_motor.cir` + `analysis/motor_analysis.py`

Source: Noyes & Dickinson 1957 (1200 rpm; capacitor-start induction-run motor; speed within 1 %
for ±10 % supply; up to speed in under a minute). Equivalent-circuit values ASSUMED (R1 1.5 Ω,
X1 1.9 Ω, R2 2.1 Ω, X2 1.9 Ω, XM 45 Ω, 220 V). The load torque is set so that the slip at 220 V is
0.92 % (1189 rpm).

| Supply | Slip | Speed |
|---|---|---|
| 198 V | 1.120 % | 1186.56 rpm |
| 220 V | 0.920 % | 1188.96 rpm |
| 242 V | 0.774 % | 1190.71 rpm |

Speed change over ±10 %: **0.35 %** (paper: under 1 %). Load 2.281 N·m, 284 W at the shaft.
Disk array J = 4.83 kg·m² (52 solid aluminium disks, 24 in × 0.1 in); spin-up to 99 % with the
rated 8.9 N·m start torque: **59.9 s** (paper: under a minute). Near synchronism the torque is
T = 266.5·s − 0.198 N·m (fit over 0.2–2 % slip), used by the Brain and by Tier B.
Plot: `r1_ramac_motor.png`.

## R2: RAMAC access servo (sheet 6) · `ramac_servo.cir`

Source: CE manual 227-3534-0 (350 File, pp. 62–98) and Noyes & Dickinson Fig. 3: potentiometer on a
150 V floating supply, differentiating clutch amplifier, magnetic-powder clutches, tachometer
feedback "to a smooth stop without oscillation or overshoot". The time base is rescaled from
the drive's 0.1–0.75 s into the 0.5–5 ms SEEK range: ωn = 8/SEEK, ζ = 1 (tach gain, bend B-R2),
coil tau = SEEK/40, amplifier limit 60 V. Expected: 99.5 % settling in about one SEEK, no overshoot.

| SEEK | 99.5 % settling, 0 → 12 dB | peak | 3 → 36 dB |
|---|---|---|---|
| 0.5 ms | 0.497 ms | 12.000 dB | 0.506 ms |
| 2 ms | 1.990 ms | 12.000 dB | 2.026 ms |
| 5 ms | 4.974 ms | 12.000 dB | 5.064 ms |

Plot: `r2_ramac_servo.png`.

## R3: RAMAC read amplifier (sheet 7) · `ramac_readamp.cir`

Source: CE manual 227-3534-0: two-stage coupling, push-pull rectifier, OR cathode follower, AGC
capacitor. Coupling: two buffered 0.1 µF / 20.6 kΩ stages (77.3 Hz each). Expected combined −3 dB
at 77.3 Hz × 1.554 = 120.0 Hz. Measured: **120.05 Hz**; 60 Hz is down 8.49 dB, 1 kHz 0.05 dB. The
OR follower's envelope equals the louder channel's (1 kHz left 0.986, 60 Hz right 0.303, OR 0.986).
Plot: `r3_ramac_readamp.png`.

## R4: RAMAC twin clock oscillators (sheet 9) · `ramac_twinosc.cir`

Source: CE manual 227-3534-0 (Disk Clock 3.01.01: oscillators 2D6/2F6a and 2F6b, AK units
2D7a/2D7b, clock-switching trigger 2E7) and Noyes & Dickinson's "self-clocking system". The netlist
runs at the drive's own 90.91 kHz (11 µs bit period); CHIMERA divides the time base by 45 (bit clock
2.02 kHz) and takes its read bits from the SID noise LFSR (23-bit, taps 22 and 17). Expected: after a read bit the idle oscillator restarts
at its mid-point heading down. Measured: first switch at 22.06 µs; oscillator B just after
the switch at −0.770, then −0.973 (heading down). Plot: `r4_ramac_twinosc.png`.

## T1: Toshiba inverter power stage (sheet 10) · `toshiba_inverter.cir`

Source: Toshiba Review 37-7 (1982) Fig. 3 and Table 1: single-phase 100 V, voltage doubler, six
power transistors, three-phase 90–185 V at 30–90 Hz, sine-approximation PWM. ASSUMED: reactor
6 mH, capacitor block 2 × 1500 µF, carrier 450 Hz (read from Iida 1981 Fig. 2), third-harmonic
injection with the modulation index capped at 1.15, RC snubbers, compressor as an R-L star.
Integration: gear (trapezoidal integration rang on the bus).

| Output | Bus avg / min | Line voltage, fundamental (V/f target) | Input current |
|---|---|---|---|
| 30 Hz | 237.6 / 233.4 V | 88.6 V (90.0) | 4.07 A |
| 60 Hz | 224.9 / 218.7 V | 126.8 V (137.5) | 6.73 A |
| 90 Hz | 220.4 / 213.2 V | 171.4 V (185.0) | 7.87 A |

The bus sags under load and 185 V is not reached at 90 Hz with these assumed values; a stiffer
capacitor block would close the gap. Only the input-current column is used by CHIMERA (release
cap and heat). Plot: `t1_toshiba_inverter.png`.

## T2 / T3: the micros' release law (sheet 11)

No netlist: the 4-bit micros are logic. Source: Toshiba Review 37-7 Fig. 4 (zone ladder a–h = 90,
80, 70, 60, 50, 40, 30 Hz, STOP; 0.5 °C bands; time element) and §4.2.2 (peak-current release,
"little by little"); SVM-05019 Fig. 6-2-3 for the speed-down / speed-keep line pair. Implemented
in `03_brain_fortran/src/cx_circuits.F90` (`inverter_tick`); the line pair is 7.0 A / 6.5 A.

## T4: heat path, Red Mercury slug, NTC (sheet 12) · `toshiba_thermal.cir` + `analysis/ntc_fit.py`

NTC: Toshiba service manual SVM-13050-6 p. 58, 10 kΩ sensors, standard column, 0–100 °C. Steinhart–
Hart fit A = 1.246302e-3, B = 2.195715e-4, C = 1.097619e-7; worst error over the table 86.5 mK;
β(0/25 °C) = 3967 K. The slug sits near −40 °C, below the table: those resistances are
extrapolations (612 kΩ at 225.65 K, 309 kΩ at 235.65 K) and are labelled so.

Heat path (electrical analogue, V = K, A = W, F = J/K, Ω = K/W): heatsink 20 J/K, 3.0 K/W to
ambient, 0.1 K/W to the slug, slug 0.5 K/W to a 225.65 K cold plate; slug 1 cm³ of the fictional
20.2 g/cm³ material with mercury's specific heat 0.14 J/(g·K) and latent heat 11.4 J/g (ASSUMED);
latent heat in enthalpy form. Comparator: set at 2.545 V (sensor 235.55 K), clear at 2.616 V
(234.69 K). 60 W from 1 s to 21 s:

| | Measured |
|---|---|
| melt flag on | 6.77 s |
| fully liquid | about 15 s |
| slug maximum | 243.25 K |
| melt flag off | 39.31 s |

Plots: `t4_toshiba_thermal.png`, `t4_toshiba_ntc.png`.

## The fused slow board (Tier B) · `frankenboard_tierB.cir`

The C64 rail with the starve bend, the inverter-current table, the heat path with slug and NTC
comparator, and the RAMAC spindle ODE in one netlist, driven by three `EXTERNAL` sources. The
stand-alone copy (`tests/frankenboard_tierB_standalone.cir`) runs it with a full-load burst from
2 to 12 s at MELT 100 % and 90 Hz: the rail falls to 7.6–8.5 V, the slug reaches its melting point
and half melts, the spindle slows from 1189 to 1183 rpm and recovers. Plot: `tierb_frankenboard.png`.
The same netlist driven by the plugin's engine (chunked, lock-step) matches this batch run to
0.069 V on the rail and 0.014 K on the slug (`03_brain_fortran/results/test_tierb_report.txt`).

## Tier A models against these netlists

`03_brain_fortran/tests/compare_circuits.py` runs the Brain's per-sample models with the same
stimuli and compares: 26 of 26 checks pass (`03_brain_fortran/results/circuits_vs_ngspice.txt`).
Two models were corrected by this test: the SID stage had read the −3 dB points as
pole frequencies (0.9 dB error at R7 100k, now 0.33 dB), and the servo integrator needed
sub-steps at SEEK 0.5 ms (settling 3.3 % late, now 2.1 %).
