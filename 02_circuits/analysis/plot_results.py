"""Plots of every CHIMERA circuit simulation, plus the inverter harmonic analysis.

Reads ../spice/results/*.dat (made by ../spice/run_all.sh), writes ../docs/plots/*.png and
../spice/results/toshiba_inverter_fft.txt.  usage: python3 -I plot_results.py
"""
import os, re
import numpy as np
import matplotlib
matplotlib.use('Agg')
import matplotlib.pyplot as plt

HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(HERE, '..', 'spice', 'results')
OUT = os.path.join(HERE, '..', 'docs', 'plots')
os.makedirs(OUT, exist_ok=True)

# fixed categorical order; the same entity keeps its colour on every figure
C1, C2, C3, C4, C5 = '#2a78d6', '#eb6834', '#1baf7a', '#eda100', '#6250d6'
INK, INK2, MUTED, GRID, AXIS = '#0b0b0b', '#52514e', '#898781', '#e1e0d9', '#c3c2b7'
plt.rcParams.update({
    'figure.facecolor': '#fcfcfb', 'axes.facecolor': '#fcfcfb', 'savefig.facecolor': '#fcfcfb',
    'axes.edgecolor': AXIS, 'axes.labelcolor': INK2, 'xtick.color': MUTED, 'ytick.color': MUTED,
    'axes.grid': True, 'grid.color': GRID, 'grid.linewidth': 0.6, 'axes.spines.top': False,
    'axes.spines.right': False, 'lines.linewidth': 1.4, 'font.size': 9, 'axes.titlesize': 10,
    'axes.titleweight': 'bold', 'axes.titlecolor': INK, 'axes.titlelocation': 'left',
    'legend.frameon': False, 'legend.fontsize': 8, 'figure.dpi': 150,
})


def load(name):
    p = os.path.join(RES, name)
    first = open(p).readline().split()
    d = np.loadtxt(p, skiprows=0 if re.match(r'^[-+0-9.]', first[0]) else 1)
    if d.shape[1] > 2 and np.allclose(d[:, 0], d[:, 2]):     # wrdata: (t, y) pairs
        return d[:, 0], d[:, 1::2]
    return d[:, 0], d[:, 1:]


def save(fig, name, note):
    fig.text(0.01, 0.005, note, color=MUTED, fontsize=7, ha='left', va='bottom')
    fig.tight_layout(rect=(0, 0.03, 1, 1))
    fig.savefig(os.path.join(OUT, name))
    plt.close(fig)
    print('wrote', name)


# --- P1 power tree, starve bend ----------------------------------------------------------
fig, ax = plt.subplots(1, 2, figsize=(10, 3.6))
for rs, c in (('0.01', C1), ('120', C2), ('220', C3), ('330', C4)):
    t, y = load(f'c64_psu_rs{rs}.dat')
    m = t > 1.9
    lab = 'stock' if rs == '0.01' else f'starve {rs} Ω'
    ax[0].plot((t[m] - 1.9) * 1e3, y[m, 1], color=c, label=lab)
    ax[1].plot((t[m] - 1.9) * 1e3, y[m, 2], color=c, label=lab)
ax[0].set_title('7812 input (pump output)'); ax[0].set_ylabel('V'); ax[0].set_xlabel('ms (last 100 ms of 2 s)')
ax[1].set_title('+12 V rail (SID VDD, voice follower)'); ax[1].set_xlabel('ms (last 100 ms of 2 s)')
ax[1].axhline(12, color=MUTED, lw=0.8, ls='--'); ax[1].legend(loc='lower right')
save(fig, 'p1_c64_psu.png', 'c64_psu.cir: the 7812 drops out once the starve resistor passes about 200 Ω; at 330 Ω the rail sits at 8.96 V with 100 Hz ripple.')

# --- P2 556 reset -------------------------------------------------------------------------
fig, ax = plt.subplots(figsize=(10, 3.4))
for f, c, lab, lw in (('c64_reset556_r1k.dat', C2, 'bent B-P2: R34 1k, R50 100k', 2.6), ('c64_reset556_r47k.dat', C1, 'stock: R34 47k', 1.2)):
    t, y = load(f)
    ax.plot(t * 1e3, y[:, 2], color=c, lw=lw, label=lab + '  (/RESET)')
ax.set_xscale('log'); ax.set_xlim(0.1, 1000); ax.set_xlabel('ms (log)'); ax.set_ylabel('V')
ax.set_title('/RESET release: 516.9 ms stock, 11.49 ms bent'); ax.legend(loc='upper left')
save(fig, 'p2_c64_reset556.png', 'c64_reset556.cir: 1.1·R34·C24 holds in both cases. The ramp before 0.6 ms is the 1 ms supply rise (the pull-up follows +5 V until the 7406 switches). CHIMERA mutes for 11.49 ms, then fades in over 33 ms.')

