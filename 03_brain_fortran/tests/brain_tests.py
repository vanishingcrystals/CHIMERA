"""Limiter tests: null, bypass, true peak, distortion, repeatability, Tier B.
usage: brain_tests.py CHIMERA_dsp.dll [libngspice-0.dll] [--out DIR]"""
import ctypes as C, numpy as np, sys, time, os, platform
from scipy.signal import resample_poly, resample

HERE = os.path.dirname(os.path.abspath(__file__))
argv = list(sys.argv[1:])
OUT = os.path.join(HERE, '..', 'results')
if '--out' in argv:
    i = argv.index('--out'); OUT = argv[i + 1]; del argv[i:i + 2]
lib = C.CDLL(argv[0])
NG = argv[1] if len(argv) > 1 else None
f32p = C.POINTER(C.c_float)
lib.chimera_create.restype = C.c_int
lib.chimera_activate.argtypes = [C.c_int, C.c_double, C.c_int, C.c_int]
lib.chimera_activate.restype = C.c_int
lib.chimera_get_latency.argtypes = [C.c_int]
lib.chimera_get_latency.restype = C.c_int
lib.chimera_set_param.argtypes = [C.c_int, C.c_int, C.c_double]
lib.chimera_process_f32.argtypes = [C.c_int, f32p, f32p, f32p, f32p, C.c_int]
lib.chimera_get_meters.argtypes = [C.c_int, C.POINTER(C.c_double)]
lib.chimera_tierb_open.argtypes = [C.c_int, C.c_char_p]
lib.chimera_tierb_open.restype = C.c_int
lib.chimera_set_offline.argtypes = [C.c_int, C.c_int]
for f in ('chimera_destroy', 'chimera_reset', 'chimera_idle', 'chimera_tierb_close', 'chimera_deactivate'):
    getattr(lib, f).argtypes = [C.c_int]
P = dict(INPUT=0, CEILING=1, TWIN=2, INERTIA=3, MELT=4, SEEK=5, LINK=6, RPM=7, BYPASS=8, DELTA=9)
report = []
fails = []
def log(s=''):
    print(s, flush=True); report.append(s)
def gate(ok, what):
    if not ok:
        fails.append(what); log(f'    FAIL: {what}')
    return ok

def make(fs, params=None, block=512, tierb=False, offline=False):
    h = lib.chimera_create()
    assert h >= 0, 'chimera_create failed'
    for k, v in (params or {}).items():
        lib.chimera_set_param(h, P[k], float(v))
    lat = lib.chimera_activate(h, float(fs), 2, block)
    assert lat >= 0, 'chimera_activate failed'
    if tierb:
        ok = lib.chimera_tierb_open(h, NG.encode())
        assert ok == 1, 'tier B did not open'
    lib.chimera_set_offline(h, 1 if offline else 0)
    return h, lat

def run(h, x, block=512, idle=False, meter_from=None):
    """x: (n, 2) float32 -> y (n, 2); with meter_from also (max of meter v(4) after that sample,
    max GR over the run): the meters are read every block, as the Spine's timer does"""
    n = x.shape[0]
    xl = np.ascontiguousarray(x[:, 0], np.float32); xr = np.ascontiguousarray(x[:, 1], np.float32)
    yl = np.zeros(n, np.float32); yr = np.zeros(n, np.float32)
    vmax = -400.0; grmax = 0.0
    for i in range(0, n, block):
        m = min(block, n - i)
        lib.chimera_process_f32(h, xl[i:].ctypes.data_as(f32p), xr[i:].ctypes.data_as(f32p),
                                yl[i:].ctypes.data_as(f32p), yr[i:].ctypes.data_as(f32p), m)
        if idle:
            lib.chimera_idle(h)
        if meter_from is not None:
            v = meters(h)
            grmax = max(grmax, v[1])
            if i >= meter_from: vmax = max(vmax, v[3])
    y = np.stack([yl, yr], 1)
    return (y, vmax, grmax) if meter_from is not None else y

def meters(h):
    v = (C.c_double * 8)(); lib.chimera_get_meters(h, v); return list(v)

def tp_db(y, fs, up, beta, skip=0.2, tail=0.02):
    """true peak by windowed-sinc oversampling (scipy resample_poly, +-10 input samples).  The whole
    output is oversampled before it is trimmed, or the cut would ring."""
    z = resample_poly(y.astype(np.float64), up, 1, axis=0, window=('kaiser', beta))
    z = z[int(skip * fs) * up: len(z) - int(tail * fs) * up]
    return 20 * np.log10(np.max(np.abs(z)) + 1e-30)

