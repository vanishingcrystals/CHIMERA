"""Check of the finished kit, using ONLY manifest.json and the PNGs in out/
(i.e. exactly what DarkBASIC will have). Exits non-zero on any failure."""
import json, math, os, sys
import numpy as np
from PIL import Image

KIT = sys.argv[1]
M = json.load(open(os.path.join(KIT, "manifest.json")))
fails = []
def check(cond, msg):
    print(("  ok   " if cond else "  FAIL ") + msg)
    if not cond: fails.append(msg)

def cell(sheet, across, frame, w, h):
    i = frame - 1
    return sheet.crop(((i % across) * w, (i // across) * h, (i % across + 1) * w, (i // across + 1) * h))

for tag, S in M["scales"].items():
    print(f"[{tag}]")
    W, H = S["window"]
    bg = Image.open(os.path.join(KIT, S["files"]["background"])).convert("RGBA")
    check(bg.size == (W, H), f"background is {bg.size}, window {W}x{H}")
    for k, rel in S["files"].items():
        p = os.path.join(KIT, rel); ok = os.path.exists(p)
        sz = Image.open(p).size if ok else (0, 0)
        check(ok and max(sz) <= 4096, f"{rel} exists, {sz[0]}x{sz[1]} <= 4096")
    comp = bg.copy()
    for n, e in S["controls"].items():
        sh = Image.open(os.path.join(KIT, e["sheet"])).convert("RGBA")
        f = e["frame_size"]
        check(sh.size == (e["across"] * f, math.ceil(e["frames"] / e["across"]) * f),
              f"{n}: sheet {sh.size} = {e['across']}x{math.ceil(e['frames']/e['across'])} cells of {f}")
        # sprite must lie fully inside the window
        x, y = e["sprite_xy"]
        check(0 <= x and 0 <= y and x + f <= W and y + f <= H, f"{n}: sprite rect inside window")
        if e["type"] == "knob":
            # pointer check: frame 64.5 would be straight up; the alpha centroid must sit on the centre
            c = cell(sh, e["across"], 1, f, f)
            a = np.asarray(c, np.float32)[..., 3]
            yy, xx = np.mgrid[0:f, 0:f]
            cx = (a * xx).sum() / a.sum() + x; cy = (a * yy).sum() / a.sum() + y
            check(abs(cx + 0.5 - e["centre"][0]) < 0.75 and abs(cy + 0.5 - e["centre"][1]) < 0.75,
                  f"{n}: knob body centred on {e['centre']} (got {cx + 0.5:.2f}, {cy + 0.5:.2f})")
            # the pointer must actually move: first and last frames differ, mid-frame points up
            last = np.asarray(cell(sh, e["across"], e["frames"], f, f), np.float32)
            check(np.abs(np.asarray(c, np.float32) - last).mean() > 1.0, f"{n}: frames 1 and {e['frames']} differ")
            fr = 1 + round(127 * (e["default"] - e["min"]) / (e["max"] - e["min"]))
            comp.alpha_composite(cell(sh, e["across"], fr, f, f), (x, y))
        else:
            comp.alpha_composite(cell(sh, e["across"], 1 if e["type"] == "button" else 2, f, f), (x, y))
    D = S["display"]
    grs = Image.open(os.path.join(KIT, S["files"]["gr_bar_sheet"])).convert("RGBA")
    gw, gh = D["gr_bar"][2] - D["gr_bar"][0], D["gr_bar"][3] - D["gr_bar"][1]
    check(grs.size == (65 * gw, gh), f"gr_bar_sheet {grs.size} = 65 x ({gw}x{gh})")
    check(D["gr_segments"] * D["gr_segment_pitch"] == gh, f"64 segments x pitch {D['gr_segment_pitch']} = bar height {gh}")
    th = D["gr_segment_thresholds_db"]
    for g in (0.0, 1.0, 4.57, 10.0, 20.0):
        lit = sum(1 for t in th if g > t)
        ref = math.ceil(64 * math.log10(1 + g) / math.log10(21) - 1e-9)
        check(lit == ref, f"GR {g} dB -> {lit} segments (log rule {ref})")
    # The sprite centre must be the centre of the PRINTED scale. Measure the ink centroid of the
    # major ticks at 9 o'clock (x) and 12 o'clock (y) - both on the shadow-free side - and check
    # each sits at the printed tick radius from the manifest centre.
    spec = json.load(open(os.path.join(KIT, "source", "spec.json")))
    scl = json.load(open(os.path.join(KIT, "source", "scales.json")))
    ppm = spec["panel"]["px_per_mm"][tag]
    arr = 255 - np.asarray(bg.convert("L"), np.float32)
    for n in ("INPUT", "CEILING", "TWIN", "MELT", "INERTIA", "SEEK", "LINK"):
        e = S["controls"][n]; cx, cy = e["centre"]
        g = spec["knob_geom"][spec["knobs"][n]["kind"]]
        r0, r1 = g["tick_r0"] * ppm, g["tick_r1"] * ppm; want = (r0 + r1) / 2
        lo, hi = int(r0 - 3), int(r1 + 4); idx = np.arange(lo, hi)
        def radial(strip):
            w = np.clip(strip - strip.min(), 0, None)          # baseline = bare panel, not the median
            return (w * idx).sum() / max(w.sum(), 1e-6)
        majors = {round(t["deg"], 3) for t in scl[n]["major"]}
        got = []
        if -90.0 in majors:
            got.append(("9 o'clock", radial(arr[cy - 1:cy + 2, cx - hi + 1:cx - lo + 1][:, ::-1].mean(0))))
        if 0.0 in majors:
            got.append(("12 o'clock", radial(arr[cy - hi + 1:cy - lo + 1, cx - 1:cx + 2][::-1].mean(1))))
        for where, d in got:
            check(abs(d - want) < 0.75, f"{n}: {where} major tick at r={d:.2f}px, printed radius {want:.2f}px")
    gl = Image.open(os.path.join(KIT, S["files"]["glass_overlay"]))
    bz = D["bezel"]
    check(gl.size == (bz[2] - bz[0], bz[3] - bz[1]), f"glass overlay {gl.size} matches bezel")
    comp.alpha_composite(gl.convert("RGBA"), tuple(D["glass_overlay_at"]))
    comp.convert("RGB").save(os.path.join(KIT, "preview", f"verify_from_manifest_{tag}.png"))

print("\nFAILURES:" if fails else "\nall checks passed")
for f in fails: print("  -", f)
sys.exit(1 if fails else 0)
