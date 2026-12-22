"""CHIMERA GUI build: POV-Ray renders + silkscreen → DarkBASIC-ready layers, sheets,
manifest, and assembled demo images.

    python3 src/python/build.py            (after src/pov/render_*.sh and julia scripts)
"""
import json, math, os, shutil
import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont
import geom
import silkscreen as ss

ROOT = geom.ROOT; SPEC = geom.SPEC; L = geom.layout()
BUILD = os.path.join(ROOT, "build"); POV = os.path.join(BUILD, "pov")
OUT = os.path.join(ROOT, "out", "CHIMERA_GUI_v1.2")
P = {k: np.array(v, np.float32) for k, v in SPEC["palette"].items() if not k.startswith("_")}
SC = json.load(open(os.path.join(BUILD, "scales.json")))
DEMO = json.load(open(os.path.join(BUILD, "demo_signal.json")))
SEGMENTS = 64                                     # GR bar: 192 px @1x / 3 px pitch

# ---------------------------------------------------------------- colour helpers
def s2l(a):
    a = np.asarray(a, np.float32) / 255.0
    return np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)

def l2s(a):
    a = np.clip(a, 0, 1)
    return (np.where(a <= 0.0031308, a * 12.92, 1.055 * a ** (1 / 2.4) - 0.055) * 255.0)

def lum(lin):
    return lin[..., 0] * 0.2126 + lin[..., 1] * 0.7152 + lin[..., 2] * 0.0722

def resize_f(arr, size):
    """Resize a float HxW or HxWxC array (linear light) with Lanczos."""
    if arr.ndim == 2:
        return np.asarray(Image.fromarray(arr.astype(np.float32), "F").resize(size, Image.LANCZOS))
    return np.stack([resize_f(arr[..., c], size) for c in range(arr.shape[2])], -1)

def rgba_down(im, size):
    """Premultiplied downsample - avoids dark fringes on anti-aliased sprite edges."""
    return im.convert("RGBa").resize(size, Image.LANCZOS, reducing_gap=3.0).convert("RGBA")

def over(dst, src_rgb, a):
    """Alpha-over in sRGB (ink on surfaces). dst HxWx3 float 0..255, a HxW 0..1."""
    a = a[..., None]
    return dst * (1 - a) + src_rgb * a

