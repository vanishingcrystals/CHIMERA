#!/usr/bin/env bash
# Static renders: faceplate (beauty light map + paint mask) at @2x, and the
# RPM toggle / lens buttons at 2x supersampling (downsampled by Python).
set -euo pipefail
cd "$(dirname "$0")"
OUT=../../build/pov; INC=+L/usr/share/povray-3.7/include
mkdir -p $OUT/controls
povray +Ipanel.pov +O$OUT/panel_beauty.png +W2510 +H920 +A0.15 +AM2 +R3 $INC Declare=MASK=0 -D +FN -GA 2>/dev/null
povray +Ipanel.pov +O$OUT/panel_mask.png   +W2510 +H920 +A0.15 +AM2 +R3 $INC Declare=MASK=1 -D +FN -GA 2>/dev/null
FM=$(python3 -c "print(58/2.6)")
for spec in "0 -1 rpm_1" "0 0 rpm_2" "0 1 rpm_3" "1 0 delta_1" "1 1 delta_2" "2 0 bypass_1" "2 1 bypass_2"; do
  set -- $spec
  povray +Icontrols.pov +O$OUT/controls/$3.png +W232 +H232 +UA +A0.2 +AM2 +R3 $INC \
    Declare=WHICH=$1 Declare=STATE=$2 Declare=FRAME_MM=$FM -D +FN -GA 2>/dev/null
done
echo static-done
