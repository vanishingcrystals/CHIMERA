#!/usr/bin/env bash
# Render 128-frame knob filmstrips for both knob kinds, 2x supersampled relative to @2x.
# Frame angles come from build/scales.json (Julia), so frame f shows exactly v=(f-1)/127.
set -euo pipefail
cd "$(dirname "$0")"
OUT=../../build/pov
for kind in hero small; do
  if [ $kind = hero ]; then K=0; PX1=124; else K=1; PX1=58; fi
  FM=$(python3 -c "print($PX1/2.6)")
  SS=$((PX1*4))                       # @1x * 2 (=@2x) * 2 (supersample)
  mkdir -p $OUT/knob_$kind
  python3 -c "import json;print('\n'.join(str(d) for d in json.load(open('../../build/scales.json'))['FRAMES']['deg']))" > $OUT/angles.txt
  f=0
  while read -r ang; do
    f=$((f+1)); fn=$(printf "%s/knob_%s/f%03d.png" $OUT $kind $f)
    [ -s "$fn" ] && continue
    povray +Iknob.pov +O"$fn" +W$SS +H$SS +UA +A0.3 +AM2 +R2 \
      Declare=KIND=$K Declare=ANG=$ang Declare=MODE=0 Declare=FRAME_MM=$FM -D +FN -GA 2>/dev/null
  done < $OUT/angles.txt
  # shadow pair, wider window so the full penumbra is captured
  SW=$(python3 -c "print($PX1/2.6*1.9)"); SWP=$((PX1*2*19/10))
  for M in 1 2; do
    povray +Iknob.pov +O$OUT/knob_${kind}_shadow_m$M.png +W$SWP +H$SWP +A0.3 +AM2 \
      Declare=KIND=$K Declare=ANG=0 Declare=MODE=$M Declare=FRAME_MM=$SW -D +FN -GA 2>/dev/null
  done
  echo "done $kind"
done
