"""Compares the Tier B engine with a stand-alone ngspice run of the same netlist.
usage: compare_tierb.py [ENGINE_DAT BATCH_DAT OUT_DIR]"""
import numpy as np, os, sys
H = os.path.dirname(os.path.abspath(__file__))
if len(sys.argv) > 3:
    fa, fb, od = sys.argv[1], sys.argv[2], sys.argv[3]
else:
    fa = os.path.join(H, '..', 'results', 'test_tierb.dat')
    fb = os.path.join(H, '..', '..', '02_circuits', 'spice', 'results', 'frankenboard_tierB_standalone.dat')
    od = os.path.join(H, '..', 'results')
a = np.loadtxt(fa)
b = np.loadtxt(fb)
cols = {'p12 (V)': (1, 1), 'slug (K)': (2, 3), 'liquid frac': (3, 5), 'melt flag': (4, 7),
        'spindle (rad/s)': (5, 9), 'inverter (A)': (6, 11)}
out = ['Tier B engine (chunked, lock-step, EXTERNAL inputs) vs stand-alone ngspice batch run',
       'outside the 30 ms around each input step (the engine sees inputs on a 10 ms exchange grid):']
steps = np.array([2.0, 12.0])
m = np.all(np.abs(a[:, 0][:, None] - steps[None, :]) > 0.03, axis=1)
for name, (ia, ib) in cols.items():
    bi = np.interp(a[:, 0], b[:, 0], b[:, ib])
    err = np.abs(a[m, ia] - bi[m])
    rng = np.ptp(b[:, ib]) or 1.0
    out.append(f'  {name:16s} max |diff| {err.max():.4g}  ({100*err.max()/rng:.2f} % of its range)')
for tt in (1, 2.5, 5, 8, 12.5, 15, 20, 29):
    i = np.searchsorted(a[:, 0], tt); j = np.searchsorted(b[:, 0], tt)
    out.append(f'  t={tt:5.1f}s  engine p12 {a[i,1]:6.3f} slug {a[i,2]:7.3f} frac {a[i,3]:5.3f} rpm {a[i,5]*30/np.pi:8.2f} I {a[i,6]:5.2f}'
               f' | batch p12 {b[j,1]:6.3f} slug {b[j,3]:7.3f} frac {b[j,5]:5.3f} rpm {b[j,9]*30/np.pi:8.2f} I {b[j,11]:5.2f}')
open(os.path.join(od, 'test_tierb_report.txt'), 'w').write('\n'.join(out) + '\n')
print('\n'.join(out))
