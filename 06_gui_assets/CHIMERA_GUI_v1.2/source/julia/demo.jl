# demo.jl - real data for the demo screenshot's visualizer.
# Synthesizes ~4.5 s of a 124 BPM mix, applies INPUT drive with CHIMERA's locked taper,
# and runs a look-ahead peak limiter with 4x-oversampled (true-peak) detection and
# program-dependent release. This is a stand-in for the Fortran brain, good enough that
# the picture shows what a limiter at these settings actually does.
using JSON, Random

const ROOT = length(ARGS) ≥ 1 ? ARGS[1] : "."

# 4x oversampled peak estimate (windowed-sinc, 32 taps/phase) - the inter-sample peaks
function truepeak(x)
    L = 4; taps = 32; tp = abs.(x)
    for ph in 1:L-1
        frac = ph/L
        h = [ (k - frac == 0 ? 1.0 : sin(π*(k - frac))/(π*(k - frac))) *
              (0.42 + 0.5cos(π*(k - frac)/(taps/2)) + 0.08cos(2π*(k - frac)/(taps/2)))
              for k in -taps÷2+1:taps÷2 ]
        for n in 1:length(x)
            acc = 0.0
            for (j, k) in enumerate(-taps÷2+1:taps÷2)
                m = n + k
                (1 ≤ m ≤ length(x)) && (acc += h[j]*x[m])
            end
            tp[n] = max(tp[n], abs(acc))
        end
    end
    tp
end

function main()
FS   = 48_000.0
DUR  = 4.5
N    = Int(round(FS*DUR))
rng = MersenneTwister(0x350)               # deterministic

t  = (0:N-1) ./ FS
mix = zeros(N)
beat = 60/124

# Kick: pitch-swept sine, 4-on-the-floor
for k in 0:Int(floor(DUR/beat))
    s0 = Int(round(k*beat*FS)) + 1
    for i in s0:min(N, s0 + Int(0.35FS))
        τ = (i - s0)/FS
        f = 46 + 95*exp(-τ/0.030)
        φ = 2π*(46τ + 95*0.030*(1 - exp(-τ/0.030)))
        mix[i] += 0.95*sin(φ)*exp(-τ/0.16)
    end
end
# Snare on 2 & 4: tone + noise
for k in 1:2:Int(floor(DUR/beat))
    s0 = Int(round(k*beat*FS)) + 1
    for i in s0:min(N, s0 + Int(0.25FS))
        τ = (i - s0)/FS
        mix[i] += 0.32*sin(2π*188τ)*exp(-τ/0.05) + 0.42*randn(rng)*exp(-τ/0.07)
    end
end
# Hats on 8ths: crude highpassed noise
hp = 0.0; prev = 0.0
for k in 0:Int(floor(DUR/(beat/2)))
    s0 = Int(round(k*beat/2*FS)) + 1
    for i in s0:min(N, s0 + Int(0.06FS))
        τ = (i - s0)/FS
        n = randn(rng); hp = 0.85*(hp + n - prev); prev = n
        mix[i] += 0.09*hp*exp(-τ/0.018)
    end
end
# Bass + pad: sustained material so the floor between hits isn't empty
roots = [55.0, 55.0, 43.65, 49.0]
for i in 1:N
    bar = Int(floor(t[i]/(4beat))) % 4 + 1
    f = roots[bar]
    mix[i] += 0.30*tanh(1.6*sin(2π*f*t[i])) * (0.6 + 0.4*abs(sin(π*t[i]/beat)))
    mix[i] += 0.05*(sin(2π*4f*t[i]) + sin(2π*5.04f*t[i]) + sin(2π*6.01f*t[i]))
end
mix ./= maximum(abs.(mix)); mix .*= 10^(-6/20)        # pre-master sits at -6 dBFS peak

# --- CHIMERA front end, using the locked taper ---------------------------------------
INPUT_PCT  = length(ARGS) ≥ 2 ? parse(Float64, ARGS[2]) : 62.0
CEIL_DBTP  = length(ARGS) ≥ 3 ? parse(Float64, ARGS[3]) : -1.0
drive_db = 18*(INPUT_PCT/100)^1.35
x = mix .* 10^(drive_db/20)
ceil = 10^(CEIL_DBTP/20)

pk = truepeak(x)

# Look-ahead window = SEEK 2.0 ms (spec default)
la = Int(round(0.002FS))
need = [min(1.0, ceil/max(p, 1e-12)) for p in pk]
# running minimum over the look-ahead window, then a raised-cosine attack ramp
gmin = similar(need)
for n in 1:N
    gmin[n] = minimum(@view need[n:min(N, n + la)])
end
g = ones(N); env = 1.0
for n in 1:N
    target = gmin[n]
    if target < env
        env = target                                   # look-ahead already gave the ramp time
    else
        depth = -20log10(env)                           # program-dependent release:
        rel_ms = 60 + 240*clamp(depth/8, 0, 1)          # deeper GR → slower recovery
        a = exp(-1/(rel_ms*1e-3*FS))
        env = a*env + (1 - a)*target
    end
    g[n] = env
end
# smooth the attack edge (half-window moving average keeps it under the ceiling with look-ahead)
gs = copy(g)
for n in 1:N
    gs[n] = minimum(@view g[n:min(N, n + la÷2)])
end
y = [ (n > 0 ? x[n] : 0.0) for n in 1:N ] .* gs

# --- bins for the visualizer ---------------------------------------------------------
BINS = 1700
db(v) = 20log10(max(v, 1e-9))
edges = round.(Int, range(1, N + 1; length = BINS + 1))
bins_in  = Float64[]; bins_out = Float64[]; bins_gr = Float64[]
for b in 1:BINS
    r = edges[b]:edges[b+1]-1
    push!(bins_in,  db(maximum(abs.(x[r]))))
    push!(bins_out, db(maximum(abs.(y[r]))))
    push!(bins_gr,  -db(minimum(gs[r])))
end

ytp = truepeak(y)
result = Dict(
    "fs" => FS, "seconds" => DUR, "bins" => BINS,
    "input_pct" => INPUT_PCT, "drive_db" => drive_db, "ceiling_dbtp" => CEIL_DBTP, "seek_ms" => 2.0,
    "in_db" => bins_in, "out_db" => bins_out, "gr_db" => bins_gr,
    "gr_now" => bins_gr[end], "gr_peak_hold" => maximum(bins_gr[end-200:end]),
    "out_truepeak_dbtp" => db(maximum(ytp)),
)
open(joinpath(ROOT, "build", length(ARGS) ≥ 4 ? ARGS[4] : "demo_signal.json"), "w") do io
    JSON.print(io, result)
end
println("drive  = ", round(drive_db; digits=2), " dB  (INPUT ", INPUT_PCT, " %)")
println("in  pk = ", round(maximum(bins_in); digits=2), " dBFS")
println("out TP = ", round(db(maximum(ytp)); digits=2), " dBTP   (ceiling ", CEIL_DBTP, ")")
println("max GR = ", round(maximum(bins_gr); digits=2), " dB,  GR now = ", round(bins_gr[end]; digits=2), " dB")
end

main()
