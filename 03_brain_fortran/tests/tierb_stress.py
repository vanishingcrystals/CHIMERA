"""Opens and closes Tier B as fast as possible.
usage: tierb_stress.py CHIMERA_dsp.dll libngspice-0.dll [CYCLES=500]"""
import ctypes as C, numpy as np, sys, time, random
lib = C.CDLL(sys.argv[1]); NG = sys.argv[2].encode(); N = int(sys.argv[3]) if len(sys.argv) > 3 else 500
f32p = C.POINTER(C.c_float)
lib.chimera_activate.argtypes = [C.c_int, C.c_double, C.c_int, C.c_int]
lib.chimera_tierb_open.argtypes = [C.c_int, C.c_char_p]
lib.chimera_process_f32.argtypes = [C.c_int, f32p, f32p, f32p, f32p, C.c_int]
lib.chimera_get_meters.argtypes = [C.c_int, C.POINTER(C.c_double)]
lib.chimera_set_offline.argtypes = [C.c_int, C.c_int]
for f in ('chimera_destroy', 'chimera_idle', 'chimera_tierb_close'):
    getattr(lib, f).argtypes = [C.c_int]
rnd = random.Random(1)
x = (0.3 * np.random.default_rng(1).standard_normal(1024)).astype(np.float32)
y = np.zeros(1024, np.float32)
alive = []
opened = 0; t0 = time.time(); closes = []
for c in range(N):
    h = lib.chimera_create()
    assert h >= 0
    lib.chimera_activate(h, 48000.0, 2, 1024)
    r = lib.chimera_tierb_open(h, NG)
    opened += r
    lib.chimera_set_offline(h, rnd.random() < 0.3)
    for b in range(rnd.choice((0, 0, 1, 3))):
        lib.chimera_process_f32(h, x.ctypes.data_as(f32p), x.ctypes.data_as(f32p),
                                y.ctypes.data_as(f32p), y.ctypes.data_as(f32p), 1024)
        lib.chimera_idle(h)
    alive.append(h)
    if len(alive) > rnd.choice((0, 1, 2)):
        k = alive.pop(rnd.randrange(len(alive)))
        a = time.perf_counter(); lib.chimera_tierb_close(k); closes.append(time.perf_counter() - a)
        lib.chimera_destroy(k)
    if c % 100 == 99:
        print(f'  {c + 1} cycles, Tier B opened {opened}, {time.time() - t0:.1f} s', flush=True)
for k in alive:
    lib.chimera_tierb_close(k); lib.chimera_destroy(k)
print(f'OK {N} cycles: Tier B opened {opened}/{N}, close max {max(closes)*1e3:.0f} ms, '
      f'mean {np.mean(closes)*1e3:.0f} ms, {time.time() - t0:.1f} s')
# the brain must have pinned itself (ngspice holds callback pointers into it): a host's
# FreeLibrary must leave it mapped
k32 = C.WinDLL('kernel32')
k32.FreeLibrary.argtypes = [C.c_void_p]; k32.GetModuleHandleW.argtypes = [C.c_wchar_p]
k32.GetModuleHandleW.restype = C.c_void_p
for i in range(4):
    k32.FreeLibrary(C.c_void_p(lib._handle))
still = k32.GetModuleHandleW(sys.argv[1]) is not None
print(f'after 4 x FreeLibrary the brain is still mapped (pinned): {still}')
if opened and not still:
    print('FAIL'); sys.exit(1)
print('PASS')
