# scales.jl - derive every dial and meter graduation from CHIMERA's real parameter maps
# Output: build/scales.json, read by the Python silkscreen pass.
#
# Angle convention: degrees, 0 = 12 o'clock, clockwise positive. A pot sweeps 300°
# (Alps-style), so normalised v ∈ [0,1] maps to θ = -150 + 300v.
using JSON

const ROOT  = length(ARGS) ≥ 1 ? ARGS[1] : "."
const SPEC  = JSON.parsefile(joinpath(ROOT, "spec.json"))
const SWEEP = Float64(SPEC["knob_sweep_deg"])
θ(v) = -SWEEP/2 + SWEEP*v

# Tick label text uses U+2212 MINUS SIGN (semantically correct). The D-DIN family lacks
# that glyph, so the Python silkscreen pass substitutes the en dash, the conventional
# minus on printed hardware scales. IBM Plex Mono renders the true minus.
fmt(x; digits=1) = begin
    s = isinteger(x) ? string(Int(x)) : string(round(x; digits=digits))
    replace(s, "-" => "−")
end

# linear control: value range [lo,hi]
lin(lo, hi) = (x -> (x - lo)/(hi - lo))

# INPUT taper, exactly as locked: drive_dB = 18·(input/100)^1.35
input_v_for_db(db) = (db/18)^(1/1.35)

function scale(; majors, minors, v, label=fmt, accents=Float64[])
    Dict(
        "major" => [Dict("v"=>v(m), "deg"=>θ(v(m)), "text"=>label(m)) for m in majors],
        "minor" => [Dict("v"=>v(m), "deg"=>θ(v(m))) for m in minors if !(m in majors)],
        "accent"=> [Dict("v"=>v(a), "deg"=>θ(v(a)), "value"=>a) for a in accents],
    )
end

pct = lin(0, 100)
scales = Dict{String,Any}()

scales["INPUT"] = scale(majors=0:10:100, minors=0:5:100, v=pct)
# Inner ring: drive in dB
scales["INPUT"]["inner"] = [Dict("db"=>db, "v"=>input_v_for_db(db), "deg"=>θ(input_v_for_db(db)),
                                "text"=>(db == 0 ? "0" : "+$(db)")) for db in 0:3:18]

ceil_v = lin(-3.0, 0.0)
scales["CEILING"] = scale(majors=-3.0:0.5:0.0, minors=-3.0:0.1:0.0, v=ceil_v,
                          label = x -> x == 0 ? "0" : fmt(x))
scales["TWIN"]    = scale(majors=0:20:100, minors=0:10:100, v=pct)
scales["MELT"]    = scale(majors=0:20:100, minors=0:10:100, v=pct)
# INERTIA is the Toshiba RAS-225PKHV inverter's output range, 30-90 Hz (Toshiba Review 37-7,
# Iida 1981). Majors every 10 Hz are the zone ladder's steps a..g; accents mark the two ends and
# 60 Hz.
scales["INERTIA"] = scale(majors=30:10:90, minors=30:5:90, v=lin(30, 90), accents=[30.0, 60.0, 90.0])
scales["SEEK"]    = scale(majors=[0.5, 1, 2, 3, 4, 5], minors=0.5:0.5:5.0, v=lin(0.5, 5.0),
                          label = x -> x == 0.5 ? ".5" : fmt(x))
scales["LINK"]    = scale(majors=0:25:100, minors=0:12.5:100, v=pct)

# GR meter: roughly logarithmic, more room for the first few dB
# y_frac(gr) = log10(1+gr)/log10(21): 0 dB at top, 20 dB at bottom.
grf(g) = log10(1 + g)/log10(21)
gr_db = Float64.(SPEC["display"]["gr_scale_db"])
scales["GR"] = Dict(
    "rule" => "y_frac = log10(1+gr_db)/log10(21)",
    "major" => [Dict("db"=>g, "y_frac"=>grf(g), "text"=>fmt(g)) for g in gr_db],
    "minor" => [Dict("db"=>g, "y_frac"=>grf(g)) for g in [0.5, 1.5, 2.5, 3.5, 5, 7, 9, 11, 13, 14, 16, 17, 18, 19] ],
)

floor_db = Float64(SPEC["display"]["screen_db_floor"])
scales["SCREEN"] = Dict(
    "rule" => "y_frac = -db/$(Int(-floor_db))",
    "lines" => [Dict("db"=>db, "y_frac"=>-db/(-floor_db), "text"=>fmt(db)) for db in SPEC["display"]["screen_db_lines"]],
)

# Frame ↔ value table for DarkBASIC: frame f (1-based) shows v = (f-1)/(N-1)
N = SPEC["knob_frames"]
scales["FRAMES"] = Dict("count"=>N, "rule"=>"v = (frame-1)/(count-1); deg = -150 + 300v",
                        "deg" => [θ((f-1)/(N-1)) for f in 1:N])

open(joinpath(ROOT, "build", "scales.json"), "w") do io
    JSON.print(io, scales, 1)
end

# Self-check: report the non-obvious ones so a human can eyeball them.
println("INPUT inner ring (dB → % of travel):")
for t in scales["INPUT"]["inner"]
    println("  ", lpad(t["text"], 4), " dB  →  ", round(100*t["v"]; digits=1), " %   (", round(t["deg"]; digits=1), "°)")
end
println("GR meter (dB → fraction of bar):")
for t in scales["GR"]["major"]
    println("  ", lpad(t["text"], 3), " dB → ", round(t["y_frac"]; digits=3))
end
@assert abs(scales["INPUT"]["inner"][end]["v"] - 1.0) < 1e-12   # +18 dB lands exactly at 100 %
@assert scales["FRAMES"]["deg"][1] == -150 && scales["FRAMES"]["deg"][end] == 150
println("ok")
