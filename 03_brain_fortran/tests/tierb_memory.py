"""Memory use over a long render. At most 2 MB growth after the first 80 s.
usage: tierb_memory.py CHIMERA_dsp.dll libngspice-0.dll [SECS=480]"""
import ctypes as C, numpy as np, sys, time
from ctypes import wintypes as W
class PMC(C.Structure):
    _fields_ = [('cb', W.DWORD), ('PageFaultCount', W.DWORD), ('PeakWorkingSetSize', C.c_size_t),
                ('WorkingSetSize', C.c_size_t), ('QuotaPeakPagedPoolUsage', C.c_size_t),
                ('QuotaPagedPoolUsage', C.c_size_t), ('QuotaPeakNonPagedPoolUsage', C.c_size_t),
                ('QuotaNonPagedPoolUsage', C.c_size_t), ('PagefileUsage', C.c_size_t),
                ('PeakPagefileUsage', C.c_size_t), ('PrivateUsage', C.c_size_t)]
def priv():
    p = PMC(); p.cb = C.sizeof(p); k = C.windll.kernel32
    k.GetCurrentProcess.restype = C.c_void_p
    k.K32GetProcessMemoryInfo.argtypes = [C.c_void_p, C.c_void_p, W.DWORD]
    assert k.K32GetProcessMemoryInfo(k.GetCurrentProcess(), C.byref(p), p.cb)
    return p.PrivateUsage / 2 ** 20
lib = C.CDLL(sys.argv[1]); NG = sys.argv[2]; secs = int(sys.argv[3]) if len(sys.argv) > 3 else 480
f32p = C.POINTER(C.c_float)
lib.chimera_activate.argtypes = [C.c_int, C.c_double, C.c_int, C.c_int]
lib.chimera_set_param.argtypes = [C.c_int, C.c_int, C.c_double]
lib.chimera_process_f32.argtypes = [C.c_int, f32p, f32p, f32p, f32p, C.c_int]
lib.chimera_get_meters.argtypes = [C.c_int, C.POINTER(C.c_double)]
lib.chimera_tierb_open.argtypes = [C.c_int, C.c_char_p]
lib.chimera_set_offline.argtypes = [C.c_int, C.c_int]
fs = 48000; B = 4096
h = lib.chimera_create(); lib.chimera_set_param(h, 0, 100.0); lib.chimera_set_param(h, 4, 100.0)
lib.chimera_activate(h, float(fs), 2, B)
assert lib.chimera_tierb_open(h, NG.encode()) == 1, 'Tier B did not open'
lib.chimera_set_offline(h, 1)
x = (0.5 * np.random.default_rng(1).standard_normal((fs * 8, 2))).astype(np.float32)
xl = np.ascontiguousarray(x[:, 0]); xr = np.ascontiguousarray(x[:, 1])
y = np.zeros(len(x), np.float32); y2 = np.zeros(len(x), np.float32)
print('start private MB %.1f' % priv()); t0 = time.time(); at80 = None
for sec in range(0, secs, 8):
    for i in range(0, len(x), B):
        lib.chimera_process_f32(h, xl[i:].ctypes.data_as(f32p), xr[i:].ctypes.data_as(f32p),
                                y[i:].ctypes.data_as(f32p), y2[i:].ctypes.data_as(f32p), min(B, len(x) - i))
    mb = priv()
    if sec + 8 == 80: at80 = mb
    if sec % 40 == 0 or sec + 8 >= secs:
        v = (C.c_double * 8)(); lib.chimera_get_meters(h, v)
        print(f'audio {sec+8:4d} s  private {mb:7.1f} MB  attached {v[5]:.0f}  late {v[6]:.0f}  wall {time.time()-t0:.1f} s', flush=True)
end = priv()
v = (C.c_double * 8)(); lib.chimera_get_meters(h, v)
lib.chimera_tierb_close(h); lib.chimera_destroy(h)
growth = end - (at80 if at80 is not None else end)
print(f'growth after 80 s: {growth:+.2f} MB over {secs - 80} s of audio ({growth / max(secs - 80, 1) * 3600:+.1f} MB per hour)')
ok = growth < 2.0 and v[5] == 1 and v[6] == 0
print('PASS' if ok else 'FAIL')
sys.exit(0 if ok else 1)
