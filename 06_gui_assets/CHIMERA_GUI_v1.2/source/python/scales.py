"""Python version of scales.jl, same output."""
import json, math, os
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SPEC = json.load(open(os.path.join(ROOT, "spec.json")))
SWEEP = float(SPEC["knob_sweep_deg"])
th = lambda v: -SWEEP / 2 + SWEEP * v

def fmt(x, digits=1):
    s = str(int(x)) if float(x).is_integer() else str(round(x, digits))
    return s.replace("-", "−")

def rng(lo, step, hi):
    n = int(round((hi - lo) / step))
    return [round(lo + k * step, 10) for k in range(n + 1)]

lin = lambda lo, hi: (lambda x: (x - lo) / (hi - lo))
input_v_for_db = lambda db: (db / 18) ** (1 / 1.35)

def scale(majors, minors, v, label=fmt, accents=()):
    return {"major": [{"v": v(m), "deg": th(v(m)), "text": label(m)} for m in majors],
            "minor": [{"v": v(m), "deg": th(v(m))} for m in minors if not any(abs(m - M) < 1e-9 for M in majors)],
            "accent": [{"v": v(a), "deg": th(v(a)), "value": a} for a in accents]}

pct = lin(0, 100)
S = {}
S["INPUT"] = scale(rng(0, 10, 100), rng(0, 5, 100), pct)
S["INPUT"]["inner"] = [{"db": db, "v": input_v_for_db(db), "deg": th(input_v_for_db(db)),
                        "text": "0" if db == 0 else f"+{db}"} for db in range(0, 19, 3)]
S["CEILING"] = scale(rng(-3.0, 0.5, 0.0), rng(-3.0, 0.1, 0.0), lin(-3.0, 0.0), label=lambda x: "0" if x == 0 else fmt(x))
S["TWIN"] = scale(rng(0, 20, 100), rng(0, 10, 100), pct)
S["MELT"] = scale(rng(0, 20, 100), rng(0, 10, 100), pct)
# INERTIA: the Toshiba inverter's 30-90 Hz range; majors = zone ladder steps; accents 30/60/90
S["INERTIA"] = scale(rng(30, 10, 90), rng(30, 5, 90), lin(30, 90), accents=[30.0, 60.0, 90.0])
S["SEEK"] = scale([0.5, 1, 2, 3, 4, 5], rng(0.5, 0.5, 5.0), lin(0.5, 5.0), label=lambda x: ".5" if x == 0.5 else fmt(x))
S["LINK"] = scale(rng(0, 25, 100), rng(0, 12.5, 100), pct)
grf = lambda g: math.log10(1 + g) / math.log10(21)
S["GR"] = {"rule": "y_frac = log10(1+gr_db)/log10(21)",
           "major": [{"db": float(g), "y_frac": grf(g), "text": fmt(float(g))} for g in SPEC["display"]["gr_scale_db"]],
           "minor": [{"db": g, "y_frac": grf(g)} for g in [0.5, 1.5, 2.5, 3.5, 5, 7, 9, 11, 13, 14, 16, 17, 18, 19]]}
fl = float(SPEC["display"]["screen_db_floor"])
S["SCREEN"] = {"rule": f"y_frac = -db/{int(-fl)}",
               "lines": [{"db": db, "y_frac": -db / (-fl), "text": fmt(db)} for db in SPEC["display"]["screen_db_lines"]]}
N = SPEC["knob_frames"]
S["FRAMES"] = {"count": N, "rule": "v = (frame-1)/(count-1); deg = -150 + 300v", "deg": [th((f - 1) / (N - 1)) for f in range(1, N + 1)]}
assert abs(S["INPUT"]["inner"][-1]["v"] - 1.0) < 1e-12
assert S["FRAMES"]["deg"][0] == -150 and S["FRAMES"]["deg"][-1] == 150
os.makedirs(os.path.join(ROOT, "build"), exist_ok=True)
json.dump(S, open(os.path.join(ROOT, "build", "scales.json"), "w"), indent=1, sort_keys=True, ensure_ascii=True)
print("INERTIA majors:", [t["text"] for t in S["INERTIA"]["major"]], "accents:", [a["value"] for a in S["INERTIA"]["accent"]])
