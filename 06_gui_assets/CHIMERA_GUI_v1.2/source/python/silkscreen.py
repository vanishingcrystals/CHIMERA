"""Silkscreen: every printed legend, dial scale and the display graticule.

Drawn as single-channel ink masks at 4x supersampling (so 0.15 mm hairlines and
2 mm numerals anti-alias cleanly), then reduced to the target scale. Geometry comes
from geom.layout() (snapped px) and build/scales.json (Julia).
"""
import json, math, os
from functools import lru_cache
from PIL import Image, ImageDraw, ImageFont
import geom

ROOT = geom.ROOT
SPEC = geom.SPEC
L = geom.layout()
SC = json.load(open(os.path.join(ROOT, "build", "scales.json")))
SS = 4                                   # supersample factor for drawing

@lru_cache(maxsize=None)
def font(key, px):
    return ImageFont.truetype(os.path.join(ROOT, "fonts", SPEC["fonts"][key]), max(4, int(round(px))))

@lru_cache(maxsize=None)
def cmap(key):
    from fontTools.ttLib import TTFont
    return set(TTFont(os.path.join(ROOT, "fonts", SPEC["fonts"][key])).getBestCmap())

# Substitutions for glyphs a face lacks. The D-DIN family has no U+2212 MINUS SIGN;
# the en dash is the conventional minus on printed hardware scales.
FALLBACK = {"\u2212": "\u2013"}

def glyphsafe(key, s):
    cm = cmap(key)
    out = "".join(FALLBACK.get(ch, ch) if ord(ch) not in cm else ch for ch in s)
    missing = [ch for ch in out if ord(ch) not in cm and ch != " "]
    assert not missing, f"{key} lacks glyphs {missing!r} in {s!r}"
    return out

@lru_cache(maxsize=None)
def cap_ratio(key):
    f = font(key, 1000)
    l, t, r, b = f.getbbox("H", anchor="ls")
    return -t / 1000.0                    # cap height as a fraction of em

class Canvas:
    """Ink masks at supersampled resolution. Coordinates passed in @1x px (floats OK)."""
    def __init__(self, scale):
        self.scale = scale                  # 1 or 2
        self.k = scale * SS                 # @1x px → canvas px
        self.ppm = geom.PPM1 * self.k       # canvas px per mm
        self.W, self.H = geom.W1 * self.k, geom.H1 * self.k
        self.masks = {}

    def m(self, layer):
        if layer not in self.masks:
            self.masks[layer] = Image.new("L", (self.W, self.H), 0)
        return ImageDraw.Draw(self.masks[layer])

    # ---- primitives (inputs: x,y in @1x px; sizes in mm) ----
    def line(self, layer, x0, y0, x1, y1, w_mm):
        d = self.m(layer); k = self.k
        d.line([x0 * k, y0 * k, x1 * k, y1 * k], fill=255, width=max(1, round(w_mm * self.ppm)))

    def circle(self, layer, x, y, r_mm):
        d = self.m(layer); k = self.k; r = r_mm * self.ppm
        d.ellipse([x * k - r, y * k - r, x * k + r, y * k + r], fill=255)

    def arc(self, layer, x, y, r_mm, deg0, deg1, w_mm):
        # degrees: 0 = 12 o'clock, clockwise +.  PIL: 0 = 3 o'clock, clockwise +.
        d = self.m(layer); k = self.k; r = r_mm * self.ppm
        d.arc([x * k - r, y * k - r, x * k + r, y * k + r], deg0 - 90, deg1 - 90,
              fill=255, width=max(1, round(w_mm * self.ppm)))

    def rect(self, layer, x0, y0, x1, y1, fill=255):
        self.m(layer).rectangle([x0 * self.k, y0 * self.k, x1 * self.k - 1, y1 * self.k - 1], fill=fill)

    def text(self, layer, s, key, em_mm, x, y, align="center", track_mm=0.0):
        """y is the CAP-HEIGHT CENTRE (so caps and figures centre optically)."""
        d = self.m(layer); k = self.k
        s = glyphsafe(key, s)
        f = font(key, em_mm * self.ppm)
        cap = cap_ratio(key) * f.size
        base = y * k + cap / 2
        if track_mm == 0:
            anchor = {"left": "ls", "center": "ms", "right": "rs"}[align]
            d.text((x * k, base), s, font=f, fill=255, anchor=anchor)
            return f.getlength(s) / k
        tr = track_mm * self.ppm
        ws = [f.getlength(c) for c in s]
        tot = sum(ws) + tr * (len(s) - 1)
        cx = x * k - {"left": 0, "center": tot / 2, "right": tot}[align]
        for c, w in zip(s, ws):
            d.text((cx, base), c, font=f, fill=255, anchor="ls")
            cx += w + tr
        return tot / k

    def reduce(self):
        out = {}
        for layer, im in self.masks.items():
            out[layer] = im.resize((geom.W1 * self.scale, geom.H1 * self.scale), Image.LANCZOS, reducing_gap=3.0)
        return out

