"""Compares a screenshot of the window with face_preview.py.
usage: compare_shot.py <kit> <chimera_layout.dba> <shot_shm.bin> <shot_client.bmp> <outdir>"""
import os, sys, importlib.util
import numpy as np
from PIL import Image

here = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True          # no __pycache__ in tools\
spec = importlib.util.spec_from_file_location('face_preview', os.path.join(here, '..', 'tools', 'face_preview.py'))
fp = importlib.util.module_from_spec(spec); spec.loader.exec_module(fp)

kit, layout, snap, shot, outdir = sys.argv[1:6]
S = open(snap, 'rb').read()
prev, info = fp.render(kit, layout, S)
real = Image.open(shot).convert('RGB')
assert real.size == prev.size, (real.size, prev.size)
A = np.asarray(real).astype(np.int32); B = np.asarray(prev).astype(np.int32)
D = np.abs(A - B)
v, arr = fp.load_layout(layout)

def mad(x1, y1, x2, y2):
    return float(D[y1:y2, x1:x2].mean())

print('mean |diff| whole panel: %.2f / 255' % mad(0, 0, A.shape[1], A.shape[0]))
regions = {
    'level history plot': (v['plotX0'], v['plotY0'], v['plotX1'], v['plotY1'] + 1),
    'GR bar': (v['grX'], v['grY0'], v['grX'] + 20, v['grY0'] + 64 * v['grPitch'] + 4),
    'GR readout': (v['rdRightX'] - 8 * v['glyphW'], v['rdTopY'], v['rdRightX'], v['rdTopY'] + v['glyphH']),
}
for i, name in enumerate(['INPUT', 'CEILING', 'TWIN', 'INERTIA', 'MELT', 'SEEK', 'LINK', 'RPM', 'BYPASS', 'DELTA']):
    c = arr['ctlCell'][i]
    regions[name] = (arr['ctlSx'][i], arr['ctlSy'][i], arr['ctlSx'][i] + c, arr['ctlSy'][i] + c)
for k, r in regions.items():
    print('  %-20s %6.2f' % (k, mad(*r)))
# where are the big differences?
big = (D.mean(axis=2) > 40)
ys, xs = np.nonzero(big)
print('pixels differing by more than 40: %d (%.3f %%)' % (big.sum(), 100.0 * big.sum() / big.size))
if big.sum():
    print('  bounding box of those: x %d..%d, y %d..%d' % (xs.min(), xs.max(), ys.min(), ys.max()))

