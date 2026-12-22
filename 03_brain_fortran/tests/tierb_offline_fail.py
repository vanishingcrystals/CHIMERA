"""Stops ngspice in the middle of an offline render. The render must still finish.
usage: tierb_offline_fail.py CHIMERA_dsp.dll libngspice-0.dll [LIMIT=20]"""
import ctypes as C, numpy as np, sys, time, os, threading
lib = C.CDLL(sys.argv[1]); NG = sys.argv[2]; LIMIT = float(sys.argv[3]) if len(sys.argv) > 3 else 20.0
f32p = C.POINTER(C.c_float)
lib.chimera_activate.argtypes = [C.c_int, C.c_double, C.c_int, C.c_int]
lib.chimera_set_param.argtypes = [C.c_int, C.c_int, C.c_double]
lib.chimera_process_f32.argtypes = [C.c_int, f32p, f32p, f32p, f32p, C.c_int]
lib.chimera_get_meters.argtypes = [C.c_int, C.POINTER(C.c_double)]
lib.chimera_tierb_open.argtypes = [C.c_int, C.c_char_p]
lib.chimera_set_offline.argtypes = [C.c_int, C.c_int]
fs = 48000; B = 1024
h = lib.chimera_create(); lib.chimera_set_param(h, 0, 100.0); lib.chimera_set_param(h, 4, 100.0)
lib.chimera_activate(h, float(fs), 2, B)
assert lib.chimera_tierb_open(h, NG.encode()) == 1, 'Tier B did not open'
lib.chimera_set_offline(h, 1)
slot = os.path.join(os.environ['LOCALAPPDATA'], 'Vanishing Crystals', 'CHIMERA', 'slots', 'ngspice_slot00.dll')
ng = C.CDLL(slot)                       # already mapped by the brain: same module, same ngspice
ng.ngSpice_running.restype = C.c_bool
x = (0.5 * np.random.default_rng(1).standard_normal((fs * 30, 2))).astype(np.float32)
xl = np.ascontiguousarray(x[:, 0]); xr = np.ascontiguousarray(x[:, 1])
y = np.zeros(len(x), np.float32); y2 = np.zeros(len(x), np.float32)
halted = {}
def halt():
    t = time.perf_counter(); halted['rc'] = ng.ngSpice_Command(b'bg_halt'); halted['ms'] = (time.perf_counter() - t) * 1e3
t0 = time.time(); th = None; t_halt = None
for i in range(0, len(x), B):
    if th is None and i >= 3 * fs:
        th = threading.Thread(target=halt); th.start(); t_halt = time.time()
    lib.chimera_process_f32(h, xl[i:].ctypes.data_as(f32p), xr[i:].ctypes.data_as(f32p),
                            y[i:].ctypes.data_as(f32p), y2[i:].ctypes.data_as(f32p), min(B, len(x) - i))
    if time.time() - t0 > 3 * LIMIT:
        print(f'FAIL: still rendering after {time.time() - t0:.0f} s (audio position {i / fs:.1f} s)'); sys.exit(1)
wall = time.time() - t0
th.join()
v = (C.c_double * 8)(); lib.chimera_get_meters(h, v)
fin = bool(np.all(np.isfinite(y)) and np.all(np.isfinite(y2)))
print(f'bg_halt rc {halted.get("rc")} after 3.0 s of audio (returned in {halted.get("ms", 0):.0f} ms); '
      f'render of 30 s took {wall:.1f} s wall ({time.time() - t_halt:.1f} s after the halt); '
      f'late exchanges {v[6]:.0f}; output finite {fin}')
lib.chimera_tierb_close(h); lib.chimera_destroy(h)
ok = wall <= LIMIT and v[6] > 0 and fin
print('PASS' if ok else 'FAIL')
sys.exit(0 if ok else 1)
