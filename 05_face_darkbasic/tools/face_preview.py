"""Draws one frame of the window from a shared memory snapshot.
usage: face_preview.py <kit> <chimera_layout.dba> <snapshot.bin> <out.png> [parameter id for the tooltip]"""
import re, struct, sys
from fractions import Fraction
from PIL import Image

MINUS, DOT = chr(150), chr(183)


def load_layout(layout):
    """the layout file's assignments (1x branch): scalars V, arrays A"""
    txt = open(layout, encoding='latin-1').read()
    one = txt.split('   ELSE')[0]                   # --both layouts: keep the k = 1 branch
    common = txt.split('   ENDIF')[1]
    V, A = {}, {}
    for st in re.split(r'\s*:\s*|\r?\n', one + '\n' + common):
        m = re.match(r'\s*([A-Za-z_]\w*[$#]?)\s*\(\s*(\d+)\s*\)\s*=\s*(.+)$', st)
        if m:
            A.setdefault(m.group(1), {})[int(m.group(2))] = m.group(3).strip().strip('"'); continue
        m = re.match(r'\s*([A-Za-z_]\w*[$#]?)\s*=\s*(.+)$', st)
        if m: V[m.group(1)] = m.group(2).strip().strip('"')
    num = lambda s: float(s) if '.' in s else int(s)
    v = {k: (num(x) if re.match(r'^-?[\d.]+$', x) else x) for k, x in V.items()}
    arr = {k: {i: (num(x) if re.match(r'^-?[\d.]+$', x) else x) for i, x in d.items()} for k, d in A.items()}
    return v, arr


# ---- the Face's number formatting (CHIMERA_gui.dba: TenthsExact, Tenths, Fmt0$, Fmt1$, TipText$)
def tenths_exact(x):
    """tenths of |x| on the exact (float32) value, exact ties up"""
    t = Fraction(abs(x)) * 10
    n = int(t)
    return n + 1 if t - n >= Fraction(1, 2) else n


def tenths(x):
    return tenths_exact(x)


def tstr(n):
    return f'{n // 10}.{n % 10}'


def fmt0(x):
    n = (tenths(x) + 5) // 10
    return (MINUS if x < 0 and n > 0 else '') + str(n)


def fmt1(x):
    return tstr(tenths(x))


def signed_fmt1(x):
    n = tenths(x)
    return (MINUS if x < 0 and n > 0 else '') + tstr(n)


def tip_text(pid, val):
    if pid == 0:
        n = tenths(val)
        return f'{(n + 5) // 10}% {DOT} +{fmt1(18.0 * (n / 1000.0) ** 1.35)} dB'
    if pid == 1:
        return signed_fmt1(val) + ' dBTP'
    if pid == 3:
        n = tenths(val)
        ms = 0
        if n > 0:
            ms, r = divmod(60000, n)
            if r * 2 > n or (r * 2 == n and ms % 2 == 1):
                ms += 1
        return f'{(n + 5) // 10} Hz {DOT} {ms} ms'
    if pid == 5:
        return fmt1(val) + ' ms'
    if pid == 7:
        r = int(val + 0.5)
        if r - val == 0.5 and r % 2 == 1: r -= 1
        return {0: f'1200 RPM {DOT} 20 Hz', 2: f'7200 RPM {DOT} 120 Hz'}.get(r, f'3600 RPM {DOT} 60 Hz')
    if pid == 8:
        return 'BYPASS On' if val >= 0.5 else 'BYPASS Off'
    if pid == 9:
        return 'DELTA On' if val >= 0.5 else 'DELTA Off'
    return fmt0(val) + '%'


