"""IBM 350 spindle motor: post-processing of the torque-slip table ramac_motor.cir writes.

Reads ../spice/results/ramac_motor_table.txt and writes ../spice/results/ramac_motor.txt:
  - the load torque that gives the measured 0.92 % slip at 220 V (1189 rpm),
  - running speed at 198 / 220 / 242 V with that load (the paper: under 1 % change for +-10 %),
  - a linear torque-slip fit near synchronism (used by Tier A and Tier B),
  - the disk-array inertia and the spin-up time (the paper: under a minute).
"""
import os, re, numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))
RES = os.path.join(HERE, '..', 'spice', 'results')
rows = [dict((k, float(v)) for k, v in re.findall(r'(\w+)=([-0-9.eE+]+)', l))
        for l in open(os.path.join(RES, 'ramac_motor_table.txt'))]
def curve(v):
    r = [x for x in rows if x['V'] == v]
    return np.array([x['s'] for x in r]), np.array([x['T_Nm'] for x in r])

WS = 2 * np.pi * 1200 / 60                     # synchronous speed, 6-pole at 60 Hz, rad/s
S_MEAS = 0.0092                                # 1189 rpm
s220, t220 = curve(220)
TL = np.interp(S_MEAS, s220, t220)
out = [f'RESULT ramac_motor load torque giving the measured slip {S_MEAS * 100:.2f} % at 220 V: {TL:.3f} N*m, '
       f'shaft power {TL * WS * (1 - S_MEAS):.0f} W ({TL * WS * (1 - S_MEAS) / 745.7:.2f} hp)']
speeds = {}
for v in (198, 220, 242):
    s, t = curve(v)
    k = np.argmax(t >= TL)                     # first table point above the load
    sl = s[k - 1] + (TL - t[k - 1]) / (t[k] - t[k - 1]) * (s[k] - s[k - 1])
    speeds[v] = 1200 * (1 - sl)
    out.append(f'RESULT ramac_motor V={v} V: slip {sl * 100:.3f} %  speed {speeds[v]:.2f} rpm  rev period {60e3 / speeds[v]:.3f} ms')
out.append(f'RESULT ramac_motor speed change over 198..242 V (+-10 %): {(speeds[242] - speeds[198]) / speeds[220] * 100:.3f} %  (paper: under 1 %)')
m = s220 <= 0.02
k1, k0 = np.polyfit(s220[m], t220[m], 1)
out.append(f'RESULT ramac_motor linear torque-slip near sync at 220 V: T = {k1:.1f}*s + ({k0:.3f}) N*m')
rho, r, th = 2700.0, 12 * 0.0254, 0.1 * 0.0254          # aluminium, 24 in diameter, 0.1 in thick
J = 52 * 0.5 * rho * np.pi * r ** 2 * th * r ** 2
out.append(f'RESULT ramac_motor disk-array inertia (52 Al disks, 24 in, 0.1 in, solid): J = {J:.2f} kg*m^2')
w, t, dt, wf = 0.0, 0.0, 1e-3, WS * (1 - S_MEAS)
while w < 0.99 * wf:
    sl = 1 - w / WS
    te = 8.9 if sl > 0.7 else np.interp(sl, s220, t220)   # start winding: rated start torque
    w += dt * (te - TL) / J; t += dt
out.append(f'RESULT ramac_motor spin-up to 99 % speed (start torque taken as rated 8.9 N*m above 70 % slip): {t:.1f} s  (paper: under a minute)')
txt = '\n'.join(out) + '\n'
print(txt, end='')
open(os.path.join(RES, 'ramac_motor.txt'), 'w').write(txt)
