"""Tier C table for the C64 +12 V rail under the starve bend (B-P1), measured in ngspice.

Runs the power-tree section of spice/tests/frankenboard_tierB_standalone.cir with constant MELT
and limiter load, 3 s each, and averages v(p12) over the last second. The Tier A brain
interpolates this table (cx_circuits.F90, rail_p12).  usage: python3 -I rail_table.py
"""
import os, subprocess, tempfile, numpy as np
HERE = os.path.dirname(os.path.abspath(__file__))
SP = os.path.join(HERE, '..', 'spice')
src = open(os.path.join(SP, 'tests', 'frankenboard_tierB_standalone.cir')).read()
head = src.split('* ---------------- Toshiba inverter current')[0]
head = head.replace('.include', '.include')            # no includes in the section; kept verbatim
MELT = [0.0, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0]
LOAD = [0.0, 0.25, 0.5, 0.75, 1.0]
tab = np.zeros((len(MELT), len(LOAD)))
with tempfile.TemporaryDirectory() as td:
    for i, m in enumerate(MELT):
        for j, l in enumerate(LOAD):
            net = head.replace('Vload ext_load 0 PWL(0 0 2 0 2.01 1 12 1 12.01 0 30 0)', f'Vload ext_load 0 {l}')
            net = net.replace('Vmelt ext_melt 0 1', f'Vmelt ext_melt 0 {m}')
            net += ('.ic v(c88)=20.8 v(unreg)=10.3 v(p12)=12 v(in12)=20.8 v(can5)=5\n'
                    '.options method=gear reltol=1e-3\n.tran 0.2m 3 0 0.2m\n.control\nrun\n'
                    f'wrdata {td}/r.dat v(p12)\nquit\n.endc\n.end\n')
            open(f'{td}/r.cir', 'w').write(net)
            subprocess.run(['ngspice', '-b', f'{td}/r.cir'], cwd=SP, capture_output=True, check=True)
            d = np.loadtxt(f'{td}/r.dat')
            tab[i, j] = d[d[:, 0] > 2.0, 1].mean()
lines = ['# C64 +12 V rail, mean over 2..3 s, ngspice (rows MELT, columns limiter load)',
         '# MELT   ' + '  '.join(f'load={l:.2f}' for l in LOAD)]
for i, m in enumerate(MELT):
    lines.append(f'{m:5.2f}   ' + '  '.join(f'{v:8.4f}' for v in tab[i]))
txt = '\n'.join(lines) + '\n'
print(txt, end='')
open(os.path.join(SP, 'results', 'c64_rail_table.txt'), 'w').write(txt)
print('Fortran: RAIL_TAB = reshape([' + ', '.join(f'{v:.4f}_dp' for v in tab.T.ravel()) + f'], [{len(MELT)}, {len(LOAD)}])')
