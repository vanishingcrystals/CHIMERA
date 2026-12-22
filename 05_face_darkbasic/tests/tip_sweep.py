"""Compares the tooltip text with the plugin's own parameter text over many values.
  gen     <dir>                       write the test values
  dba     <CHIMERA_gui.dba> <dir>     write a DarkBASIC program with the tooltip functions
  fbref   <chimera.bas> <dir>         write a FreeBASIC program with param_text
  compare <dir> <chimera_layout.dba>  compare the results"""
import re, struct, sys, random, os
from fractions import Fraction

PARAMS = [  # pid, name, min, max
    (0, 'INPUT', 0.0, 100.0), (1, 'CEILING', -3.0, 0.0), (2, 'TWIN', 0.0, 100.0),
    (3, 'INERTIA', 30.0, 90.0), (4, 'MELT', 0.0, 100.0), (5, 'SEEK', 0.5, 5.0),
    (6, 'LINK', 0.0, 100.0), (7, 'RPM', 0.0, 2.0), (8, 'BYPASS', 0.0, 1.0), (9, 'DELTA', 0.0, 1.0)]


def f32(x):
    return struct.unpack('<f', struct.pack('<f', x))[0]


def f32_next(x, k):
    """the float32 k steps above (k > 0) or below x"""
    b = struct.unpack('<I', struct.pack('<f', x))[0]
    if x == 0.0:
        return f32(k * 1.4e-45) if k > 0 else -f32(-k * 1.4e-45)
    if x > 0:
        b += k
    else:
        b -= k
    return struct.unpack('<f', struct.pack('<I', b & 0xFFFFFFFF))[0]


