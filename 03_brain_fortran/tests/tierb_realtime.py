"""Runs Tier B at real speed. At most 0.5 % of the exchanges may be late.
usage: tierb_realtime.py CHIMERA_dsp.dll libngspice-0.dll [NINST=1] [SECS=20] [HIRES=0]"""
import ctypes as C, numpy as np, sys, time, threading
lib = C.CDLL(sys.argv[1]); NG = sys.argv[2]
ninst = int(sys.argv[3]) if len(sys.argv) > 3 else 1
secs = float(sys.argv[4]) if len(sys.argv) > 4 else 20.0
hires = len(sys.argv) > 5 and sys.argv[5] == '1'
if hires: C.windll.winmm.timeBeginPeriod(1)
f32p = C.POINTER(C.c_float)
lib.chimera_activate.argtypes = [C.c_int, C.c_double, C.c_int, C.c_int]
lib.chimera_set_param.argtypes = [C.c_int, C.c_int, C.c_double]
lib.chimera_process_f32.argtypes = [C.c_int, f32p, f32p, f32p, f32p, C.c_int]
lib.chimera_get_meters.argtypes = [C.c_int, C.POINTER(C.c_double)]
lib.chimera_tierb_open.argtypes = [C.c_int, C.c_char_p]
fs = 48000; B = 512
hs = []
for i in range(ninst):
    h = lib.chimera_create(); lib.chimera_set_param(h, 0, 100.0); lib.chimera_set_param(h, 4, 100.0)
    lib.chimera_activate(h, float(fs), 2, B)
    t0 = time.perf_counter(); ok = lib.chimera_tierb_open(h, NG.encode())
    print('inst', h, 'tierb_open', ok, 'took %.0f ms' % ((time.perf_counter() - t0) * 1e3))
    assert ok == 1
    hs.append(h)
rng = np.random.default_rng(1); n = int(fs * secs)
x = (0.5 * rng.standard_normal((n, 2))).astype(np.float32)
xl = np.ascontiguousarray(x[:, 0]); xr = np.ascontiguousarray(x[:, 1]); yl = np.zeros(n, np.float32); yr = np.zeros(n, np.float32)
stop = False
def idle():
    while not stop:
        for h in hs: lib.chimera_idle(h)
        time.sleep(0.03)
th = threading.Thread(target=idle); th.start()
t0 = time.perf_counter(); worst = 0
for i in range(0, n, B):
    target = t0 + i / fs
    while time.perf_counter() < target: pass
    a = time.perf_counter()
    for h in hs:
        lib.chimera_process_f32(h, xl[i:].ctypes.data_as(f32p), xr[i:].ctypes.data_as(f32p),
                                yl[i:].ctypes.data_as(f32p), yr[i:].ctypes.data_as(f32p), min(B, n - i))
    worst = max(worst, time.perf_counter() - a)
stop = True; th.join()
ok = True
for h in hs:
    v = (C.c_double * 8)(); lib.chimera_get_meters(h, v)
    pct = 100.0 * v[6] / (secs * 100)
    ok = ok and v[5] == 1 and pct <= 0.5
    print(f'inst {h}: test raised timer={hires} attached={v[5]:.0f} late exchanges={v[6]:.0f} of {int(secs*100)} '
          f'({pct:.2f} %); worst block {worst*1e3:.2f} ms')
for h in hs: lib.chimera_tierb_close(h); lib.chimera_destroy(h)
print('PASS' if ok else 'FAIL')
sys.exit(0 if ok else 1)
