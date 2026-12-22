"""Steinhart-Hart fit of the Toshiba 10 kOhm NTC (TA/TC/TCJ/TE/TS/TO sensors).

Data: Toshiba service manual SVM-13050-6, p. 58, thermistor table, "standard" column (kOhm).
Writes ../spice/results/toshiba_ntc_fit.txt. Values below 0 C are extrapolations: the table
stops at 0 C and CHIMERA's Red Mercury slug lives at about -40 C.
"""
import numpy as np, os
HERE = os.path.dirname(os.path.abspath(__file__))
T_C = np.array([0, 10, 20, 25, 30, 40, 50, 60, 70, 80, 90, 100], float)
R_k = np.array([33.80, 20.35, 12.59, 10.00, 7.990, 5.192, 3.451, 2.343, 1.623, 1.146, 0.8237, 0.6023])
T = T_C + 273.15
L = np.log(R_k * 1e3)
A = np.stack([np.ones_like(L), L, L ** 3], 1)
coef, *_ = np.linalg.lstsq(A, 1 / T, rcond=None)
a, b, c = coef
res = 1 / (A @ coef) - T
beta = np.log(33.80 / 10.00) / (1 / 273.15 - 1 / 298.15)

def r_of_t(tk):
    # invert 1/T = a + b x + c x^3 for x = ln R (Cardano, one real root)
    y = (a - 1 / tk) / c
    xq = np.sqrt((b / (3 * c)) ** 3 + (y / 2) ** 2)
    x = np.cbrt(xq - y / 2) - np.cbrt(xq + y / 2)
    return np.exp(x)

out = ['# Toshiba 10 kOhm NTC (SVM-13050-6 p.58, TA/TC/TCJ/TE/TS/TO, standard column)',
       f'Steinhart-Hart 1/T = A + B ln R + C (ln R)^3: A={a:.6e} B={b:.6e} C={c:.6e}',
       f'fit residual over 0..100 C: max |dT| = {np.max(np.abs(res)) * 1e3:.1f} mK',
       f'beta(0/25 C) = {beta:.0f} K']
for tk in (213.15, 225.65, 230.65, 235.65, 240.65, 245.65):
    out.append(f'R({tk:.2f} K = {tk - 273.15:.1f} C) = {r_of_t(tk) / 1e3:.1f} kOhm  [EXTRAPOLATED below 0 C]')
# comparator thresholds used on sheet 12: 300k from 5 V, the NTC to ground
r = r_of_t(235.65); out.append(f'divider at the melting point 235.65 K: {5 * r / (r + 300e3):.3f} V')
for v, what in ((2.545, 'melt flag sets when the sensor warms past'), (2.616, 'melt flag clears when it cools below')):
    r = 300e3 * v / (5 - v); x = np.log(r)
    out.append(f'comparator: {what} {1 / (a + b * x + c * x ** 3):.2f} K ({v:.3f} V at the divider)')
txt = '\n'.join(out) + '\n'
print(txt, end='')
open(os.path.join(HERE, '..', 'spice', 'results', 'toshiba_ntc_fit.txt'), 'w').write(txt)