# ITU-R BS.1770-4 Annex 2 true-peak filter
BS1770 = np.array([
    [0.0017089843750, 0.0109863281250, -0.0196533203125, 0.0332031250000, -0.0594482421875, 0.1373291015625,
     0.9721679687500, -0.1022949218750, 0.0476074218750, -0.0266113281250, 0.0148925781250, -0.0083007812500],
    [-0.0291748046875, 0.0292968750000, -0.0517578125000, 0.0891113281250, -0.1665039062500, 0.4650878906250,
     0.7797851562500, -0.2003173828125, 0.1015625000000, -0.0582275390625, 0.0330810546875, -0.0189208984375],
    [-0.0189208984375, 0.0330810546875, -0.0582275390625, 0.1015625000000, -0.2003173828125, 0.7797851562500,
     0.4650878906250, -0.1665039062500, 0.0891113281250, -0.0517578125000, 0.0292968750000, -0.0291748046875],
    [-0.0083007812500, 0.0148925781250, -0.0266113281250, 0.0476074218750, -0.1022949218750, 0.9721679687500,
     0.1373291015625, -0.0594482421875, 0.0332031250000, -0.0196533203125, 0.0109863281250, 0.0017089843750]])

def tp_bs1770_db(y, fs, skip=0.2, tail=0.02):
    """true peak through the BS.1770-4 Annex 2 filter itself (4 phases), the whole output filtered
    first and only then trimmed"""
    from scipy.signal import fftconvolve
    y = np.atleast_2d(y.astype(np.float64).T).T
    a, b = int(skip * fs), y.shape[0] - int(tail * fs)
    mx = 0.0
    for c in range(y.shape[1]):
        for ph in range(4):
            mx = max(mx, np.max(np.abs(fftconvolve(y[:, c], BS1770[ph], 'same')[a:b])))
    return 20 * np.log10(mx + 1e-30)

