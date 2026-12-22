"""Tier A circuit models (Fortran) against the ngspice netlists they were taken from.

Builds tests/test_circuits.f90 with cx_kinds + cx_circuits, runs it, and compares its output with
02_circuits/spice/results (run 02_circuits/spice/run_all.sh first). Writes
results/circuits_vs_ngspice.txt.  usage: python3 -I compare_circuits.py
"""
import os, re, subprocess, numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, '..', 'src')
NG = os.path.join(HERE, '..', '..', '02_circuits', 'spice', 'results')
OUT = os.path.join(HERE, 'out')
os.makedirs(OUT, exist_ok=True)
exe = os.path.join(OUT, 'test_circuits')
subprocess.run(['gfortran', '-O2', '-cpp', '-ffree-line-length-none', '-J', OUT, '-o', exe,
                os.path.join(SRC, 'cx_kinds.F90'), os.path.join(SRC, 'cx_circuits.F90'),
                os.path.join(HERE, 'test_circuits.f90')], check=True)
subprocess.run([exe], cwd=HERE, check=True)

rep, fails = [], 0
def check(name, value, limit, unit, what):
    global fails
    ok = abs(value) <= limit
    fails += (not ok)
    rep.append(f'{"PASS" if ok else "FAIL"}  {name:<34} {what}: {value:+.4g} {unit} (limit {limit:g})')

def ngload(name):
    p = os.path.join(NG, name)
    first = open(p).readline().split()[0]
    d = np.loadtxt(p, skiprows=0 if re.match(r'^[-+0-9.]', first) else 1)
    return d[:, 0], d[:, 1::2] if d.shape[1] > 2 and np.allclose(d[:, 0], d[:, 2]) else d[:, 1:]

def ngval(fname, pattern):
    return float(re.search(pattern, open(os.path.join(NG, fname)).read(), re.M).group(1))

# IEC line -----------------------------------------------------------------------------------
t, y = ngload('c64_iec_cv.dat')
ref = y[:, 1] / (100.0 / 103.3)                      # take out the listener's divider loss
m = np.loadtxt(os.path.join(OUT, 'iec.txt'))
mod = np.interp(t, m[:, 0], m[:, 1])
sel = (np.abs(t - 0.010) > 2.5e-5) & (np.abs(t - 0.100) > 2.5e-5)   # skip the step instants (one sample)
check('IEC CV line (P4)', 100 * np.max(np.abs(mod - ref)[sel]) / 5.0, 0.5, '% of 5 V', 'max waveform error')

# reset ------------------------------------------------------------------------------------
s = open(os.path.join(OUT, 'reset.txt')).read()
first = float(re.search(r'first_nonzero_ms\s+(\S+)', s).group(1))
check('556 soft start (P2)', first - 1e3 * ngval('c64_reset556.txt', r'^RESULT c64_reset556 R34=1k .*?t_release=(\S+)'), 0.05, 'ms', 'mute end vs /RESET release')

# SID output stage -------------------------------------------------------------------------
for r7 in ('10k', '22k', '47k', '100k'):
    f, y = ngload(f'c64_sid_out_ac_r7_{r7}.dat')
    ir = np.loadtxt(os.path.join(OUT, f'voice_ir_{r7}.txt'))
    H = np.fft.rfft(ir); fr = np.fft.rfftfreq(len(ir), 1 / 192000.0)
    mag = 20 * np.log10(np.abs(np.interp(f, fr, np.abs(H))) + 1e-30)
    band = (f >= 20) & (f <= 20000)
    check(f'SID output stage R7 {r7} (P3)', np.max(np.abs(mag[band] - y[band, 0])), 0.5, 'dB', 'max |H| error 20 Hz-20 kHz')

# read amplifier coupling -------------------------------------------------------------------
ir = np.loadtxt(os.path.join(OUT, 'readamp_ir.txt'))
H = np.abs(np.fft.rfft(ir)); fr = np.fft.rfftfreq(len(ir), 1 / 48000.0)
db = lambda fx: 20 * np.log10(np.interp(fx, fr, H))
f3 = fr[np.argmax(H >= 10 ** (-3.0103 / 20))]
fine = np.linspace(f3 - 1, f3 + 1, 2001); f3 = fine[np.argmax(np.interp(fine, fr, H) >= 10 ** (-3.0103 / 20))]
check('read amp HPF (R3)', f3 - ngval('ramac_readamp.txt', r'f_-3dB=(\S+)'), 0.5, 'Hz', '-3 dB point')
check('read amp HPF (R3)', db(60) - ngval('ramac_readamp.txt', r'gain_60Hz_dB=(\S+)'), 0.1, 'dB', 'gain at 60 Hz')