def mm(v):                                  # mm length → @1x px
    return v * geom.PPM1

def polar(c, r_mm, deg):
    a = math.radians(deg)
    return c[0] + mm(r_mm) * math.sin(a), c[1] - mm(r_mm) * math.cos(a)

# ----------------------------------------------------------------------------------
def draw_panel_print(cv):
    """Ink printed directly on the beige powder coat."""
    G = SPEC["knob_geom"]; LH = SPEC["legend_h"]; LY = SPEC["label_y"]
    C = L["controls"]

    # ---- dial scales ----
    for name in ("INPUT", "CEILING", "TWIN", "MELT", "INERTIA", "SEEK", "LINK"):
        c = C[name]["c1"]; g = G[C[name]["kind"]]; s = SC[name]
        hero = C[name]["kind"] == "hero"
        for t in s["major"]:
            x0, y0 = polar(c, g["tick_r0"], t["deg"]); x1, y1 = polar(c, g["tick_r1"], t["deg"])
            cv.line("ink", x0, y0, x1, y1, 0.34 if hero else 0.28)
            nx, ny = polar(c, g["num_r"], t["deg"])
            cv.text("ink", t["text"], "numeral", g["num_h"], nx, ny)
        for t in s["minor"]:
            x0, y0 = polar(c, g["tick_r0"], t["deg"]); x1, y1 = polar(c, g["tick_minor_r1"], t["deg"])
            cv.line("ink", x0, y0, x1, y1, 0.20 if hero else 0.17)
        for t in s.get("accent", []):       # INERTIA: 30 / 60 / 90 Hz = inverter range ends and mains
            x, y = polar(c, g["tick_r1"] + 1.05, t["deg"])
            cv.circle("cherry", x, y, 0.42)
        if not hero:
            cv.text("ink", name, "legend", LH["small"], c[0], mm(LY["lower"]), track_mm=0.38)

    # INPUT's second scale: where the drive actually lands in dB (non-linear taper, from Julia)
    c = C["INPUT"]["c1"]
    inner = SC["INPUT"]["inner"]
    cv.arc("cherry", c[0], c[1], 29.0, inner[0]["deg"], inner[-1]["deg"], 0.22)
    for t in inner:
        x0, y0 = polar(c, 28.35, t["deg"]); x1, y1 = polar(c, 29.65, t["deg"])
        cv.line("cherry", x0, y0, x1, y1, 0.30)
        if t["db"] > 0:
            nx, ny = polar(c, 44.6, t["deg"])
            cv.text("cherry", t["text"], "numeral", 3.15, nx, ny)
    # CEILING reference mark at the -1.0 dBTP default
    c = C["CEILING"]["c1"]
    ref = next(t for t in SC["CEILING"]["major"] if abs(t["v"] - 2/3) < 1e-9)
    x, y = polar(c, G["hero"]["tick_r1"] + 1.2, ref["deg"])
    cv.circle("cherry", x, y, 0.55)

    # ---- hero section headers: flush to the panel margins ----
    xl, xr = mm(20.0), mm(462.6)
    yh = mm(LY["hero"])
    cv.text("ink", "INPUT", "legend_bold", LH["hero"], xl, yh, "left", 0.62)
    cv.text("soft", "DRIVE   %  /  dB", "legend", 3.0, xl, yh + mm(5.0), "left", 0.30)
    cv.text("ink", "CEILING", "legend_bold", LH["hero"], xr, yh, "right", 0.62)
    cv.text("soft", "TRUE PEAK   dBTP", "legend", 3.0, xr, yh + mm(5.0), "right", 0.30)

    # ---- RPM toggle ----
    t = C["RPM"]; c = t["c1"]
    cv.text("ink", "RPM", "legend", LH["small"], c[0], mm(LY["lower"]), track_mm=0.38)
    for i, lab in enumerate(["7200", "3600", "1200"]):        # up / centre / down
        y = c[1] + mm(-5.2 + 5.2 * i)
        cv.line("soft", c[0] + mm(6.4), y, c[0] + mm(7.9), y, 0.18)
        cv.text("ink", lab, "numeral", 2.75, c[0] + mm(8.7), y, "left")

    # ---- buttons ----
    for n in ("DELTA", "BYPASS"):
        c = C[n]["c1"]
        cv.text("ink", n, "legend", LH["small"], c[0], mm(LY["lower"]), track_mm=0.38)

    # ---- group brackets with a gap for the legend ----
    for gr in SPEC["groups"]:
        x0, x1, y = mm(gr["x0"]), mm(gr["x1"]), mm(gr["y"])
        f = font("legend_bold", LH["group"] * cv.ppm)
        tr = 0.55
        tw = (sum(f.getlength(ch) for ch in gr["name"]) + tr * cv.ppm * (len(gr["name"]) - 1)) / cv.k
        mid = (x0 + x1) / 2; gap = tw / 2 + mm(2.0)
        for a, b in ((x0, mid - gap), (mid + gap, x1)):
            cv.line("soft", a, y, b, y, 0.20)
        cv.line("soft", x0, y, x0, y - mm(1.6), 0.20)
        cv.line("soft", x1, y, x1, y - mm(1.6), 0.20)
        cv.text("soft", gr["name"], "legend_bold", LH["group"], mid, y, track_mm=tr)

    # ---- brand block ----
    B = SPEC["brand"]; x = mm(B["x"])
    # mark: two crystal rhombi - one solid, one outline (the vanishing twin)
    my = mm(B["maker_y"]); h = mm(1.75); w = mm(1.25)
    k = cv.k; d = cv.m("cherry")
    d.polygon([((x + w) * k, (my - h) * k), ((x + 2 * w) * k, my * k), ((x + w) * k, (my + h) * k), (x * k, my * k)], fill=255)
    ox = x + mm(1.7)
    d.polygon([((ox + w) * k, (my - h) * k), ((ox + 2 * w) * k, my * k), ((ox + w) * k, (my + h) * k), (ox * k, my * k)],
              outline=255, width=max(1, round(0.30 * cv.ppm)))
    cv.text("cherry", "VANISHING CRYSTALS", "legend_bold", LH["maker"], x + mm(6.6), my, "left", 0.95)
    em = B["word_cap_mm"] / cap_ratio("wordmark")
    cap_c = mm(B["word_y"] + B["word_cap_mm"] / 2)
    cv.text("ink", "CHIMERA", "wordmark", em, x - mm(0.35), cap_c, "left", 1.15)
    cv.text("ink", "TRUE-PEAK BRICKWALL LIMITER", "legend", LH["line"], x, mm(B["line_y"]), "left", 0.62)

