#!/bin/sh
# Re-runs every CHIMERA circuit netlist in batch mode and collects the RESULT lines.
# Needs ngspice 42 or newer on PATH (with XSPICE code models; the twin oscillators use d_tff).
# Run from anywhere; results land in ./results. Takes a few minutes (the inverter is the slow one).
set -e
cd "$(dirname "$0")"
mkdir -p results
for c in c64_psu c64_reset556 c64_sid_out c64_iec_cv ramac_servo ramac_readamp ramac_motor \
         ramac_twinosc toshiba_inverter toshiba_thermal; do
  printf '%-18s' "$c"
  start=$(date +%s)
  rm -f "results/$c.txt" "results/${c}_table.txt"      # the netlists append their RESULT lines
  ngspice -b "$c.cir" > "results/$c.log" 2>&1 || { echo "FAILED (see results/$c.log)"; exit 1; }
  echo "ok  $(( $(date +%s) - start )) s"
done
printf '%-18s' frankenboard_B
ngspice -b tests/frankenboard_tierB_standalone.cir > results/frankenboard_tierB_standalone.log 2>&1 && echo ok
echo "post-processing (python3 with numpy and matplotlib)"
python3 -I ../analysis/ntc_fit.py > /dev/null
python3 -I ../analysis/motor_analysis.py > /dev/null
python3 -I ../analysis/rail_table.py > /dev/null
python3 -I ../analysis/plot_results.py > /dev/null
echo "all circuits ran; summaries in results, plots in ../docs/plots"