# servo --------------------------------------------------------------------------------------
for sk in ('0.5m', '2m', '5m'):
    t, y = ngload(f'ramac_servo_seek{sk}.dat')
    x_ng = y[:, 1]
    for rate in ('1M', '176k'):
        m = np.loadtxt(os.path.join(OUT, f'servo_{sk}_{rate}.txt'))
        xm = np.interp(t, m[:, 0], m[:, 1])
        sel = t > 0.5e-3
        check(f'access servo SEEK {sk[:-1]} ms @{rate} (R2)', np.max(np.abs(xm - x_ng)[sel]), 0.6 if rate == '1M' else 1.2,
              'dB', 'max arm error (36 dB swing)')
        ts_m = m[np.argmax((m[:, 0] > 1e-3) & (m[:, 1] >= 11.94)), 0] - 1e-3
        ts_n = ngval('ramac_servo.txt', rf'SEEK={re.escape(sk)} settle99.5_12dB=(\S+)')     # already measured from the step
        check(f'access servo SEEK {sk[:-1]} ms @{rate} (R2)', 100 * (ts_m - ts_n) / ts_n, 3.0, '%', '99.5 % settling time')

# spindle ------------------------------------------------------------------------------------
s = open(os.path.join(OUT, 'spindle.txt')).read()
rpm = float(re.search(r'rpm\s+(\S+)', s).group(1))
check('spindle (R1)', rpm - ngval('ramac_motor.txt', r'V=220 V: slip \S+ %\s+speed (\S+) rpm'), 0.5, 'rpm', 'running speed, no load')

# thermal ------------------------------------------------------------------------------------
t, y = ngload('toshiba_thermal.dat')
m = np.loadtxt(os.path.join(OUT, 'thermal.txt'))
check('heat path + slug (T4)', np.max(np.abs(np.interp(t, m[:, 0], m[:, 1]) - y[:, 0])), 0.25, 'K', 'max slug temperature error')
check('heat path + slug (T4)', np.max(np.abs(np.interp(t, m[:, 0], m[:, 2]) - y[:, 2])), 0.03, '', 'max liquid-fraction error')
on_m = m[np.argmax(m[:, 3] > 0.5), 0]; off_m = m[len(m) - np.argmax(m[::-1, 3] > 0.5), 0]
check('NTC comparator (T4)', on_m - ngval('toshiba_thermal.txt', r'on at (\S+) s'), 0.15, 's', 'melt flag on time')
check('NTC comparator (T4)', off_m - ngval('toshiba_thermal.txt', r'off at (\S+) s'), 0.15, 's', 'melt flag off time')

# rail table ---------------------------------------------------------------------------------
tab = [l.split() for l in open(os.path.join(NG, 'c64_rail_table.txt')) if not l.startswith('#')]
r = np.loadtxt(os.path.join(OUT, 'rail.txt'))
err = 0.0
for row in tab:
    mm = float(row[0])
    for j, ll in enumerate((0.0, 0.25, 0.5, 0.75, 1.0)):
        k = np.where((np.abs(r[:, 0] - mm) < 1e-6) & (np.abs(r[:, 1] - ll) < 1e-6))[0]
        if len(k): err = max(err, abs(r[k[0], 2] - float(row[1 + j])))
check('+12 V rail table (P1)', err, 1e-3, 'V', 'table points reproduced')

rep.insert(0, 'CHIMERA Tier A circuit models vs ngspice  (' + ('all pass' if fails == 0 else f'{fails} FAIL') + ')')
rep.insert(1, '=' * 96)
txt = '\n'.join(rep) + '\n'
print(txt, end='')
os.makedirs(os.path.join(HERE, '..', 'results'), exist_ok=True)
open(os.path.join(HERE, '..', 'results', 'circuits_vs_ngspice.txt'), 'w').write(txt)