# ---- knob / switch frames actually shown
bg = Image.open(os.path.join(kit, '1x', 'body', 'panel_background.png')).convert('RGBA')
bad = []
for i in range(10):
    sheet = Image.open(os.path.join(kit, arr['ctlSheet$'][i].replace('\\', '/').split('gui/', 1)[1])).convert('RGBA')
    across, down, frames, c = arr['ctlAcross'][i], arr['ctlDown'][i], arr['ctlFrames'][i], arr['ctlCell'][i]
    sx, sy = arr['ctlSx'][i], arr['ctlSy'][i]
    shot_crop = A[sy:sy + c, sx:sx + c].astype(np.float32)
    base = bg.crop((sx, sy, sx + c, sy + c))
    scores = []
    for f in range(1, frames + 1):
        k = f - 1
        cellim = sheet.crop(((k % across) * c, (k // across) * c, (k % across + 1) * c, (k // across + 1) * c))
        comp = base.copy(); comp.alpha_composite(cellim)
        scores.append(float(np.abs(np.asarray(comp.convert('RGB')).astype(np.float32) - shot_crop).mean()))
    best = int(np.argmin(scores)) + 1
    want = info['frames'][i]
    ok = best == want
    if not ok: bad.append(i)
    print('  control %d: value %.3f -> frame %d expected, screenshot shows frame %d (score %.2f; expected frame scores %.2f)'
          % (i, info['params'][i], want, best, scores[best - 1], scores[want - 1]))

# ---- GR bar, hold marker, readout: the whole-panel figure cannot see these (a wrong bar, a missing
# marker or a blank readout all stay under 1 / 255), so each is identified like the knob frames
kp = lambda p: os.path.join(kit, p.replace('\\', '/').split('gui/', 1)[1])
disp = bg.copy(); disp.alpha_composite(Image.open(kp(v['fileGlass$'])).convert('RGBA'), (v['glassX'], v['glassY']))
def rgb(im):
    return np.asarray(im.convert('RGB')).astype(np.float32)
def score(im, x, y):
    h, w = np.asarray(im).shape[:2]
    return float(np.abs(rgb(im) - A[y:y + h, x:x + w].astype(np.float32)).mean())
sheet = Image.open(kp(v['fileGrSheet$'])).convert('RGBA')
cw, ch = sheet.width // 65, sheet.height
gx, gy = v['grX'], v['grY0']
hold_im = Image.open(kp(v['fileGrHold$'])).convert('RGBA')
th = [arr['grThresh#'][k] for k in range(1, 65)]
hold_want = max([k for k in range(1, 65) if info['hold'] > th[k - 1]], default=0)
def gr_comp(frame, hs):
    c = disp.crop((gx, gy, gx + cw, gy + ch))
    c.alpha_composite(sheet.crop(((frame - 1) * cw, 0, frame * cw, ch)))
    if hs > 0:
        c.alpha_composite(hold_im, (0, (hs - 1) * v['grPitch']))
    return c
bar_scores = [score(gr_comp(f, hold_want), gx, gy) for f in range(1, 66)]
bar_best, bar_want = int(np.argmin(bar_scores)) + 1, info['segs'] + 1
print('  GR bar: %.2f dB -> frame %d expected, screenshot shows frame %d' % (info['gr'], bar_want, bar_best))
if bar_best != bar_want: bad.append('GR bar')
hold_scores = [score(gr_comp(bar_want, hs), gx, gy) for hs in range(0, 65)]
hold_best = int(np.argmin(hold_scores))
print('  GR hold: %.2f dB -> marker at segment %d expected, screenshot shows %d (0 = none)' % (info['hold'], hold_want, hold_best))
if hold_best != hold_want: bad.append('GR hold')
atlas = Image.open(kp(v['fileGlyphs$'])).convert('RGBA')
gw, gh = atlas.width // v['glyphCols'], atlas.height // v['glyphRows']
txt = info['readout']
rx = v['rdRightX'] - len(txt) * v['glyphW']
read_bad = 0
for i, c in enumerate(txt):
    x, y = rx + i * v['glyphW'], v['rdTopY']
    base = disp.crop((x, y, x + gw, y + gh))
    cand = {}
    for f in range(1, max(arr['glyphFrame'].values()) + 1):
        k = f - 1
        g = base.copy()
        g.alpha_composite(atlas.crop(((k % v['glyphCols']) * gw, (k // v['glyphCols']) * gh, (k % v['glyphCols'] + 1) * gw, (k // v['glyphCols'] + 1) * gh)))
        cand[f] = score(g, x, y)
    best = min(cand, key=cand.get)
    want = arr['glyphFrame'].get(ord(c), 1)
    if best != want: read_bad += 1
print('  GR readout %r: %d of %d glyphs differ from the expected ones' % (txt.replace(chr(150), '-'), read_bad, len(txt)))
if read_bad: bad.append('GR readout')
hist = mad(v['plotX0'], v['plotY0'], v['plotX1'], v['plotY1'] + 1)

os.makedirs(outdir, exist_ok=True)
Image.fromarray(np.clip(D * 4, 0, 255).astype(np.uint8)).save(os.path.join(outdir, 'diff.png'))
sbs = Image.new('RGB', (A.shape[1], A.shape[0] * 2)); sbs.paste(real, (0, 0)); sbs.paste(prev, (0, A.shape[0]))
sbs.save(os.path.join(outdir, 'side_by_side.png')); prev.save(os.path.join(outdir, 'preview_from_shot_shm.png'))
whole = mad(0, 0, A.shape[1], A.shape[0])
print('RESULT %s every control, the GR bar, hold marker and readout show what their values call for (%d wrong: %s)' % ('PASS' if not bad else 'FAIL', len(bad), bad))
print('RESULT %s screenshot vs face_preview.py: mean |diff| %.2f / 255 (want < 2.0)' % ('PASS' if whole < 2.0 else 'FAIL', whole))
print('RESULT %s level history: mean |diff| %.2f / 255 (want < 1.0)' % ('PASS' if hist < 1.0 else 'FAIL', hist))
sys.exit(0 if not bad and whole < 2.0 and hist < 1.0 else 1)