def render(kit, layout, S, tip_pid=-1):
    """one frame from the 8192-byte snapshot S; returns (RGB image, info dict)"""
    v, arr = load_layout(layout)
    path = lambda p: f'{kit}/' + p.replace('\\', '/').split('gui/', 1)[1]
    U = lambda o: struct.unpack_from('<I', S, o)[0]
    F = lambda o: struct.unpack_from('<f', S, o)[0]
    assert U(0) == 1380796483 and U(4) == 2, 'not a CHIMERA SHM ABI 2 snapshot'
    pval = [F(56 + 4 * i) for i in range(10)]

    img = Image.open(path(v['fileBg$'])).convert('RGBA')
    px = img.load()
    def box(x1, y1, x2, y2, c):              # DBPro BOX: right and bottom edges exclusive
        for yy in range(y1, y2):
            for xx in range(x1, x2):
                px[xx, yy] = c + (255,)
    def level_y(db, ph):
        if db <= -36.0: return ph             # below the floor or no data yet
        f = max(-db / 36.0, 0.0)
        return min(int(f * ph), ph - 1)

    # ---- DrawHistory()
    w = U(388); x0, y0, x1, y1 = v['plotX0'], v['plotY0'], v['plotX1'], v['plotY1']
    pw, ph = x1 - x0, y1 - y0
    cIn, cInEdge, cOut, cOutEdge = (37, 36, 32), (98, 92, 79), (58, 55, 49), (213, 201, 176)
    cGr, cGrEdge = (94, 20, 24), (232, 11, 25)
    prevIn = prevOut = -1
    for c in range(pw):
        back = ((pw - 1 - c) * 512) // pw
        b = w - back
        if b < 0: b += 512
        yi = level_y(F(400 + 4 * b), ph); yo = level_y(F(2448 + 4 * b), ph)
        yg = min(int(F(4496 + 4 * b) / 36.0 * ph), ph)
        x = x0 + c
        if yi < ph: box(x, y0 + yi, x + 1, y1 + 1, cIn)
        if yo < ph: box(x, y0 + yo, x + 1, y1 + 1, cOut)
        if yg > 0:
            box(x, y0, x + 1, y0 + yg, cGr); box(x, y0 + yg, x + 1, y0 + yg + 1, cGrEdge)
        if yi < ph:
            if prevIn < 0 or prevIn >= ph: prevIn = yi
            a, z = min(prevIn, yi), max(prevIn, yi)
            box(x, y0 + a, x + 1, y0 + z + 1, cInEdge)
        if yo < ph:
            if prevOut < 0 or prevOut >= ph: prevOut = yo
            a, z = min(prevOut, yo), max(prevOut, yo)
            box(x, y0 + a, x + 1, y0 + z + 1, cOutEdge)
        prevIn, prevOut = yi, yo
    yc = min(level_y(pval[1], ph), ph - 1)
    for x in range(x0, x1 - 3 + 1, 6):
        box(x, y0 + yc, x + 3, y0 + yc + 1, (233, 10, 24))

    # ---- sprites, in priority order
    def cell(sheet, across, down, frame):
        im = Image.open(sheet).convert('RGBA')
        cw, ch = im.width // across, im.height // down
        i = frame - 1
        return im.crop(((i % across) * cw, (i // across) * ch, (i % across + 1) * cw, (i // across + 1) * ch))
    def sprite(im, x, y):
        img.alpha_composite(im, (int(x), int(y)))
    sprite(Image.open(path(v['fileGlass$'])).convert('RGBA'), v['glassX'], v['glassY'])
    TH = [arr['grThresh#'][k] for k in range(1, 65)]
    segs = lambda g: max([k for k in range(1, 65) if g > TH[k - 1]], default=0)
    g = F(380); sprite(cell(path(v['fileGrSheet$']), 65, 1, segs(g) + 1), v['grX'], v['grY0'])
    hs = segs(F(384))
    if hs > 0: sprite(Image.open(path(v['fileGrHold$'])).convert('RGBA'), v['grX'], v['grY0'] + (hs - 1) * v['grPitch'])
    frames = []
    for i in range(10):
        t, val = arr['ctlType'][i], pval[i]
        if t == 1:
            f = 1 + int(127.0 * (val - arr['ctlMin#'][i]) / (arr['ctlMax#'][i] - arr['ctlMin#'][i]) + 0.5)
            f = min(max(f, 1), 128)
        elif t == 2: f = min(max(1 + int(val + 0.5), 1), 3)
        else: f = 2 if val >= 0.5 else 1
        frames.append(f)
        sprite(cell(path(arr['ctlSheet$'][i]), arr['ctlAcross'][i], arr['ctlDown'][i], f), arr['ctlSx'][i], arr['ctlSy'][i])
    GF = arr['glyphFrame']
    def glyphs(text, x, y):
        for k, ch in enumerate(text):
            sprite(cell(path(v['fileGlyphs$']), v['glyphCols'], v['glyphRows'], GF.get(ord(ch), 1)), x + k * v['glyphW'], y)
    n = tenths_exact(g)
    t = '0.0 dB' if g <= 0.0 or n == 0 else MINUS + tstr(n) + ' dB'
    glyphs(t, v['rdRightX'] - len(t) * v['glyphW'], v['rdTopY'])
    if tip_pid >= 0:
        tt = tip_text(tip_pid, pval[tip_pid])[:24]
        n = len(tt); bw = n * v['glyphW'] + 2 * (v['tipPad'] + v['tipCap'])
        ny = arr['ctlCy'][tip_pid] - arr['ctlHitR'][tip_pid] - 4
        by = ny - v['tipNotchH'] - v['tipH']; bx = arr['ctlCx'][tip_pid] - bw // 2
        bx = max(bx, 2); bx = min(bx, v['winW'] - 2 - bw)
        sprite(Image.open(path(v['fileTipL$'])).convert('RGBA'), bx, by)
        sprite(Image.open(path(v['fileTipM$'])).convert('RGBA').resize((bw - 2 * v['tipCap'], v['tipH'])), bx + v['tipCap'], by)
        sprite(Image.open(path(v['fileTipR$'])).convert('RGBA'), bx + bw - v['tipCap'], by)
        sprite(Image.open(path(v['fileTipN$'])).convert('RGBA'), arr['ctlCx'][tip_pid] - v['tipNotchW'] // 2, by + v['tipH'])
        glyphs(tt, bx + v['tipCap'] + v['tipPad'], by + (v['tipH'] - v['glyphH']) // 2)
    info = dict(gr=g, segs=segs(g), hold=F(384), hist_write=w, params=pval, frames=frames, readout=t)
    return img.convert('RGB'), info


if __name__ == '__main__':
    kit, layout, snap, out = sys.argv[1:5]
    tip_pid = int(sys.argv[5]) if len(sys.argv) > 5 else -1
    im, info = render(kit, layout, open(snap, 'rb').read(), tip_pid)
    im.save(out)
    print(f'wrote {out}: GR now {info["gr"]:.2f} dB ({info["segs"]} segments), hold {info["hold"]:.2f} dB, '
          f'hist_write {info["hist_write"]}, params ' + ', '.join(f'{x:.2f}' for x in info['params']))