def save(img, rel):
    path = os.path.join(OUT, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    if isinstance(img, np.ndarray):
        img = Image.fromarray(np.clip(img + 0.5, 0, 255).astype(np.uint8))
    img.save(path, optimize=True)
    return path

# ---------------------------------------------------------------- sprites from renders
def knob_frames(kind):
    d = os.path.join(POV, f"knob_{kind}")
    return [Image.open(os.path.join(d, f"f{f:03d}.png")).convert("RGBA") for f in range(1, SPEC["knob_frames"] + 1)]

def control_frames(name, n):
    frs = [Image.open(os.path.join(POV, "controls", f"{name}_{i}.png")).convert("RGBA") for i in range(1, n + 1)]
    if name in ("delta", "bypass"):
        frs[1] = lamp_halo(frs[1], P["phosphor"] * (1.0, 0.96, 0.86) if name == "delta" else P["cherry"] * 1.2)
    return frs

def lamp_halo(fr, colour):
    """A latched lens throws a little light past its bezel. Kept inside the sprite margin."""
    w = fr.width; k = w / (58 / geom.PPM1)                   # px per mm in this render
    m = Image.new("L", fr.size, 0)
    r = 6.0 * k
    ImageDraw.Draw(m).rectangle([w / 2 - r, w / 2 - r, w / 2 + r, w / 2 + r], fill=255)
    m = m.filter(ImageFilter.GaussianBlur(3.2 * k))
    halo = Image.new("RGBA", fr.size, tuple(int(min(255, c)) for c in colour) + (0,))
    halo.putalpha(m.point(lambda a: int(a * 0.42)))
    halo.alpha_composite(fr)
    return halo

def sheet(frames, cols, cell):
    rows = math.ceil(len(frames) / cols)
    sh = Image.new("RGBA", (cols * cell, rows * cell), (0, 0, 0, 0))
    for i, fr in enumerate(frames):
        sh.paste(rgba_down(fr, (cell, cell)), ((i % cols) * cell, (i // cols) * cell))
    return sh, rows

# ---------------------------------------------------------------- the faceplate
def lightmap(scale):
    beauty = s2l(np.asarray(Image.open(os.path.join(POV, "panel_beauty.png")).convert("RGB")))
    mask = s2l(np.asarray(Image.open(os.path.join(POV, "panel_mask.png")).convert("L")))
    if scale == 1:
        beauty = resize_f(beauty, (geom.W1, geom.H1)); mask = resize_f(mask, (geom.W1, geom.H1))
    k = scale * geom.PPM1
    # reference: a flat, unshadowed, unprinted patch left of the INPUT scale
    ref = lum(beauty)[int(97 * k):int(106 * k), int(22 * k):int(45 * k)]
    L0 = float(np.median(ref))
    return beauty, np.clip(mask, 0, 1), L0

def shadow_ratio(kind, scale):
    A = lum(s2l(np.asarray(Image.open(os.path.join(POV, f"knob_{kind}_shadow_m1.png")).convert("RGB"))))
    B = lum(s2l(np.asarray(Image.open(os.path.join(POV, f"knob_{kind}_shadow_m2.png")).convert("RGB"))))
    S = 1 - 0.85 * (1 - np.clip(A / np.maximum(B, 1e-6), 0, 1))   # fill light in the room lifts the shadow a little
    if scale == 1:
        S = resize_f(S, (S.shape[1] // 2, S.shape[0] // 2))
    return S

def stamp_multiply(base_lin, S, cx, cy):
    h, w = S.shape
    x0, y0 = int(round(cx - w / 2)), int(round(cy - h / 2))
    H, W = base_lin.shape[:2]
    xa, ya, xb, yb = max(0, x0), max(0, y0), min(W, x0 + w), min(H, y0 + h)
    base_lin[ya:yb, xa:xb] *= S[ya - y0:yb - y0, xa - x0:xb - x0, None]

def soft_shadow(alpha, scale, height_mm, strength, blur_mm):
    """Cheap cast shadow for short parts (toggle base, buttons) along the key-light direction."""
    k = scale * geom.PPM1
    dx, dy = 0.628 * 1.33 * height_mm * k, 0.778 * 1.33 * height_mm * k
    a = Image.fromarray((alpha * 255).astype(np.uint8))
    pad = int(height_mm * k * 2 + blur_mm * k * 4)
    big = Image.new("L", (a.width + 2 * pad, a.height + 2 * pad), 0)
    big.paste(a, (pad + int(round(dx)), pad + int(round(dy))))
    big = big.filter(ImageFilter.GaussianBlur(blur_mm * k))
    return 1 - strength * np.asarray(big, np.float32) / 255, pad

def mottle(shape, seed):
    """Powder-coat unevenness: ±1 % luminance, very low frequency."""
    rng = np.random.default_rng(seed)
    small = rng.normal(0, 1, (max(2, shape[0] // 90), max(2, shape[1] // 90))).astype(np.float32)
    big = np.asarray(Image.fromarray(small, "F").resize((shape[1], shape[0]), Image.BICUBIC))
    return 1 + 0.010 * big / (np.abs(big).max() + 1e-6)

def gr_bar_images(scale):
    g = [v * scale for v in L["display"]["gr_bar"]]
    w, h = g[2] - g[0], g[3] - g[1]
    pitch = h // SEGMENTS; lit = pitch - max(1, scale)
    on = np.zeros((h, w, 4), np.float32); off = np.zeros((h, w, 4), np.float32)
    xs = np.linspace(-1, 1, w)
    core = 1 - 0.35 * xs ** 2                         # brighter along the centre line
    for i in range(SEGMENTS):
        y0 = i * pitch
        on[y0:y0 + lit, :, 0] = 210 + 40 * core
        on[y0:y0 + lit, :, 1] = 24 + 40 * core ** 4
        on[y0:y0 + lit, :, 2] = 30 + 36 * core ** 4
        on[y0:y0 + lit, :, 3] = 255
        on[y0, :, :3] = np.minimum(255, on[y0, :, :3] + 22)        # top edge catches light
        off[y0:y0 + lit, :, :3] = (54, 27, 26)
        off[y0:y0 + lit, :, 3] = 255
    hold = np.zeros((lit, w, 4), np.float32)
    hold[..., :3] = P["phosphor"]; hold[..., 3] = 255
    return [Image.fromarray(a.astype(np.uint8), "RGBA") for a in (on, off, hold)], pitch, lit

def build_background(scale):
    beauty, mask, L0 = lightmap(scale)
    H, W = mask.shape
    ink = ss.render(scale)
    cov = {k: np.asarray(v, np.float32) / 255 for k, v in ink.items()}
    # albedo = beige powder coat + mottling + printed ink
    alb = np.zeros((H, W, 3), np.float32) + P["panel"]
    alb *= mottle((H, W), 7 + scale)[..., None]
    alb = over(alb, P["ink_soft"], cov["soft"] * 0.94)
    alb = over(alb, P["ink"], cov["ink"] * 0.97)
    alb = over(alb, P["cherry"], cov["cherry"] * 0.96)
    ratio = (lum(beauty) / L0)[..., None]
    bare_lin = mask[..., None] * (s2l(np.zeros_like(alb) + P["panel"] * mottle((H, W), 7 + scale)[..., None]) * ratio) \
               + (1 - mask[..., None]) * beauty
    lit = mask[..., None] * (s2l(alb) * ratio) + (1 - mask[..., None]) * beauty
    # cast shadows: knobs (true POV-Ray ratio), short parts (approximate)
    for kind in ("hero", "small"):
        S = shadow_ratio(kind, scale)
        for n, c in L["controls"].items():
            if c["type"] == "knob" and c["kind"] == kind:
                for arr in (lit, bare_lin):
                    stamp_multiply(arr, S, c["c1"][0] * scale, c["c1"][1] * scale)
    for n, c in L["controls"].items():
        if c["type"] in ("toggle", "button"):
            fr = control_frames("rpm", 2)[1] if c["type"] == "toggle" else control_frames(n.lower(), 2)[0]
            fr = rgba_down(fr, (c["frame1"] * scale, c["frame1"] * scale))
            a = np.asarray(fr, np.float32)[..., 3] / 255
            Sh, pad = soft_shadow(a, scale, 2.6 if c["type"] == "button" else 2.2, 0.50, 0.55)
            for arr in (lit, bare_lin):
                stamp_multiply(arr, Sh, c["c1"][0] * scale, c["c1"][1] * scale)
    bg = l2s(lit); bare = l2s(bare_lin)
    # ---- display: flat glass floor, graticule, unlit GR segments, bezel legends ----
    D = {k: [v * scale for v in r] for k, r in L["display"].items()}
    for key in ("screen", "gr_win"):
        x0, y0, x1, y1 = D[key]
        yy = np.linspace(0, 1, y1 - y0)[:, None, None]
        glass = P["glass"] * (1.0 + 0.05 * (1 - yy))      # faintly lifted toward the top
        bg[y0:y1, x0:x1] = glass; bare[y0:y1, x0:x1] = glass
    bg = over(bg, P["phosphor_dim"], cov["grat"] * 0.62)
    bg = over(bg, P["phosphor_dim"], cov["grat_lab"] * 0.95)
    bg = over(bg, P["phosphor"] * 0.92, cov["bezel_ink"] * 0.85)
    bg = over(bg, P["phosphor_dim"], cov["key_in"])
    bg = over(bg, P["phosphor"], cov["key_out"])
    bg = over(bg, P["cherry"], cov["key_gr"])
    bg = over(bg, P["ink"] * 1.0, cov["etch"] * 0.80)
    (on, off, hold), pitch, seg_lit = gr_bar_images(scale)
    gx, gy = D["gr_bar"][0], D["gr_bar"][1]
    offa = np.asarray(off, np.float32)
    bg[gy:gy + offa.shape[0], gx:gx + offa.shape[1]] = over(
        bg[gy:gy + offa.shape[0], gx:gx + offa.shape[1]], offa[..., :3], offa[..., 3] / 255)
    # legends-only layer (unlit), for anyone re-skinning
    leg = np.zeros((H, W, 4), np.float32)
    for k, col in (("soft", "ink_soft"), ("ink", "ink"), ("cherry", "cherry")):
        a = cov[k]; leg[..., :3] = leg[..., :3] * (1 - a[..., None]) + P[col] * a[..., None]
        leg[..., 3] = np.maximum(leg[..., 3], a * 255)
    return bg, bare, leg, (on, off, hold), pitch, seg_lit

def glass_overlay(scale):
    """Drawn AFTER the live visualizer: recess shadow from the upper-left walls,
    a lit lower-right lip, and a faint sheen. Covers the bezel rectangle."""
    D = {k: [v * scale for v in r] for k, r in L["display"].items()}
    bx0, by0, bx1, by1 = D["bezel"]
    ov = np.zeros((by1 - by0, bx1 - bx0, 4), np.float32)
    k = scale * geom.PPM1
    for key in ("screen", "gr_win"):
        x0, y0, x1, y1 = [v - o for v, o in zip(D[key], (bx0, by0, bx0, by0))]
        w, h = x1 - x0, y1 - y0
        X, Y = np.meshgrid(np.arange(w) + 0.5, np.arange(h) + 0.5)
        sh = np.maximum(np.exp(-Y / (2.0 * k)) * 0.62, np.exp(-X / (1.6 * k)) * 0.48)  # top & left walls
        sheen = 0.055 * np.clip(1 - (X / w * 0.9 + Y / h * 1.4), 0, 1) ** 2            # upper-left glow
        reg = ov[y0:y1, x0:x1]
        reg[..., :3] = 0; reg[..., 3] = sh * 255
        # composite sheen (white) over shadow (black) in premultiplied form
        a_s, a_h = sh, sheen
        a = a_h + a_s * (1 - a_h)
        reg[..., :3] = (255 * a_h)[..., None] / np.maximum(a, 1e-6)[..., None]
        reg[..., 3] = a * 255
        lip = max(1, scale)                                                             # lit lower-right lip
        reg[h - lip:h, :, :3] = 255; reg[h - lip:h, :, 3] = 60
        reg[:, w - lip:w, :3] = 255; reg[:, w - lip:w, 3] = 46
    return Image.fromarray(ov.clip(0, 255).astype(np.uint8), "RGBA")

# ---------------------------------------------------------------- tooltip + glyphs
GLYPHS = "".join(chr(c) for c in range(32, 127)) + "·−×"
def glyph_atlas(scale, colour):
    size = 10 * scale                                  # IBM Plex Mono: advance = 0.6 em → 6 px @1x
    f = ImageFont.truetype(os.path.join(ROOT, "fonts", SPEC["fonts"]["mono"]), size)
    adv = int(round(f.getlength("0")))
    assert abs(f.getlength("0") - adv) < 1e-3, "mono advance must be integral"
    cell_h = 14 * scale; base = 11 * scale
    cols = 16; rows = math.ceil(len(GLYPHS) / cols)
    im = Image.new("RGBA", (cols * adv, rows * cell_h), (0, 0, 0, 0))
    d = ImageDraw.Draw(im)
    for i, ch in enumerate(GLYPHS):
        d.text(((i % cols) * adv, (i // cols) * cell_h + base), ch, font=f, fill=tuple(int(v) for v in colour) + (255,), anchor="ls")
    return im, {"chars": GLYPHS, "cols": cols, "cell_w": adv, "cell_h": cell_h, "baseline": base,
                "font": SPEC["fonts"]["mono"], "font_px": size}

def tooltip_parts(scale):
    h = 19 * scale; r = 3 * scale; cap = 6 * scale; notch = 5 * scale
    fill = tuple(int(v) for v in P["bezel"]) + (246,)
    edge = tuple(int(v) for v in (P["phosphor_dim"] * 0.9)) + (255,)
    def capimg(left):
        big = Image.new("RGBA", (cap * 4 * 2, h * 4), (0, 0, 0, 0)); d = ImageDraw.Draw(big)
        d.rounded_rectangle([0, 0, cap * 8 - 1, h * 4 - 1], radius=r * 4, fill=fill, outline=edge, width=scale * 4)
        big = big.resize((cap * 2, h), Image.LANCZOS)
        return big.crop((0, 0, cap, h)) if left else big.crop((cap, 0, cap * 2, h))
    mid = Image.new("RGBA", (1, h), fill); md = ImageDraw.Draw(mid)
    md.line([0, 0, 0, scale - 1], fill=edge); md.line([0, h - scale, 0, h - 1], fill=edge)
    nb = Image.new("RGBA", (notch * 2 * 4, notch * 4), (0, 0, 0, 0)); nd = ImageDraw.Draw(nb)
    nd.polygon([(0, 0), (notch * 8, 0), (notch * 4, notch * 4)], fill=fill)
    nd.line([(0, 0), (notch * 4, notch * 4), (notch * 8, 0)], fill=edge, width=scale * 4)
    nb = nb.resize((notch * 2, notch), Image.LANCZOS)
    return capimg(True), mid, capimg(False), nb, {"h": h, "cap_w": cap, "notch_w": notch * 2, "notch_h": notch,
                                                  "pad_text": 3 * scale}

def compose_tooltip(text, scale, atlas, ameta, parts):
    lcap, mid, rcap, notch, m = parts
    tw = len(text) * ameta["cell_w"]
    w = m["cap_w"] * 2 + tw + 2 * m["pad_text"] - 2 * m["cap_w"] + m["cap_w"] * 2
    w = tw + 2 * (m["pad_text"] + m["cap_w"])
    im = Image.new("RGBA", (w, m["h"] + m["notch_h"]), (0, 0, 0, 0))
    im.alpha_composite(lcap, (0, 0)); im.alpha_composite(rcap, (w - m["cap_w"], 0))
    im.alpha_composite(mid.resize((w - 2 * m["cap_w"], m["h"])), (m["cap_w"], 0))
    im.alpha_composite(notch, (w // 2 - m["notch_w"] // 2, m["h"] - scale))
    x = m["cap_w"] + m["pad_text"]; y = (m["h"] - ameta["cell_h"]) // 2 + scale
    for ch in text:
        i = ameta["chars"].index(ch)
        g = atlas.crop(((i % ameta["cols"]) * ameta["cell_w"], (i // ameta["cols"]) * ameta["cell_h"],
                        (i % ameta["cols"] + 1) * ameta["cell_w"], (i // ameta["cols"] + 1) * ameta["cell_h"]))
        im.alpha_composite(g, (x, y)); x += ameta["cell_w"]
    return im

# ---------------------------------------------------------------- values & tooltips
def input_db(pct):
    return 18 * (pct / 100) ** 1.35

VALUES = {   # name: (min, max, default, unit, formatter)
    "INPUT":   (0, 100, 0, "%",    lambda v: f"{v:.0f}% · +{input_db(v):.1f} dB"),
    "CEILING": (-3.0, 0.0, -1.0, "dBTP", lambda v: f"{v:.1f} dBTP".replace("-", "−")),
    "TWIN":    (0, 100, 30, "%",   lambda v: f"{v:.0f}%"),
    "MELT":    (0, 100, 25, "%",   lambda v: f"{v:.0f}%"),
    "INERTIA": (30, 90, 60, "Hz", lambda v: f"{v:.0f} Hz · {6000 / v:.0f} ms"),   # release tau = 6/f at zone a
    "SEEK":    (0.5, 5.0, 2.0, "ms", lambda v: f"{v:.1f} ms"),
    "LINK":    (0, 100, 100, "%",  lambda v: f"{v:.0f}%"),
}
def frame_for(name, value):
    lo, hi = VALUES[name][0], VALUES[name][1]
    v = (value - lo) / (hi - lo)
    return 1 + int(round(v * (SPEC["knob_frames"] - 1)))

# ---------------------------------------------------------------- visualizer (demo only)
def draw_visualizer(img, scale, demo, ceiling_db=-1.0):
    p = [v * scale for v in ss.plot_rect()]
    x0, y0, x1, y1 = p; w, h = x1 - x0, y1 - y0
    floor = -SPEC["display"]["screen_db_floor"]
    def ymap(db):
        return np.clip(-np.asarray(db) / floor, 0, 1) * h
    n = len(demo["in_db"]); idx = np.linspace(0, n - 1, w)
    def col(series):
        s = np.asarray(series); out = np.empty(w)
        edges = np.linspace(0, n, w + 1).astype(int)
        for i in range(w):
            seg = s[edges[i]:max(edges[i] + 1, edges[i + 1])]
            out[i] = seg.max()
        return out
    yin, yout, ygr = ymap(col(demo["in_db"])), ymap(col(demo["out_db"])), np.clip(col(demo["gr_db"]) / floor, 0, 1) * h
    region = img[y0:y1, x0:x1].astype(np.float32)
    Y = np.arange(h)[:, None] + 0.5
    a_in = np.clip(Y - yin[None, :], 0, 1) * 0.085
    in_edge = np.clip(1 - np.abs(Y - yin[None, :]) / (0.6 * scale), 0, 1) * 0.55
    a_out = np.clip(Y - yout[None, :], 0, 1) * 0.11
    edge = np.clip(1 - np.abs(Y - yout[None, :]) / (0.7 * scale), 0, 1) * 0.92
    a_gr = np.clip(ygr[None, :] - Y, 0, 1) * 0.34
    gr_edge = np.clip(1 - np.abs(Y - ygr[None, :]) / (0.75 * scale), 0, 1) * (ygr[None, :] > 0.6) * 0.95
    region = over(region, P["phosphor_dim"] * 1.25, a_in)
    region = over(region, P["phosphor_dim"] * 1.3, in_edge)
    region = over(region, P["phosphor"], a_out)
    region = over(region, P["phosphor"], edge)
    region = over(region, P["cherry"] * 1.15, a_gr)
    region = over(region, P["cherry"] * 1.25, gr_edge)
    yc = ymap(ceiling_db)                               # ceiling: dashed cherry
    for xs in range(0, w, 6 * scale):
        region[int(yc):int(yc) + scale, xs:xs + 3 * scale] = P["cherry"] * 1.2
    img[y0:y1, x0:x1] = region
    return img

def paste_gr(img_rgba, scale, gr_db, hold_db, on, hold, pitch):
    g = [v * scale for v in L["display"]["gr_bar"]]
    frac = math.log10(1 + gr_db) / math.log10(21)
    segs = int(math.ceil(frac * SEGMENTS - 1e-9))
    if segs > 0:
        img_rgba.alpha_composite(on.crop((0, 0, on.width, segs * pitch)), (g[0], g[1]))
    hf = math.log10(1 + hold_db) / math.log10(21)
    hs = max(1, int(math.ceil(hf * SEGMENTS - 1e-9)))
    img_rgba.alpha_composite(hold, (g[0], g[1] + (hs - 1) * pitch))
    return segs, hs

def glyph_text(img, text, x, y, atlas, meta):
    for ch in text:
        i = meta["chars"].index(ch)
        gl = atlas.crop(((i % meta["cols"]) * meta["cell_w"], (i // meta["cols"]) * meta["cell_h"],
                         (i % meta["cols"] + 1) * meta["cell_w"], (i // meta["cols"] + 1) * meta["cell_h"]))
        img.alpha_composite(gl, (x, y)); x += meta["cell_w"]
    return x

# ---------------------------------------------------------------- main
def main():
    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    manifest = {"product": "CHIMERA", "brand": "Vanishing Crystals", "version": "GUI v1.2",
                "coordinate_note": "All coordinates are top-left pixel positions in the window, per scale. "
                                   "Sheets are row-major, frame 1 = top-left cell (DarkBASIC Pro numbering).",
                "scales": {}}
    hero_fr, small_fr = knob_frames("hero"), knob_frames("small")
    rpm_fr = control_frames("rpm", 3)
    btn_fr = {n: control_frames(n.lower(), 2) for n in ("DELTA", "BYPASS")}
    demos = {}
    for scale in (1, 2):
        tag = f"{scale}x"; M = {"window": [geom.W1 * scale, geom.H1 * scale], "files": {}, "controls": {}}
        bg, bare, leg, (on, off, hold), pitch, seg_lit = build_background(scale)
        M["files"]["background"] = os.path.relpath(save(bg, f"{tag}/body/panel_background.png"), OUT)
        save(bare, f"{tag}/body/layers/panel_bare_no_print.png")
        save(Image.fromarray(leg.clip(0, 255).astype(np.uint8), "RGBA"), f"{tag}/body/layers/print_unlit_overlay.png")
        for name, im in (("gr_bar_on", on), ("gr_bar_off", off), ("gr_hold", hold)):
            M["files"][name] = os.path.relpath(save(im, f"{tag}/display/{name}.png"), OUT)
        # GR meter as an animated sheet: frame k shows k-1 lit segments (k = 1..65)
        grs = Image.new("RGBA", (on.width * (SEGMENTS + 1), on.height), (0, 0, 0, 0))
        for kf in range(SEGMENTS + 1):
            cell = off.copy()
            if kf:
                cell.alpha_composite(on.crop((0, 0, on.width, kf * pitch)), (0, 0))
            grs.paste(cell, (kf * on.width, 0))
        M["files"]["gr_bar_sheet"] = os.path.relpath(save(grs, f"{tag}/display/gr_bar_sheet.png"), OUT)
        gl = glass_overlay(scale)
        M["files"]["glass_overlay"] = os.path.relpath(save(gl, f"{tag}/display/glass_overlay.png"), OUT)
        D = {k: [v * scale for v in r] for k, r in L["display"].items()}
        bg_img = Image.open(os.path.join(OUT, M["files"]["background"]))
        for key in ("screen", "gr_win"):
            save(bg_img.crop(tuple(D[key])), f"{tag}/display/{key}_blank.png")
        M["display"] = {"bezel": D["bezel"], "screen": D["screen"], "gr_window": D["gr_win"],
                        "plot": [v * scale for v in ss.plot_rect()], "gr_bar": D["gr_bar"],
                        "gr_segments": SEGMENTS, "gr_segment_pitch": pitch, "gr_segment_lit_px": seg_lit,
                        "gr_rule": "segments_lit = ceil(64 * log10(1 + gr_db) / log10(21)); gr_bar_sheet frame = segments_lit + 1 (sheet is 65 across, 1 down)",
                        "gr_segment_thresholds_db": [round(21 ** ((k - 1) / SEGMENTS) - 1, 4) for k in range(1, SEGMENTS + 1)],
                        "gr_threshold_note": "segment k (1..64) is lit when GR_dB > thresholds[k]; frame = lit + 1",
                        "gr_hold_rule": "hold_y = gr_bar_y0 + (hold_segments - 1) * pitch",
                        "level_rule": "y = plot_y0 + plot_h * clamp(-dbfs / 36, 0, 1)   (0 dBFS at top, -36 at bottom)",
                        "glass_overlay_at": D["bezel"][:2],
                        "gr_readout": {"right_x": D["gr_win"][2], "top_y": (D["gr_win"][3] + D["bezel"][3]) // 2 - 7 * scale,
                                       "format": "-1.6 dB (U+2212 minus), glyph atlas, right-aligned"},
                        "screen_blank": f"{tag}/display/screen_blank.png", "gr_window_blank": f"{tag}/display/gr_win_blank.png"}
        # knob sheets
        for kind, frames in (("hero", hero_fr), ("small", small_fr)):
            cell = {"hero": 124, "small": 58}[kind] * scale
            sh, rows = sheet(frames, 16, cell)
            M["files"][f"knob_{kind}_sheet"] = os.path.relpath(save(sh, f"{tag}/knobs/knob_{kind}_sheet.png"), OUT)
        sh, _ = sheet(rpm_fr, 3, 58 * scale)
        M["files"]["rpm_toggle_sheet"] = os.path.relpath(save(sh, f"{tag}/switches/rpm_toggle_sheet.png"), OUT)
        for n, fr in btn_fr.items():
            sh, _ = sheet(fr, 2, 58 * scale)
            M["files"][f"{n.lower()}_sheet"] = os.path.relpath(save(sh, f"{tag}/buttons/{n.lower()}_sheet.png"), OUT)
        atlas, ameta = glyph_atlas(scale, P["phosphor"])
        M["files"]["glyphs"] = os.path.relpath(save(atlas, f"{tag}/tooltip/glyphs_phosphor.png"), OUT)
        lcap, mid, rcap, notch, tmeta = tooltip_parts(scale)
        for nm, im in (("tooltip_left", lcap), ("tooltip_mid", mid), ("tooltip_right", rcap), ("tooltip_notch", notch)):
            M["files"][nm] = os.path.relpath(save(im, f"{tag}/tooltip/{nm}.png"), OUT)
        M["glyphs"] = ameta; M["tooltip"] = tmeta
        # controls
        for n, c in L["controls"].items():
            cx, cy = c["c1"][0] * scale, c["c1"][1] * scale; fsz = c["frame1"] * scale
            e = {"type": c["type"], "param_id": c["param"], "centre": [cx, cy],
                 "sprite_xy": [cx - fsz // 2, cy - fsz // 2], "frame_size": fsz}
            if c["type"] == "knob":
                e.update({"sheet": M["files"][f"knob_{c['kind']}_sheet"], "across": 16, "down": 8, "frames": 128,
                          "hit_radius": int(round(SPEC["knob_geom"][c["kind"]]["d"] / 2 * geom.PPM1 * scale)),
                          "min": VALUES[n][0], "max": VALUES[n][1], "default": VALUES[n][2], "unit": VALUES[n][3],
                          "frame_rule": "frame = 1 + round(127 * (value - min) / (max - min))",
                          "tooltip_example": VALUES[n][4](VALUES[n][2])})
                if n == "INPUT":
                    e["taper"] = "drive_dB = 18 * (value/100)^1.35"
            elif c["type"] == "toggle":
                e.update({"sheet": M["files"]["rpm_toggle_sheet"], "across": 3, "down": 1, "frames": 3,
                          "frame_values": {"1": 1200, "2": 3600, "3": 7200}, "default_frame": 2,
                          "hit_rect": [cx - fsz // 2, cy - fsz // 2, cx + fsz // 2, cy + fsz // 2],
                          "hit_rule": "click upper third -> frame 3, middle -> 2, lower -> 1",
                          "tooltip_example": "3600 RPM · 60 Hz"})
            else:
                bz = int(round(SPEC["button_geom"]["bezel"] / 2 * geom.PPM1 * scale))
                e.update({"sheet": M["files"][f"{n.lower()}_sheet"], "across": 2, "down": 1, "frames": 2,
                          "frame_values": {"1": "off", "2": "on (latched, lit)"},
                          "hit_rect": [cx - bz, cy - bz, cx + bz, cy + bz]})
            M["controls"][n] = e
        M["tooltip_anchor_rule"] = ("tooltip bottom (notch tip) sits 4*scale px above the control's top edge "
                                    "(centre_y - hit_radius), horizontally centred on the control")
        M["layer_order"] = ["panel_background", "visualizer (live, inside display.plot)", "gr_bar_on (cropped) + gr_hold",
                            "glass_overlay at display.bezel top-left", "knob / toggle / button sprites",
                            "GR numeric readout (glyphs, bezel bottom strip)", "tooltip (only while dragging)"]
        manifest["scales"][tag] = M
        demos[scale] = (bg, on, hold, pitch, gl, atlas, ameta, (lcap, mid, rcap, notch, tmeta))
    json.dump(manifest, open(os.path.join(OUT, "manifest.json"), "w"), indent=1, ensure_ascii=False)
    return manifest, demos, (hero_fr, small_fr, rpm_fr, btn_fr)

def assemble_demo(manifest, demos, frames, state, fname):
    hero_fr, small_fr, rpm_fr, btn_fr = frames
    for scale in (1, 2):
        bg, on, hold, pitch, gl, atlas, ameta, parts = demos[scale]
        M = manifest["scales"][f"{scale}x"]
        img = bg.copy()
        img = draw_visualizer(img, scale, state["signal"], state["values"]["CEILING"])
        im = Image.fromarray(np.clip(img + 0.5, 0, 255).astype(np.uint8)).convert("RGBA")
        segs, hs = paste_gr(im, scale, state["gr_now"], state["gr_hold"], on, hold, pitch)
        im.alpha_composite(gl, tuple(M["display"]["glass_overlay_at"]))
        for n, e in M["controls"].items():
            if e["type"] == "knob":
                fr = (hero_fr if L["controls"][n]["kind"] == "hero" else small_fr)[frame_for(n, state["values"][n]) - 1]
            elif e["type"] == "toggle":
                fr = rpm_fr[{1200: 0, 3600: 1, 7200: 2}[state["values"]["RPM"]]]
            else:
                fr = btn_fr[n][1 if state["values"][n] else 0]
            im.alpha_composite(rgba_down(fr, (e["frame_size"], e["frame_size"])), tuple(e["sprite_xy"]))
        # live GR readout on the bezel's bottom strip, right-aligned under the GR window
        r = M["display"]["gr_readout"]
        txt = f"{-state['gr_now']:.1f} dB".replace("-", "\u2212")
        glyph_text(im, txt, r["right_x"] - len(txt) * ameta["cell_w"], r["top_y"], atlas, ameta)
        if state.get("tooltip"):
            n = state["tooltip"]; e = M["controls"][n]
            tip = compose_tooltip(VALUES[n][4](state["values"][n]), scale, atlas, ameta, parts)
            top = e["centre"][1] - e.get("hit_radius", e["frame_size"] // 2) - 4 * scale - tip.height
            shadow = Image.new("RGBA", tip.size, (0, 0, 0, 0)); shadow.putalpha(tip.getchannel("A").point(lambda a: a * 0.35))
            shadow = shadow.filter(ImageFilter.GaussianBlur(2.5 * scale))
            im.alpha_composite(shadow, (e["centre"][0] - tip.width // 2 + 2 * scale, top + 3 * scale))
            im.alpha_composite(tip, (e["centre"][0] - tip.width // 2, top))
        save(im.convert("RGB"), f"preview/{fname}_{scale}x.png")

if __name__ == "__main__":
    manifest, demos, frames = main()
    sig = DEMO
    state_a = {"signal": sig, "gr_now": sig["gr_now"], "gr_hold": sig["gr_peak_hold"], "tooltip": "INPUT",
               "values": {"INPUT": sig["input_pct"], "CEILING": sig["ceiling_dbtp"], "TWIN": 30, "MELT": 25,
                          "INERTIA": 60, "SEEK": 2.0, "LINK": 100, "RPM": 3600, "DELTA": False, "BYPASS": False}}
    assemble_demo(manifest, demos, frames, state_a, "CHIMERA_demo_A_default")
    hard = os.path.join(BUILD, "demo_signal_hard.json")
    if os.path.exists(hard):
        sh = json.load(open(hard))
        state_b = {"signal": sh, "gr_now": sh["gr_now"], "gr_hold": sh["gr_peak_hold"], "tooltip": "CEILING",
                   "values": {"INPUT": sh["input_pct"], "CEILING": sh["ceiling_dbtp"], "TWIN": 55, "MELT": 70,
                              "INERTIA": 80, "SEEK": 3.4, "LINK": 80, "RPM": 7200, "DELTA": True, "BYPASS": False}}
        assemble_demo(manifest, demos, frames, state_b, "CHIMERA_demo_B_pushed")
    print("built", OUT)