# --- P3 SID output stage --------------------------------------------------------------------
fig, ax = plt.subplots(figsize=(10, 3.6))
for r, c in (('10k', C1), ('22k', C2), ('47k', C3), ('100k', C4)):
    f, y = load(f'c64_sid_out_ac_r7_{r}.dat')
    ax.semilogx(f, y[:, 0], color=c, label=f'R7 {r}')
ax.set_xlim(1, 2e5); ax.set_ylim(-30, 2); ax.set_xlabel('Hz'); ax.set_ylabel('dB')
ax.set_title('SID audio-out stage, bend B-P3 (R7 on a pot)'); ax.legend(loc='lower left')
for r, fh, c in ((10, 16661, C1), (22, 8207, C2), (47, 4506, C3), (100, 2866, C4)):
    ax.plot([fh], [np.interp(np.log(fh), np.log(load(f'c64_sid_out_ac_r7_{r}k.dat')[0]), load(f'c64_sid_out_ac_r7_{r}k.dat')[1][:, 0])],
            'o', ms=4, color=c)
save(fig, 'p3_c64_sid_out.png', 'c64_sid_out.cir: −3 dB points 16661 / 8207 / 4506 / 2866 Hz (dots); 1 kHz gain −1.40 / −2.01 / −3.23 / −5.52 dB; low corner 1.3–1.6 Hz.')

# --- P4 IEC line as CV ----------------------------------------------------------------------
t, y = load('c64_iec_cv.dat')
fig, ax = plt.subplots(figsize=(10, 3.2))
ax.plot(t * 1e3, y[:, 0], color=MUTED, lw=1.0, label='DAC step')
ax.plot(t * 1e3, y[:, 1], color=C1, label='listener (bent B-P4: +4.7 µF)')
ax.set_xlabel('ms'); ax.set_ylabel('V'); ax.set_title('IEC line as a parameter de-zipper: τ = 15.0087 ms')
ax.legend(loc='lower right')
save(fig, 'p4_c64_iec_cv.png', 'c64_iec_cv.cir: every continuous CHIMERA parameter is smoothed by this one-pole (RP3 3.3k ∥ 100k listener, 4.7 µF).')

# --- R2 access servo ------------------------------------------------------------------------
fig, ax = plt.subplots(1, 2, figsize=(10, 3.6))
for s, c in (('0.5m', C1), ('2m', C2), ('5m', C3)):
    t, y = load(f'ramac_servo_seek{s}.dat')
    m = (t > 0.5e-3) & (t < 15e-3)
    ax[0].plot(t[m] * 1e3 - 1, y[m, 1], color=c, label=f'SEEK {s[:-1]} ms')
    m = (t > 39.5e-3) & (t < 52e-3)
    ax[1].plot(t[m] * 1e3 - 40, y[m, 1], color=c, label=f'SEEK {s[:-1]} ms')
t, y = load('ramac_servo_seek2m.dat')
m = (t > 0.5e-3) & (t < 15e-3); ax[0].plot(t[m] * 1e3 - 1, y[m, 0], color=MUTED, lw=0.9, ls='--', label='target')
m = (t > 39.5e-3) & (t < 52e-3); ax[1].plot(t[m] * 1e3 - 40, y[m, 0], color=MUTED, lw=0.9, ls='--')
ax[0].set_title('arm position, 0 → 12 dB'); ax[1].set_title('arm position, 3 → 36 dB')
for a in ax: a.set_xlabel('ms after the step'); a.set_ylabel('dB (1 V = 1 dB)')
ax[0].legend(loc='lower right')
save(fig, 'r2_ramac_servo.png', 'ramac_servo.cir: ωn = 8/SEEK, ζ = 1; 99.5 % settling 0.497 / 1.990 / 4.974 ms, no overshoot. This is the limiter\'s attack.')

# --- R3 read amplifier ----------------------------------------------------------------------
t, y = load('ramac_readamp_tran.dat')
fig, ax = plt.subplots(1, 2, figsize=(10, 3.6))
m = (t > 0.25) & (t < 0.27)
ax[0].plot((t[m] - 0.25) * 1e3, y[m, 0], color=C1, label='left after HPF (1 kHz)')
ax[0].plot((t[m] - 0.25) * 1e3, y[m, 1], color=C2, label='right after HPF (60 Hz)')
ax[0].set_title('coupling network, 2nd-order HPF at 120 Hz'); ax[0].set_xlabel('ms'); ax[0].set_ylim(-1.2, 1.7); ax[0].legend(loc='upper center', ncol=2)
ax[1].plot(t, y[:, 2], color=C1, label='left envelope')
ax[1].plot(t, y[:, 3], color=C2, label='right envelope')
ax[1].plot(t, y[:, 4], color=C5, lw=0.8, ls='--', label='OR envelope (= the louder side)')
ax[1].set_title('envelopes and the OR cathode follower'); ax[1].set_xlabel('s'); ax[1].set_ylim(0, 1.45); ax[1].legend(loc='upper center', ncol=3)
save(fig, 'r3_ramac_readamp.png', 'ramac_readamp.cir: −3 dB at 120.05 Hz; 60 Hz is down 8.49 dB, 1 kHz 0.05 dB. The OR envelope is the LINK path.')