def tp_ideal_db(y, fs, skip=0.2, up=8, seg=1 << 15):
    """brick-wall (FFT) 8x reconstruction over overlapping segments, middles only: information"""
    y = y.astype(np.float64)[int(skip * fs) - seg // 8:]
    mx = 0.0
    for i in range(0, len(y) - seg, seg // 2):
        z = resample(y[i:i + seg], seg * up, axis=0)[seg * up // 8: seg * up * 7 // 8]
        mx = max(mx, np.abs(z).max())
    return 20 * np.log10(mx + 1e-30)

def program(fs, secs, seed=1):
    """drum-like transients + bass + bright noise; peaky"""
    rng = np.random.default_rng(seed)
    n = int(fs * secs); t = np.arange(n) / fs
    x = 0.25 * rng.standard_normal((n, 2))
    # pink-ish: one-pole low-pass mix
    for ch in range(2):
        z = 0.0; y = np.empty(n)
        for i in range(n):
            z = 0.98 * z + 0.02 * x[i, ch]; y[i] = z
        x[:, ch] = 0.6 * x[:, ch] + 4.0 * y
    kick = np.zeros(n)
    for k0 in range(0, n, int(fs * 0.5)):
        L = min(int(fs * 0.25), n - k0)
        tt = np.arange(L) / fs
        kick[k0:k0 + L] += 0.9 * np.sin(2 * np.pi * (50 + 120 * np.exp(-tt * 30)) * tt) * np.exp(-tt * 8)
    snare = np.zeros(n)
    for k0 in range(int(fs * 0.25), n, int(fs * 0.5)):
        L = min(int(fs * 0.12), n - k0)
        snare[k0:k0 + L] += 0.7 * rng.standard_normal(L) * np.exp(-np.arange(L) / fs * 35)
    x[:, 0] += kick + snare; x[:, 1] += kick + 0.8 * snare
    x *= 0.5 / np.max(np.abs(x))
    return x.astype(np.float32)

T_START = time.time()
log('CHIMERA brain measurement report (v2.1' + (', native Windows build: MSYS2 gfortran, bundled ngspice-42 DLL)'
                                                if platform.system() == 'Windows' else ')'))
log(f'build: {os.path.basename(argv[0])}, {platform.system()} {platform.machine()}, Python {platform.python_version()}, '
    f'numpy {np.__version__}')
log('=' * 72)
# ------------------------------------------------------------------------------------------- 1
for fs in (44100, 48000, 96000):
    h, lat = make(fs, dict(INPUT=0, CEILING=0.0, TWIN=30, MELT=25))
    n = int(fs * 1.0)
    rng = np.random.default_rng(3)
    from scipy.signal import butter, sosfiltfilt
    sos = butter(12, 18000, fs=fs, output='sos')                     # the chain is flat to 20 kHz
    x = (0.05 * sosfiltfilt(sos, rng.standard_normal((n, 2)), axis=0)).astype(np.float32)
    y = run(h, x)
    sk = int(0.06 * fs)
    d = y[lat + sk:, :] - x[sk:n - lat, :]
    err = 20 * np.log10(np.max(np.abs(d)) + 1e-30)
    m = meters(h)
    log(f'[1] fs {fs}: latency {lat} samples ({lat / fs * 1e3:.3f} ms); null residual below threshold: {err:.1f} dBFS')
    gate(err <= -120.0, f'[1] null residual {err:.1f} dBFS > -120 at {fs}')
    gate(lib.chimera_get_latency(h) == lat and int(m[4]) == lat, f'[1] latency figures disagree at {fs}')
    lib.chimera_destroy(h)
# ------------------------------------------------------------------------------------------- 2
fs = 48000
h, lat = make(fs, dict(INPUT=100, BYPASS=1))
x = program(fs, 1.0)
y = run(h, x)
sk = int(0.1 * fs)
d = y[lat + sk:] - x[sk:len(x) - lat]
log(f'[2] bypass at INPUT 100 %: max |out - delayed in| = {np.max(np.abs(d)):.3g}')
gate(np.max(np.abs(d)) == 0, '[2] bypass not bit-exact')
lib.chimera_destroy(h)
# ------------------------------------------------------------------------------------------- 3
log('[3] true peak of the output vs CEILING, program material, 10 s (dB over CEILING; <= 0 passes):')
log('    columns: sample peak | 4x Kaiser-12 (BS.1770 style) | 8x Kaiser-12 | 8x Kaiser-5 | '
    'BS.1770-4 Annex 2 filter | meter v(4) under-read | ideal FFT 8x (info)')
worst = dict(sp=-99, k4=-99, k8=-99, k5=-99, bs=-99, under=-99, ideal=-99)
for fs in (44100, 48000):
    x = program(fs, 10.0, seed=7)
    for ceil in (-1.0, -0.3, -3.0):
        for inp in (50, 100):
            for seek in (0.5, 2.0, 5.0):
                h, lat = make(fs, dict(INPUT=inp, CEILING=ceil, SEEK=seek, TWIN=30, MELT=25))
                y, vmax, grmax = run(h, x, meter_from=int(0.2 * fs) + 1024)
                r = dict(sp=20 * np.log10(np.max(np.abs(y[int(0.2 * fs):])) + 1e-30) - ceil,
                         k4=tp_db(y, fs, 4, 12.0) - ceil, k8=tp_db(y, fs, 8, 12.0) - ceil,
                         k5=tp_db(y, fs, 8, 5.0) - ceil)
                # (scipy's Kaiser-5 filter is DC-normalised, so its phase-0 taps read the samples
                #  themselves ~0.006 dB high; the meter uses the samples as they are)
                r['under'] = max(r['k8'], r['k5']) - (vmax - ceil)
                r['ideal'] = tp_ideal_db(y, fs) - ceil
                r['bs'] = tp_bs1770_db(y, fs) - ceil
                for k in worst: worst[k] = max(worst[k], r[k])
                log(f'    fs {fs} ceiling {ceil:+.1f} INPUT {inp:3d}% SEEK {seek:.1f} ms: {r["sp"]:+.3f} | {r["k4"]:+.3f} | '
                    f'{r["k8"]:+.3f} | {r["k5"]:+.3f} | {r["bs"]:+.3f} | {r["under"]:+.3f} | {r["ideal"]:+.3f}   GR max {grmax:.1f} dB')
                ok = r['sp'] <= 0 and r['k4'] <= 0 and r['k8'] <= 0 and r['k5'] <= 0 and r['bs'] <= 0
                gate(ok, f'[3] over CEILING: fs {fs} ceiling {ceil} INPUT {inp} SEEK {seek}')
                gate(r['under'] <= 0.05, f'[3] output meter under-reads by {r["under"]:.3f} dB: fs {fs} ceiling {ceil} INPUT {inp} SEEK {seek}')
                lib.chimera_destroy(h)
log(f'    worst over CEILING: sample {worst["sp"]:+.3f}, 4x {worst["k4"]:+.3f}, 8x K12 {worst["k8"]:+.3f}, '
    f'8x K5 {worst["k5"]:+.3f}, BS.1770 {worst["bs"]:+.3f} dB; meter under-read {worst["under"]:+.3f} dB; '
    f'ideal FFT 8x {worst["ideal"]:+.3f} dB (info)')
# tones where the BS.1770 filter reads highest
for fs, f0, ph in ((48000, 4000, 0.7), (48000, 4410, 0.0), (44100, 4410, 0.0), (44100, 4800, 0.0)):
    tt = np.arange(fs) / fs
    x = np.stack([0.99 * np.sin(2 * np.pi * f0 * tt + ph)] * 2, 1).astype(np.float32)
    h, lat = make(fs, dict(INPUT=50, CEILING=-1.0, TWIN=0, MELT=0))
    y = run(h, x)
    lib.chimera_destroy(h)
    r = [20 * np.log10(np.max(np.abs(y[int(0.3 * fs):])) + 1e-30), tp_db(y, fs, 4, 12.0, skip=0.3),
         tp_db(y, fs, 8, 5.0, skip=0.3), tp_bs1770_db(y, fs, skip=0.3)]
    log(f'    tone {f0} Hz at fs {fs}, INPUT 50, CEILING -1.0: sample {r[0] + 1:+.3f} | 4x K12 {r[1] + 1:+.3f} | '
        f'8x K5 {r[2] + 1:+.3f} | BS.1770 {r[3] + 1:+.3f} dB over CEILING')
    gate(max(r) <= -1.0, f'[3] tone {f0} Hz at {fs} over CEILING')
# ------------------------------------------------------------------------------------------- 4
fs = 48000
n = fs * 3
t = np.arange(n) / fs
for inp, label in ((30, 'light'), (60, 'moderate'), (90, 'heavy')):
    x = np.stack([0.7 * np.sin(2 * np.pi * 1000 * t)] * 2, 1).astype(np.float32)
    h, lat = make(fs, dict(INPUT=inp, CEILING=-1.0, TWIN=0, MELT=0))
    y = run(h, x)[fs:, 0].astype(np.float64)
    w = np.blackman(len(y)); Y = np.fft.rfft(y * w); f = np.fft.rfftfreq(len(y), 1 / fs)
    k = np.argmin(np.abs(f - 1000)); fund = np.sum(np.abs(Y[k - 6:k + 7]) ** 2)
    band = (f > 20) & (f < 20000); tot = np.sum(np.abs(Y[band]) ** 2)
    thdn = 10 * np.log10(max(tot - fund, 1e-30) / fund)
    m = meters(h)
    log(f'[4] 1 kHz at 0.7 FS, INPUT {inp}% ({label}), TWIN 0, MELT 0: GR {m[0]:.2f} dB, THD+N {thdn:.1f} dB')
    gate(thdn <= -100.0, f'[4] THD+N {thdn:.1f} dB > -100 at INPUT {inp}')
    lib.chimera_destroy(h)
# low tones: the true-peak stage must stay idle
n = fs * 4
t = np.arange(n) / fs
for f0, lim in ((200, -95.0), (400, -120.0)):
    x = np.stack([0.95 * np.sin(2 * np.pi * f0 * t)] * 2, 1).astype(np.float32)
    h, lat = make(fs, dict(INPUT=30, CEILING=-1.0, TWIN=0, MELT=0))
    y = run(h, x)[2 * fs:, 0].astype(np.float64)
    m = meters(h)
    lib.chimera_destroy(h)
    w = np.blackman(len(y)); Y = np.abs(np.fft.rfft(y * w)) ** 2; f = np.fft.rfftfreq(len(y), 1 / fs)
    k = int(round(f0 * len(y) / fs)); fund = Y[k - 6:k + 7].sum()
    band = (f > 15) & (f < 20000); tot = Y[band].sum()
    thdn = 10 * np.log10(max(tot - fund, 1e-30) / fund)
    log(f'[4] {f0} Hz at 0.95 FS, INPUT 30%, TWIN 0, MELT 0: GR {m[0]:.2f} dB, THD+N {thdn:.1f} dB')
    gate(thdn <= lim, f'[4] THD+N {thdn:.1f} dB > {lim} at {f0} Hz')
# ------------------------------------------------------------------------------------------- 5
fs = 44100
x = program(fs, 4.0, seed=11)
ys = []
for rep in range(2):
    h, lat = make(fs, dict(INPUT=85, TWIN=60, MELT=80, SEEK=1.5, LINK=70, RPM=0))
    ys.append(run(h, x)); lib.chimera_destroy(h)
same = np.array_equal(ys[0], ys[1])
log(f'[5] determinism, Tier A only: two runs identical = {same}')
gate(same, '[5] Tier A not deterministic')
# reset() must give a fresh instance (the SID voice kept its state, -48 dB difference)
h, lat = make(fs, dict(INPUT=85, TWIN=70, MELT=100, SEEK=1.5, LINK=70))
run(h, program(fs, 2.0, seed=12))
lib.chimera_reset(h)
yr = run(h, x); lib.chimera_destroy(h)
h, lat = make(fs, dict(INPUT=85, TWIN=70, MELT=100, SEEK=1.5, LINK=70))
yf = run(h, x); lib.chimera_destroy(h)
same = np.array_equal(yr, yf)
log(f'[5] reset() then render == fresh instance: {same}')
gate(same, '[5] reset() does not restore a fresh instance')
# a NaN sample rate is refused (it was accepted and the next process faulted)
h = lib.chimera_create()
r = lib.chimera_activate(h, float('nan'), 2, 512)
lib.chimera_destroy(h)
log(f'[5] activate(NaN) -> {r}')
gate(r == -1, '[5] activate accepted a NaN sample rate')
# ------------------------------------------------------------------------------------------- 6
if NG:
    fs = 48000
    x = program(fs, 20.0, seed=5)
    outs = []
    for rep in range(2):
        h, lat = make(fs, dict(INPUT=100, TWIN=60, MELT=100, SEEK=2.0), tierb=True, offline=True)
        t0 = time.time(); y = run(h, x, idle=True); t1 = time.time()
        m = meters(h)
        outs.append(y)
        log(f'[6] Tier B offline run {rep + 1}: attached {int(m[5])}, late exchanges {int(m[6])}, '
            f'wall {t1 - t0:.2f} s for 20 s of audio, release tau now {m[7]:.0f} ms')
        gate(int(m[5]) == 1, f'[6] Tier B not attached at the end of run {rep + 1}')
        gate(int(m[6]) == 0, f'[6] {int(m[6])} late exchanges offline in run {rep + 1}')
        lib.chimera_tierb_close(h); lib.chimera_destroy(h)
    same = np.array_equal(outs[0], outs[1])
    log(f'    Tier B offline determinism: two runs identical = {same}')
    gate(same, '[6] Tier B offline not deterministic')
    h, lat = make(fs, dict(INPUT=100, TWIN=60, MELT=100, SEEK=2.0))
    ya = run(h, x); lib.chimera_destroy(h)
    diff = 20 * np.log10(np.max(np.abs(ya - outs[0])) + 1e-30)
    log(f'    Tier A mirror vs Tier B: max sample difference {diff:.1f} dBFS (the circuits differ in detail, not in kind)')
    gate(diff > -200.0, '[6] Tier B output identical to Tier A: the simulation did not take part')
    tpb = max(tp_db(outs[0], fs, 4, 12.0), tp_db(outs[0], fs, 8, 12.0), tp_db(outs[0], fs, 8, 5.0))
    log(f'    Tier B output true peak {tpb:+.3f} dBTP at CEILING -1.0 (max of 4x K12, 8x K12, 8x K5)')
    gate(tpb <= -1.0, '[6] Tier B output over CEILING')
else:
    log('[6] Tier B: skipped (no ngspice library given)')
# ------------------------------------------------------------------------------------------- 7
for fs in (44100, 48000):
    x = program(fs, 5.0, seed=2)
    h, lat = make(fs, dict(INPUT=80, TWIN=40, MELT=50))
    t0 = time.perf_counter(); run(h, x); t1 = time.perf_counter()
    log(f'[7] CPU fs {fs}: {t1 - t0:.2f} s for 5 s stereo -> realtime factor {(t1 - t0) / 5.0:.3f} (one core)')
    gate((t1 - t0) / 5.0 < 1.0, f'[7] slower than realtime at {fs}')
    lib.chimera_destroy(h)
log('=' * 72)
log(f'RESULT: {"PASS" if not fails else "FAIL"} ({len(fails)} failed gate checks), {time.time() - T_START:.0f} s')
for f in fails:
    log('  ' + f)
os.makedirs(OUT, exist_ok=True)
open(os.path.join(OUT, 'brain_tests_report.txt'), 'w').write('\n'.join(report) + '\n')
sys.exit(1 if fails else 0)
