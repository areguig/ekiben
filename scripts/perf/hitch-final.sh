#!/bin/zsh
# Usage: hitch-final.sh <binary> <label>: one Animation Hitches recording (16 s, 10 s of scripted scrolling of the
# Widgets window), read, then deleted with its raw $TMPDIR/instruments*.ktrace. Refuses under 30 GB free.
S=${0:A:h}; B=$1; L=$2
free=$(df -g / | awk 'NR==2 {print $4}'); (( free < 30 )) && { echo "only ${free} GB free, not recording"; exit 1; }
pgrep -x xctrace >/dev/null && { echo "another xctrace is running"; exit 1; }
for p in $(ps -axo pid=,command= | awk '/ek-perf-home/ && !/awk/ && !/hitch-final/ {print $1}'); do kill $p; done; sleep 1
($B --home /tmp/ek-perf-home --port 7653 > $S/app-$L.log 2>&1 &)
sleep 2; P=$(ps -axo pid=,command= | awk -v b="$B" 'index($0, b" --home") && !/awk/ {print $1}' | head -1); echo $P > $S/pid
sleep 45
$S/drive/drive $P open >/dev/null; $S/drive/drive $P window >/dev/null; sleep 3
(sleep 4; $S/drive/drive $P wscroll 10) & d=$!
xcrun xctrace record --template 'Animation Hitches' --attach $P --time-limit 16s --output $S/$L-final.trace >/dev/null 2>&1; wait $d
echo "== $L: $(python3 -I $S/hitches.py $S/$L-final.trace $P | head -2 | tr '\n' ' ')"
rm -rf "${S:?}/$L-final.trace"; rm -f "${TMPDIR:?}"/instruments*.ktrace(N)
echo "cleaned; $(df -h / | awk 'NR==2 {print $4}') free"
