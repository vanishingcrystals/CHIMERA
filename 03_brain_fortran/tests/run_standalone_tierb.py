"""Runs the stand-alone Tier B netlist through the ngspice DLL, for compare_tierb.py.
usage: run_standalone_tierb.py libngspice-0.dll WORKDIR"""
import ctypes as C, sys, os, shutil, re
dll, work = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
H = os.path.dirname(os.path.abspath(__file__))
spice = os.path.join(H, '..', '..', '02_circuits', 'spice')
os.makedirs(os.path.join(work, 'lib'), exist_ok=True); os.makedirs(os.path.join(work, 'results'), exist_ok=True)
shutil.copy(os.path.join(spice, 'lib', 'parts.lib'), os.path.join(work, 'lib', 'parts.lib'))
cir = open(os.path.join(spice, 'tests', 'frankenboard_tierB_standalone.cir')).read()
cir = re.sub(r'(?im)^\.include .*parts\.lib\s*$', '.include lib/parts.lib', cir)
open(os.path.join(work, 'standalone.cir'), 'w').write(cir)
os.chdir(work)
os.add_dll_directory(os.path.dirname(dll))
ng = C.CDLL(dll)
P = C.CFUNCTYPE(C.c_int, C.c_char_p, C.c_int, C.c_void_p)
E = C.CFUNCTYPE(C.c_int, C.c_int, C.c_bool, C.c_bool, C.c_int, C.c_void_p)
B = C.CFUNCTYPE(C.c_int, C.c_bool, C.c_int, C.c_void_p)
lines = []
def pr(s, i, u):
    lines.append(s.decode(errors='replace')); return 0
def ex(*a):
    return 0
def bg(*a):
    return 0
pc = P(pr); sc = P(pr); ec = E(ex); bc = B(bg)
ng.ngSpice_Init.argtypes = [C.c_void_p] * 7
ng.ngSpice_Init(C.cast(pc, C.c_void_p), C.cast(sc, C.c_void_p), C.cast(ec, C.c_void_p), None, None,
                C.cast(bc, C.c_void_p), None)
ng.ngSpice_Command.argtypes = [C.c_char_p]
rc = ng.ngSpice_Command(b'source standalone.cir')
errs = [l for l in lines if 'rror' in l]
out = os.path.join(work, 'results', 'frankenboard_tierB_standalone.dat')
ok = os.path.exists(out) and os.path.getsize(out) > 0
print(f'source rc {rc}, {len(lines)} output lines, {len(errs)} error lines, dat written: {ok}')
for l in errs[:10]: print('  ' + l)
sys.exit(0 if ok else 1)
