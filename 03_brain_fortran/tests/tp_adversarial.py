"""True peak on difficult signals: noise, square waves, clipped drums, tones between samples.
usage: tp_adversarial.py CHIMERA_dsp.dll [--out DIR]"""
import ctypes as C, numpy as np, sys, os, time, platform
from scipy.signal import resample_poly, resample

HERE = os.path.dirname(os.path.abspath(__file__))
argv = list(sys.argv[1:])
OUT = os.path.join(HERE, '..', 'results')
if '--out' in argv:
    i = argv.index('--out'); OUT = argv[i + 1]; del argv[i:i + 2]
lib = C.CDLL(argv[0]); f32p = C.POINTER(C.c_float)
lib.chimera_activate.argtypes = [C.c_int, C.c_double, C.c_int, C.c_int]
lib.chimera_set_param.argtypes = [C.c_int, C.c_int, C.c_double]
lib.chimera_process_f32.argtypes = [C.c_int, f32p, f32p, f32p, f32p, C.c_int]
lib.chimera_get_meters.argtypes = [C.c_int, C.POINTER(C.c_double)]
lib.chimera_destroy.argtypes = [C.c_int]
P = dict(INPUT=0, CEILING=1, TWIN=2, INERTIA=3, MELT=4, SEEK=5, LINK=6, RPM=7, BYPASS=8, DELTA=9)
report = []; fails = []
def log(s=''):
    print(s, flush=True); report.append(s)

def render(fs, x, params, block=512):
    h = lib.chimera_create(); assert h >= 0
    for k, v in params.items(): lib.chimera_set_param(h, P[k], float(v))
    assert lib.chimera_activate(h, float(fs), 2, block) >= 0
    n = len(x); xl = np.ascontiguousarray(x[:, 0], np.float32); xr = np.ascontiguousarray(x[:, 1], np.float32)
    yl = np.zeros(n, np.float32); yr = np.zeros(n, np.float32); vmax = -400.0
    for i in range(0, n, block):
        m = min(block, n - i)
        lib.chimera_process_f32(h, xl[i:].ctypes.data_as(f32p), xr[i:].ctypes.data_as(f32p),
                                yl[i:].ctypes.data_as(f32p), yr[i:].ctypes.data_as(f32p), m)
        v = (C.c_double * 8)(); lib.chimera_get_meters(h, v); vmax = max(vmax, v[3])
    lib.chimera_destroy(h)
    return np.stack([yl, yr], 1).astype(np.float64), vmax

def tp(y, fs, up, beta, tail=0.02):
    z = resample_poly(y, up, 1, axis=0, window=('kaiser', beta))
    z = z[:len(z) - int(tail * fs) * up]
    return 20 * np.log10(np.max(np.abs(z)) + 1e-30)

BS1770 = np.array([
    [0.0017089843750, 0.0109863281250, -0.0196533203125, 0.0332031250000, -0.0594482421875, 0.1373291015625,
     0.9721679687500, -0.1022949218750, 0.0476074218750, -0.0266113281250, 0.0148925781250, -0.0083007812500],
    [-0.0291748046875, 0.0292968750000, -0.0517578125000, 0.0891113281250, -0.1665039062500, 0.4650878906250,
     0.7797851562500, -0.2003173828125, 0.1015625000000, -0.0582275390625, 0.0330810546875, -0.0189208984375],
    [-0.0189208984375, 0.0330810546875, -0.0582275390625, 0.1015625000000, -0.2003173828125, 0.7797851562500,
     0.4650878906250, -0.1665039062500, 0.0891113281250, -0.0517578125000, 0.0292968750000, -0.0291748046875],
    [-0.0083007812500, 0.0148925781250, -0.0266113281250, 0.0476074218750, -0.1022949218750, 0.9721679687500,
     0.1373291015625, -0.0594482421875, 0.0332031250000, -0.0196533203125, 0.0109863281250, 0.0017089843750]])

def bs1770(y, fs, tail=0.02):
    from scipy.signal import fftconvolve
    mx = 0.0
    for c in range(y.shape[1]):
        for ph in range(4):
            z = fftconvolve(y[:, c], BS1770[ph], 'same')
            mx = max(mx, np.max(np.abs(z[:len(z) - int(tail * fs)])))
    return 20 * np.log10(mx + 1e-30)

