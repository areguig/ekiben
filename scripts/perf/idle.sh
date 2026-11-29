#!/bin/zsh
# Usage: idle.sh <binary> <label>: on /tmp/ek-perf-home (with the "ticker" push widget), settles 45 s, then
# 1) Widgets window open and idle: process CPU over 60 s; 2) the same with the panel open;
# 3) Widgets window open while ticker gets 5 pushes/s for 20 s: main-thread busy ms from `sample`, per push.
S=${0:A:h}; B=$1; L=$2
for p in $(ps -axo pid=,command= | awk '/ek-perf-home/ && !/awk/ && !/idle.sh/ && !/cheap.sh/ {print $1}'); do kill $p; done; sleep 1
($B --home /tmp/ek-perf-home --port 7653 > $S/app-$L.log 2>&1 &)
sleep 2; P=$(ps -axo pid=,command= | awk -v b="$B" 'index($0, b" --home") && !/awk/ {print $1}' | head -1); echo $P > $S/pid
sleep 45
echo "== $L (pid $P)"
cpu() { ps -o cputime= -p $P | awk -F'[:.]' '{print ($1*60+$2)+$3/100}'; }
$S/drive/drive $P open >/dev/null; $S/drive/drive $P window >/dev/null; sleep 5
a=$(cpu); sleep 60; b=$(cpu); echo "window idle: $(echo "$b - $a" | bc) s CPU in 60 s"
$S/drive/drive $P open >/dev/null; sleep 5
a=$(cpu); sleep 60; b=$(cpu); echo "panel idle: $(echo "$b - $a" | bc) s CPU in 60 s"
$S/drive/drive $P close; $S/drive/drive $P window >/dev/null; sleep 3
(sleep 0.5; $S/push.sh 20 5 > $S/$L-push.txt) & d=$!
sample $P 21 1 -mayDie -file $S/$L-push-sample.txt >/dev/null 2>&1; wait $d
echo "pushes: $(cat $S/$L-push.txt); $(python3 -I $S/busy.py $S/$L-push-sample.txt) during 21 s of pushes"