# --- R1 spindle motor -----------------------------------------------------------------------
rows = [re.findall(r'(\w+)=([-0-9.eE+]+)', l) for l in open(os.path.join(RES, 'ramac_motor_table.txt'))]
tab = [{k: float(v) for k, v in r} for r in rows if r]
fig, ax = plt.subplots(figsize=(10, 3.6))
for v, c in ((198, C1), (220, C2), (242, C3)):
    s = np.array([r['s'] for r in tab if r['V'] == v]); T = np.array([r['T_Nm'] for r in tab if r['V'] == v])
    ax.plot(s * 100, T, color=c, marker='o', ms=3, label=f'{v} V')
ax.axhline(2.281, color=MUTED, lw=0.9, ls='--')
ax.text(24, 3.0, 'load 2.281 N·m (gives the measured 0.92 % slip at 220 V)', color=INK2, fontsize=8)
ax.set_xlabel('slip %'); ax.set_ylabel('N·m'); ax.set_title('spindle motor torque-slip, ±10 % supply')
ax.legend(loc='upper right')
save(fig, 'r1_ramac_motor.png', 'ramac_motor.cir: 1186.6 / 1189.0 / 1190.7 rpm at 198 / 220 / 242 V: a 0.35 % spread (the 1957 paper: under 1 %).')

# --- R4 twin oscillators --------------------------------------------------------------------
t, y = load('ramac_twinosc.dat')
fig, ax = plt.subplots(3, 1, figsize=(10, 4.8), sharex=True)
ax[0].plot(t * 1e6, y[:, 0], color=MUTED, lw=1.0); ax[0].set_title('read bits (from the SID noise LFSR)')
ax[1].plot(t * 1e6, y[:, 2], color=C1, label='oscillator A'); ax[1].plot(t * 1e6, y[:, 3], color=C2, label='oscillator B')
ax[1].set_title('twin oscillators: the idle one is clamped (held near x = 0)'); ax[1].set_ylim(-1.3, 2.0); ax[1].legend(loc='upper right', ncol=2)
ax[2].plot(t * 1e6, y[:, 4], color=C5); ax[2].set_title('disk clock (active oscillator)'); ax[2].set_xlabel('µs')
save(fig, 'r4_ramac_twinosc.png', 'ramac_twinosc.cir: after a read bit the oscillators swap; B restarts at the mid-point (−0.770, −0.973) heading down.')

# --- T1 inverter + harmonic analysis --------------------------------------------------------
fig, ax = plt.subplots(3, 2, figsize=(10, 6.4), sharex='col')
lines = []
for i, (f, c) in enumerate(((30, C1), (60, C2), (90, C3))):
    t, y = load(f'toshiba_inverter_f{f}.dat')
    T0 = 0.4 - 6.0 / f                                   # last six whole cycles
    tu = np.linspace(T0, 0.4, 2 ** 16, endpoint=False)
    vab = np.interp(tu, t, y[:, 1]); ia = np.interp(tu, t, y[:, 2]); iin = np.interp(tu, t, y[:, 3])
    ph = np.exp(-2j * np.pi * f * tu)
    v1 = abs(2 * np.mean(vab * ph)) / np.sqrt(2); i1 = abs(2 * np.mean(ia * ph)) / np.sqrt(2)
    lines.append(f'RESULT toshiba_inverter_fft f={f} Vab_fund_rms={v1:.1f} V (V/f law target {min(185.0, 90 + (f - 30) * 47.5 / 30):.1f} V) '
                 f'Ia_fund_rms={i1:.2f} A')
    m = t > 0.4 - 2.0 / f
    ax[i, 0].plot((t[m] - t[m][0]) * 1e3, y[m, 1], color=c, lw=0.5)
    ax[i, 0].set_title(f'{f} Hz: line voltage Vab (PWM), fundamental {v1:.1f} V rms')
    ax[i, 1].plot((t[m] - t[m][0]) * 1e3, y[m, 3], color=c, lw=0.8)
    ax[i, 1].set_title(f'{f} Hz: input current from 100 V mains, {np.sqrt(np.mean(iin ** 2)):.2f} A rms')
    ax[i, 0].set_ylabel('V'); ax[i, 1].set_ylabel('A')