def ideal(y, up=8, seg=1 << 14):
    mx = 0.0
    if len(y) < seg: return float('nan')
    for i in range(0, len(y) - seg + 1, seg // 2):
        z = resample(y[i:i + seg], seg * up, axis=0)[seg * up // 8: seg * up * 7 // 8]
        mx = max(mx, np.abs(z).max())
    return 20 * np.log10(mx + 1e-30)

def tpcheck_material(fs, secs, seed=7):
    """limiter programme: white noise + kick, peak 0.5"""
    rng = np.random.default_rng(seed); n = int(fs * secs)
    x = 0.3 * rng.standard_normal((n, 2))
    for k0 in range(0, n, fs // 2):
        L = min(fs // 4, n - k0); tt = np.arange(L) / fs
        x[k0:k0 + L] += (0.9 * np.sin(2 * np.pi * (50 + 120 * np.exp(-tt * 30)) * tt) * np.exp(-tt * 8))[:, None]
    return (x * 0.5 / np.abs(x).max()).astype(np.float32)

def drums(fs, secs, seed=3):
    rng = np.random.default_rng(seed); n = int(fs * secs); x = np.zeros((n, 2))
    for k0 in range(0, n, int(fs * 0.25)):
        L = min(int(fs * 0.2), n - k0); tt = np.arange(L) / fs
        x[k0:k0 + L] += (np.sin(2 * np.pi * (45 + 150 * np.exp(-tt * 40)) * tt) * np.exp(-tt * 10))[:, None]
        if (k0 // int(fs * 0.25)) % 2:
            x[k0:k0 + L] += 0.8 * rng.standard_normal((L, 2)) * np.exp(-tt * 30)[:, None]
    return np.clip(4.0 * x, -1.0, 1.0).astype(np.float32)          # hard-clipped, full scale

def tone(fs, secs, f, phase, amp):
    t = np.arange(int(fs * secs)) / fs
    s = amp * np.sin(2 * np.pi * f * t + phase)
    return np.stack([s, s], 1).astype(np.float32)

def square(fs, secs, f=997.0, amp=0.999):
    t = np.arange(int(fs * secs)) / fs
    s = amp * np.sign(np.sin(2 * np.pi * f * t))
    return np.stack([s, -s], 1).astype(np.float32)

def nyq_bursts(fs, secs, amp=0.99):
    """2-ms Hann bursts at 0.45 fs, alternating phase, every 20 ms"""
    n = int(fs * secs); x = np.zeros(n); L = int(0.002 * fs); w = np.hanning(L)
    for k, k0 in enumerate(range(0, n - L, int(0.02 * fs))):
        x[k0:k0 + L] = amp * w * np.sin(np.pi * 0.9 * np.arange(L) + k * 0.7)
    return np.stack([x, x], 1).astype(np.float32)

def steps(fs, secs, amp=0.99):
    """full-scale square at 50 Hz with instantaneous edges (Gibbs overshoot) and isolated impulses"""
    n = int(fs * secs); t = np.arange(n) / fs
    x = amp * np.sign(np.sin(2 * np.pi * 50 * t))
    x[::997] = -x[::997]
    return np.stack([x, x], 1).astype(np.float32)

def white12(fs, secs, seed=9):
    rng = np.random.default_rng(seed)
    return np.clip(0.25 * rng.standard_normal((int(fs * secs), 2)), -1, 1).astype(np.float32)

IN12 = 100.0 * (12.0 / 18.0) ** (1 / 1.35)                     # INPUT law 18*(x/100)^1.35 = +12 dB
cases = []
for fs in (44100, 48000, 96000):
    x = tpcheck_material(fs, 6.0)
    for tm in ((30, 25), (0, 0)):
        for ceil in (-1.0, -0.3):
            for inp in (50, 100):
                cases.append((f'tp_check material, TWIN/MELT {tm[0]}/{tm[1]}, INPUT {inp}', fs, x,
                              dict(INPUT=inp, CEILING=ceil, TWIN=tm[0], MELT=tm[1]), ceil))
for fs in (44100, 48000, 96000):
    cases += [
        ('square 997 Hz full scale, INPUT 100', fs, square(fs, 3.0), dict(INPUT=100, CEILING=-1.0), -1.0),
        ('clipped drums full scale, INPUT 100', fs, drums(fs, 4.0), dict(INPUT=100, CEILING=-0.3, TWIN=60, MELT=80), -0.3),
        ('fs/4 sine at 45 deg, 0.999, INPUT 0', fs, tone(fs, 3.0, fs / 4, np.pi / 4, 0.999), dict(INPUT=0, CEILING=-1.0, TWIN=0, MELT=0), -1.0),
        ('fs/4 sine at 45 deg, 0.999, INPUT 100', fs, tone(fs, 3.0, fs / 4, np.pi / 4, 0.999), dict(INPUT=100, CEILING=-0.3), -0.3),
        (f'white noise +12 dB drive (INPUT {IN12:.1f})', fs, white12(fs, 4.0), dict(INPUT=IN12, CEILING=-1.0, TWIN=0, MELT=0), -1.0),
        (f'white noise +12 dB drive, TWIN/MELT on', fs, white12(fs, 4.0), dict(INPUT=IN12, CEILING=-1.0, TWIN=60, MELT=100), -1.0),
        ('0.45 fs Hann bursts, 0.99, INPUT 0', fs, nyq_bursts(fs, 3.0), dict(INPUT=0, CEILING=-1.0, TWIN=0, MELT=0), -1.0),
        ('50 Hz full-scale steps + impulses, INPUT 100', fs, steps(fs, 3.0), dict(INPUT=100, CEILING=-1.0), -1.0),
        ('CEILING -3, tp_check material, INPUT 100', fs, tpcheck_material(fs, 4.0, seed=4), dict(INPUT=100, CEILING=-3.0, SEEK=0.5), -3.0),
    ]
# low sample rates
for fs in (22050, 32000):
    cases.append(('fs/4 sine at 45 deg, 0.999, INPUT 0', fs, tone(fs, 3.0, fs / 4, np.pi / 4, 0.999),
                  dict(INPUT=0, CEILING=-1.0, TWIN=0, MELT=0), -1.0))

T0 = time.time()
log('CHIMERA brain -- true-peak gate on adversarial material (v2.1, native build)')
log(f'build: {os.path.basename(argv[0])}, {platform.system()} {platform.machine()}, Python {platform.python_version()}')
log('dB over CEILING (<= 0 passes): sample | 4x K12 | 4x K5 | 8x K12 | 8x K5 | BS.1770 || meter under-read | ideal FFT 8x (info)')
worst = np.full(8, -99.0)
for name, fs, x, prm, ceil in cases:
    y, vmax = render(fs, x, prm)
    r = np.array([20 * np.log10(np.abs(y).max() + 1e-30), tp(y, fs, 4, 12.0), tp(y, fs, 4, 5.0),
                  tp(y, fs, 8, 12.0), tp(y, fs, 8, 5.0), bs1770(y, fs)]) - ceil
    under = r[1:].max() - (vmax - ceil)
    idl = ideal(y[int(0.2 * fs):]) - ceil
    worst = np.maximum(worst, np.r_[r, under, idl])
    ok = bool(np.all(r <= 0.0) and under <= 0.05)
    log(f'  {fs:6d} {name:45s} CEIL {ceil:+.1f}: ' + ' | '.join(f'{v:+.3f}' for v in r) +
        f' || {under:+.3f} | {idl:+.3f}  {"ok" if ok else "FAIL"}')
    if not ok: fails.append(f'{fs} {name} CEILING {ceil}')
log('worst: ' + ' | '.join(f'{v:+.3f}' for v in worst[:6]) + f' || meter under-read {worst[6]:+.3f} | ideal {worst[7]:+.3f} (info)')
log(f'RESULT: {"PASS" if not fails else "FAIL"} ({len(fails)} of {len(cases)} cases failed), {time.time() - T0:.0f} s')
for f in fails: log('  ' + f)
os.makedirs(OUT, exist_ok=True)
open(os.path.join(OUT, 'tp_adversarial.txt'), 'w').write('\n'.join(report) + '\n')
sys.exit(1 if fails else 0)
