"""Offline render with the host timer running at the same time. The output must not change.
usage: tierb_race.py CHIMERA_dsp.dll libngspice-0.dll [TRIALS=4]"""
import ctypes as C, numpy as np, sys, threading, time
lib = C.CDLL(sys.argv[1]); NG = sys.argv[2]; trials = int(sys.argv[3]) if len(sys.argv) > 3 else 4
f32p = C.POINTER(C.c_float)
lib.chimera_activate.argtypes = [C.c_int, C.c_double, C.c_int, C.c_int]
lib.chimera_set_param.argtypes = [C.c_int, C.c_int, C.c_double]
lib.chimera_process_f32.argtypes = [C.c_int, f32p, f32p, f32p, f32p, C.c_int]
lib.chimera_tierb_open.argtypes = [C.c_int, C.c_char_p]
lib.chimera_get_meters.argtypes = [C.c_int, C.POINTER(C.c_double)]
lib.chimera_set_offline.argtypes = [C.c_int, C.c_int]
for f in ('chimera_destroy', 'chimera_idle', 'chimera_tierb_close'):
    getattr(lib, f).argtypes = [C.c_int]
fs = 48000; B = 1000
x = (0.5 * np.random.default_rng(1).standard_normal((fs * 40, 2))).astype(np.float32)
xl = np.ascontiguousarray(x[:, 0]); xr = np.ascontiguousarray(x[:, 1])
def render(with_idle):
    h = lib.chimera_create(); lib.chimera_set_param(h, 0, 100.0); lib.chimera_set_param(h, 4, 100.0); lib.chimera_set_param(h, 2, 60.0)
    lib.chimera_activate(h, float(fs), 2, B); assert lib.chimera_tierb_open(h, NG.encode()) == 1; lib.chimera_set_offline(h, 1)
    y = np.zeros(len(x), np.float32); y2 = np.zeros(len(x), np.float32)
    stop = [False]
    def idle():
        while not stop[0]:
            lib.chimera_idle(h); time.sleep(0.0005)
    th = threading.Thread(target=idle) if with_idle else None
    if th: th.start()
    t0 = time.time()
    for i in range(0, len(x), B):
        lib.chimera_process_f32(h, xl[i:].ctypes.data_as(f32p), xr[i:].ctypes.data_as(f32p),
                                y[i:].ctypes.data_as(f32p), y2[i:].ctypes.data_as(f32p), min(B, len(x) - i))
    stop[0] = True
    if th: th.join()
    v = (C.c_double * 8)(); lib.chimera_get_meters(h, v)
    lib.chimera_tierb_close(h); lib.chimera_destroy(h)
    return np.stack([y, y2], 1), v[6], time.time() - t0
ref, late, wall = render(False)
print(f'reference (no idle thread): late {late:.0f}, wall {wall:.1f} s')
ok = late == 0
for t in range(trials):
    out, late, wall = render(True)
    same = np.array_equal(out, ref)
    print(f'trial {t}: idle thread every 0.5 ms -> identical to reference = {same}, late {late:.0f}, wall {wall:.1f} s', flush=True)
    ok = ok and same and late == 0
print('PASS' if ok else 'FAIL')
sys.exit(0 if ok else 1)