# ------------------------------------------------------------------ the host side (Spine)
def fmt1(v):
    """the Spine's fmt1: one decimal, exact binary value, ties away from zero, no "-0.0" """
    n = int(Fraction(abs(v)) * 10 + Fraction(1, 2))
    s = '%d.%d' % (n // 10, n % 10)
    return '-' + s if v < 0 and n > 0 else s


def clng(x):
    """FreeBASIC CLng: nearest, ties to even (the FPU's default rounding)"""
    return int(round(x))


def host_param_text(i, v):
    """chimera.bas param_text(i, v) for v already inside the range (dot = U+00B7)"""
    dot = ' · '
    if i == 0:
        vq = float(fmt1(v))
        d = 18.0 * (vq / 100.0) ** 1.35
        return fmt1(v) + '%' + dot + '+' + fmt1(d) + ' dB'
    if i == 1:
        return fmt1(v) + ' dBTP'
    if i == 3:
        hz = float(fmt1(v))
        if hz < 1.0:
            hz = 1.0
        return fmt1(v) + ' Hz' + dot + '~' + str(clng(6000.0 / hz)) + ' ms'
    if i == 5:
        return fmt1(v) + ' ms'
    if i == 7:
        r = clng(v)
        if r == 0:
            return '1200 RPM' + dot + '20 Hz'
        if r == 2:
            return '7200 RPM' + dot + '120 Hz'
        return '3600 RPM' + dot + '60 Hz'
    if i in (8, 9):
        return 'On' if v >= 0.5 else 'Off'
    return fmt1(v) + '%'


# ------------------------------------------------------------------ gen
def gen(d):
    rng = random.Random(20261026)
    recs = []
    for pid, name, lo, hi in PARAMS:
        vals = set()
        if pid >= 7:
            for v in (0.0, 0.25, 0.49, 0.5, 0.51, 0.75, 1.0, 1.25, 1.49, 1.5, 1.51, 1.75, 2.0):
                if v <= hi:
                    vals.add(f32(v))
        else:
            step = 0.001 if hi - lo <= 10 else 0.01
            k = 0
            while True:
                v = lo + k * step
                if v > hi + 1e-9:
                    break
                vals.add(f32(v))
                k += 1
            # every tie of the one-decimal display (x.x5), and of the whole-number display (x.5),
            # with the float32 values just around it
            for scale, off in ((0.1, 0.05), (1.0, 0.5)):
                t = 0
                while True:
                    c = round(lo + off + t * scale, 6)
                    if c > hi:
                        break
                    for kk in range(-3, 4):
                        vals.add(f32_next(f32(c), kk) if kk else f32(c))
                    t += 1
            # around 0.1
            for kk in range(-4, 5):
                vals.add(f32_next(f32(0.1), kk) if kk else f32(0.1))
                vals.add(-(f32_next(f32(0.1), kk) if kk else f32(0.1)))
            for _ in range(4000):
                vals.add(f32(rng.uniform(lo, hi)))
        for v in sorted(vals):
            if lo <= v <= hi:
                recs.append((pid, v))
    with open(os.path.join(d, 'sweep_face.bin'), 'wb') as f:
        f.write(struct.pack('<i', len(recs)))
        for pid, v in recs:
            f.write(struct.pack('<if', pid, v))
    print('sweep: %d values' % len(recs))


# ------------------------------------------------------------------ dba: the Face's functions, verbatim
FACE_FUNCS = ['TipText$', 'TenthsExact', 'Tenths', 'TenthsStr$', 'Fmt0$', 'Fmt1$', 'SignedFmt1$']


def extract_dba_functions(src, names):
    lines = src.splitlines()
    out = []
    for name in names:
        pat = re.compile(r'^FUNCTION\s+' + re.escape(name) + r'\s*\(', re.I)
        start = next((k for k, l in enumerate(lines) if pat.match(l)), None)
        if start is None:
            sys.exit('dba: FUNCTION %s not found' % name)
        # take the REM block right above it too
        s = start
        while s > 0 and lines[s - 1].startswith('REM'):
            s -= 1
        e = next(k for k in range(start, len(lines)) if lines[k].startswith('ENDFUNCTION'))
        out.append('\n'.join(lines[s:e + 1]))
    return '\n\n'.join(out)


def dba(face_src, d):
    src = open(face_src, encoding='ascii').read()
    body = extract_dba_functions(src, FACE_FUNCS)
    prog = r'''REM tip_sweep.dba -- GENERATED by tests\tip_sweep.py from CHIMERA_gui.dba: the Face's tooltip
REM formatting functions, copied verbatim, run over sweep_face.bin -> face_out.txt.
REM usage: run tip_sweep.exe with the folder holding sweep_face.bin as working directory (relative
REM names: this DBPro's file commands silently fail on long absolute paths, measured)
HIDE WINDOW
SYNC ON : SYNC RATE 0
GLOBAL CH_DOT$ : GLOBAL CH_MINUS$
CH_DOT$ = CHR$(183) : CH_MINUS$ = CHR$(150)
DIM pVal#(9)
REM memblock 2: the 4-byte scratch TenthsExact uses (as in the Face)
MAKE MEMBLOCK 2, 4
OPEN TO READ 1, "sweep_face.bin"
MAKE MEMBLOCK FROM FILE 5, 1
CLOSE FILE 1
n = MEMBLOCK DWORD(5, 0)
MAKE MEMBLOCK 6, n * 40 + 16
o = 0
for k = 0 to n - 1
   pid = MEMBLOCK DWORD(5, 4 + 8 * k)
   pVal#(pid) = MEMBLOCK FLOAT(5, 8 + 8 * k)
   t$ = TipText$(pid)
   for i = 1 to LEN(t$)
      a = ASC(MID$(t$, i))
      IF a < 0 THEN a = a + 256
      WRITE MEMBLOCK BYTE 6, o, a
      o = o + 1
   next i
   WRITE MEMBLOCK BYTE 6, o, 10
   o = o + 1
next k
IF FILE EXIST("face_out.txt") = 1 THEN DELETE FILE "face_out.txt"
OPEN TO WRITE 2, "face_out.txt"
MAKE FILE FROM MEMBLOCK 2, 6
CLOSE FILE 2
END

REM ======================================== copied verbatim from CHIMERA_gui.dba
''' + body + '\n'
    out = os.path.join(d, 'tip_sweep.dba')
    with open(out, 'w', newline='\r\n', encoding='ascii') as f:
        f.write(prog)
    print('wrote', out, '(%s)' % ', '.join(FACE_FUNCS))


# ------------------------------------------------------------------ fbref: the Spine's own code
def fbref(spine_src, d):
    src = open(spine_src, encoding='latin-1').read().splitlines()
    def grab(name):
        s = next(k for k, l in enumerate(src) if re.match(r'^Function\s+' + name + r'\s*\(', l))
        e = next(k for k in range(s, len(src)) if src[k].startswith('End Function'))
        return '\n'.join(src[s:e + 1])
    with open(os.path.join(d, 'param_text_extract.bi'), 'w', encoding='latin-1', newline='\n') as f:
        f.write(grab('fmt1') + '\n\n' + grab('param_text') + '\n')
    with open(os.path.join(d, 'host_ref.bas'), 'w', encoding='ascii', newline='\n') as f:
        f.write("""'' host_ref.bas - GENERATED by tests/tip_sweep.py: the Spine's fmt1 / param_text (extracted
'' verbatim from chimera.bas) over sweep_face.bin; the float32 value is widened to Double exactly.
'' usage: host_ref <sweep_face.bin> <out.txt>
Enum
    P_INPUT = 0, P_CEILING, P_TWIN, P_INERTIA, P_MELT, P_SEEK, P_LINK, P_RPM, P_BYPASS, P_DELTA
End Enum
#include "string.bi"
#include "param_text_extract.bi"
Dim As Long n, pid
Dim As Single v
Open Command(1) For Binary Access Read As #1
Get #1, , n
Open Command(2) For Output As #2
For k As Long = 1 To n
    Get #1, , pid
    Get #1, , v
    Print #2, param_text(pid, CDbl(v))
Next
Close
""")
    print('wrote host_ref.bas + param_text_extract.bi in', d)


# ------------------------------------------------------------------ compare
def read_sweep(d):
    b = open(os.path.join(d, 'sweep_face.bin'), 'rb').read()
    n = struct.unpack_from('<i', b, 0)[0]
    return [struct.unpack_from('<if', b, 4 + 8 * k) for k in range(n)]


def glyph_map(layout):
    t = open(layout, encoding='latin-1').read()
    return {int(a): int(b) for a, b in re.findall(r'glyphFrame\((\d+)\)\s*=\s*(\d+)', t)}


def num_tenths(s):
    """'12.3' / '-0.5' -> tenths as int"""
    neg = s.startswith('-')
    a, b = s.lstrip('-').split('.')
    n = int(a) * 10 + int(b)
    return -n if neg else n


def compare(d, layout):
    recs = read_sweep(d)
    face = open(os.path.join(d, 'face_out.txt'), 'rb').read().rstrip(b'\x00').split(b'\n')
    if face and face[-1] == b'':
        face = face[:-1]
    if len(face) != len(recs):
        sys.exit('face_out.txt has %d lines for %d values' % (len(face), len(recs)))
    gm = glyph_map(layout)
    bad_glyph = set()
    stats = {}
    fails = []
    fbpath = os.path.join(d, 'host_fb.txt')
    fb = open(fbpath, encoding='utf-8').read().splitlines() if os.path.exists(fbpath) else None
    model_bad = []
    for k, ((pid, v), fl) in enumerate(zip(recs, face)):
        h = host_param_text(pid, v)
        if fb is not None and fb[k] != h:
            model_bad.append((pid, repr(v), fb[k], h))
        for c in fl:
            if c != 32 and gm.get(c, 1) == 1:
                bad_glyph.add(c)
        f = fl.decode('latin-1').replace('\x96', '-').replace('\xb7', '·')
        ok = True
        why = ''
        if pid == 0:
            m = re.fullmatch(r'(\d+)% · \+(\d+\.\d) dB', f)
            mh = re.fullmatch(r'(\d+\.\d)% · \+(\d+\.\d) dB', h)
            ok = bool(m and mh) and int(m.group(1)) == (num_tenths(mh.group(1)) + 5) // 10 and m.group(2) == mh.group(2)
        elif pid == 1:
            m = re.fullmatch(r'(-?\d+\.\d) dBTP', f)
            mh = re.fullmatch(r'(-?\d+\.\d) dBTP', h)
            ok = bool(m and mh) and m.group(1) == mh.group(1)
        elif pid == 3:
            m = re.fullmatch(r'(\d+) Hz · (\d+) ms', f)
            mh = re.fullmatch(r'(\d+\.\d) Hz · ~(\d+) ms', h)
            ok = bool(m and mh) and int(m.group(1)) == (num_tenths(mh.group(1)) + 5) // 10 and m.group(2) == mh.group(2)
        elif pid == 5:
            ok = f == h
        elif pid in (2, 4, 6):
            m = re.fullmatch(r'(\d+)%', f)
            mh = re.fullmatch(r'(\d+\.\d)%', h)
            ok = bool(m and mh) and int(m.group(1)) == (num_tenths(mh.group(1)) + 5) // 10
        elif pid == 7:
            ok = f == h
        else:
            ok = f == ('BYPASS ' if pid == 8 else 'DELTA ') + h
        st = stats.setdefault(pid, [0, 0])
        st[0] += 1
        if not ok:
            st[1] += 1
            fails.append((pid, v, f, h))
    print('%-8s %8s %8s' % ('param', 'values', 'disagree'))
    for pid, name, lo, hi in PARAMS:
        if pid in stats:
            print('%-8s %8d %8d' % (name, stats[pid][0], stats[pid][1]))
    for pid, v, f, h in fails[:25]:
        print('  DISAGREE %s %r (float32 %.9g): Face %r  host %r' % (PARAMS[pid][1], v, v, f, h))
    if fb is not None:
        print('Python param_text model vs the Spine\'s FreeBASIC param_text: %d of %d differ' % (len(model_bad), len(recs)))
        for x in model_bad[:10]:
            print('  MODEL', x)
    print('characters without a glyph in the atlas:', sorted(bad_glyph) or 'none')
    total = sum(s[1] for s in stats.values())
    print('RESULT %s tooltip sweep: %d values, %d disagreements with the host display' % ('PASS' if total == 0 else 'FAIL', len(recs), total))
    print('RESULT %s every tooltip character has a glyph' % ('PASS' if not bad_glyph else 'FAIL'))
    if fb is not None:
        print('RESULT %s Python host model = FreeBASIC param_text on every value' % ('PASS' if not model_bad else 'FAIL'))
    return 0 if total == 0 and not bad_glyph and (fb is None or not model_bad) else 1


if __name__ == '__main__':
    cmd = sys.argv[1] if len(sys.argv) > 1 else ''
    if cmd == 'gen':
        gen(sys.argv[2])
    elif cmd == 'dba':
        dba(sys.argv[2], sys.argv[3])
    elif cmd == 'fbref':
        fbref(sys.argv[2], sys.argv[3])
    elif cmd == 'compare':
        sys.exit(compare(sys.argv[2], sys.argv[3]))
    else:
        sys.exit(__doc__)