def draw_plate_engraving(cv):
    """Etched into the aluminium data plate."""
    r = L["plate"]; x0 = r[0] + mm(5.6); x1 = r[2] - mm(5.6)
    yc = (r[1] + r[3]) / 2
    cv.text("etch", "MODEL CH-1", "mono", 2.45, x0, yc - mm(2.7), "left")
    cv.text("etch", "4U · CLAP x64", "mono", 2.45, x1, yc - mm(2.7), "right")
    cv.text("etch", "16× OVERSAMPLED", "mono_regular", 2.25, x0, yc + mm(2.7), "left")
    cv.text("etch", "SER. 350/225", "mono_regular", 2.25, x1, yc + mm(2.7), "right")

def plot_rect():
    s = L["display"]["screen"]
    return [s[0] + round(mm(7.5)), s[1] + round(mm(2.2)), s[2] - round(mm(1.6)), s[3] - round(mm(2.2))]

def draw_display_print(cv):
    """Printed on the glass / bezel: graticule, dB labels, GR scale, bezel legends."""
    D = L["display"]; s = D["screen"]; p = plot_rect()
    for t in SC["SCREEN"]["lines"]:
        y = p[1] + t["y_frac"] * (p[3] - p[1])
        if t["db"] == 0:
            cv.line("grat", p[0], y, p[2], y, 0.14)
        else:                                               # dotted, 0.9 mm pitch
            x = p[0]
            while x < p[2]:
                cv.line("grat", x, y, min(x + mm(0.35), p[2]), y, 0.12); x += mm(0.9)
        cv.text("grat_lab", t["text"], "mono_regular", 2.45, p[0] - mm(1.1), y, "right")
    for i in range(10):                                     # time ticks, 0.5 s across 4.5 s
        x = p[0] + (p[2] - p[0]) * i / 9
        cv.line("grat", x, p[3], x, p[3] - mm(0.9), 0.12)

    g = D["gr_bar"]
    for t in SC["GR"]["major"]:
        y = g[1] + t["y_frac"] * (g[3] - g[1])
        cv.line("grat", g[0] - mm(1.7), y, g[0] - mm(0.5), y, 0.14)
        cv.text("grat_lab", t["text"], "mono_regular", 2.30, g[0] - mm(2.3), y, "right")
    for t in SC["GR"]["minor"]:
        y = g[1] + t["y_frac"] * (g[3] - g[1])
        cv.line("grat", g[0] - mm(1.1), y, g[0] - mm(0.5), y, 0.11)

    # bezel legends (cream ink on the dark anodised bezel)
    bz = D["bezel"]; ytop = (bz[1] + s[1]) / 2; ybot = (s[3] + bz[3]) / 2
    cv.text("bezel_ink", "LEVEL", "legend_bold", 2.35, s[0] + mm(0.4), ytop, "left", 0.55)
    cv.text("bezel_ink", "dBFS  ·  4.5 s", "legend", 2.35, s[2], ytop, "right", 0.30)
    cv.text("bezel_ink", "GR", "legend_bold", 2.35, D["gr_win"][2], ytop, "right", 0.55)
    # key: input / output / gain reduction
    x = s[0] + mm(0.4)
    for label, layer in (("IN", "key_in"), ("OUT", "key_out"), ("GR", "key_gr")):
        cv.rect(layer, x, ybot - mm(0.9), x + mm(3.2), ybot + mm(0.9))
        x += mm(4.4)
        x += cv.text("bezel_ink", label, "legend", 2.25, x, ybot, "left", 0.35) + mm(4.2)

def render(scale):
    panel = Canvas(scale); draw_panel_print(panel)
    plate = Canvas(scale); draw_plate_engraving(plate)
    disp = Canvas(scale); draw_display_print(disp)
    out = {}
    for cv in (panel, plate, disp):
        out.update(cv.reduce())
    return out

if __name__ == "__main__":
    import numpy as np
    m = render(2)
    P = SPEC["palette"]
    base = np.zeros((geom.H1 * 2, geom.W1 * 2, 3), np.float32) + np.array(P["panel"], np.float32)
    for layer, col in (("soft", P["ink_soft"]), ("ink", P["ink"]), ("cherry", P["cherry"]), ("etch", P["ink"])):
        if layer in m:
            a = np.asarray(m[layer], np.float32)[..., None] / 255
            base = base * (1 - a) + np.array(col, np.float32) * a
    Image.fromarray(base.clip(0, 255).astype(np.uint8)).save(os.path.join(ROOT, "build", "silkscreen_preview.png"))
    print("layers:", sorted(m))