ax[2, 0].set_xlabel('ms (last two output cycles)'); ax[2, 1].set_xlabel('ms')
open(os.path.join(RES, 'toshiba_inverter_fft.txt'), 'w').write('\n'.join(lines) + '\n')
print('\n'.join(lines))
save(fig, 't1_toshiba_inverter.png', 'toshiba_inverter.cir (gear integration, snubbers): input current 4.07 / 6.73 / 7.87 A drives the current release and the heat (sheets 10–12).')

# --- T4 heat path ---------------------------------------------------------------------------
t, y = load('toshiba_thermal.dat')
fig, ax = plt.subplots(2, 1, figsize=(10, 5), sharex=True)
ax[0].plot(t, y[:, 0], color=C2, label='Red Mercury slug'); ax[0].plot(t, y[:, 1], color=C1, label='heatsink')
ax[0].axhline(235.65, color=MUTED, lw=0.9, ls='--'); ax[0].text(45, 236.2, 'melting point 235.65 K', color=INK2, fontsize=8)
ax[0].axvspan(1, 21, color=GRID, alpha=0.5, lw=0); ax[0].text(1.5, 244, '60 W heat on (1–21 s)', color=INK2, fontsize=8)
ax[0].set_ylabel('K'); ax[0].set_title('temperatures'); ax[0].legend(loc='center right')
ax[1].plot(t, y[:, 2], color=C3, label='liquid fraction'); ax[1].plot(t, np.clip(y[:, 4], 0, 1), color=C5, label='melt flag (debounced)')
ax[1].set_xlabel('s'); ax[1].set_title('phase state'); ax[1].legend(loc='center right')
save(fig, 't4_toshiba_thermal.png', 'toshiba_thermal.cir (enthalpy form): flag on at 6.77 s, off at 39.3 s; the slug holds at 235.65 K while it melts and freezes.')

# --- NTC --------------------------------------------------------------------------------------
s = open(os.path.join(RES, 'toshiba_ntc_fit.txt')).read()
A, B, Cc = (float(x) for x in re.search(r'A=(\S+) B=(\S+) C=(\S+)', s).groups())
Tt = np.array([0, 10, 20, 25, 30, 40, 50, 60, 70, 80, 90, 100.]) + 273.15
Rt = np.array([33.80, 20.35, 12.59, 10.00, 7.990, 5.192, 3.451, 2.343, 1.623, 1.146, 0.8237, 0.6023]) * 1e3
x = np.linspace(np.log(400), np.log(2e6), 400); T = 1 / (A + B * x + Cc * x ** 3)
fig, ax = plt.subplots(figsize=(10, 3.6))
ax.semilogy(T[T >= 273.15], np.exp(x[T >= 273.15]), color=C1, label='Steinhart-Hart fit (0–100 °C)')
ax.semilogy(T[T < 273.15], np.exp(x[T < 273.15]), color=C1, ls='--', label='extrapolated (no table data)')
ax.semilogy(Tt, Rt, 'o', color=C2, ms=4, label='SVM-13050-6 p. 58, standard column')
ax.axvline(235.65, color=MUTED, lw=0.9, ls=':'); ax.text(236.5, 1.2e6, 'slug melting point', color=INK2, fontsize=8)
ax.set_xlim(215, 375); ax.set_xlabel('K'); ax.set_ylabel('Ω'); ax.set_title('Toshiba 10 kΩ NTC'); ax.legend(loc='upper right')
save(fig, 't4_toshiba_ntc.png', 'analysis/ntc_fit.py: max fit error 86.5 mK over the table; below 0 °C the curve is an extrapolation and is labelled so everywhere.')

# --- fused Tier B board, stand-alone run ------------------------------------------------------
t, y = load('frankenboard_tierB_standalone.dat')
names = ['+12 V rail (V)', 'slug temperature (K)', 'liquid fraction', 'melt flag', 'spindle speed (rad/s)', 'inverter input current (A)']
fig, ax = plt.subplots(3, 2, figsize=(10, 6.2), sharex=True)
for k in range(6):
    a = ax[k // 2, k % 2]; a.plot(t, y[:, k], color=(C1, C2, C3, C5, C4, C1)[k]); a.set_title(names[k])
ax[2, 0].set_xlabel('s'); ax[2, 1].set_xlabel('s')
save(fig, 'tierb_frankenboard.png', 'tests/frankenboard_tierB_standalone.cir: the fused slow board as the plugin runs it, here with a full-load burst from 2 to 12 s, MELT 100 %, inverter at 90 Hz.')
