#!/bin/zsh
# Usage: cheap.sh <binary> <label> [runs]: runs <binary> on /tmp/ek-perf-home, settles 45 s, opens the Widgets window,
# then per run scrolls it for 10 s with drive while `sample` records the main thread; reports busy ms and CPU time.
# Then the same with the inspector open, and with the panel. No Instruments, nothing large on disk.
S=${0:A:h}; B=$1; L=$2; N=${3:-3}
for p in $(ps -axo pid=,command= | awk '/ek-perf-home/ && !/awk/ && !/cheap.sh/ {print $1}'); do kill $p; done; sleep 1
($B --home /tmp/ek-perf-home --port 7653 > $S/app-$L.log 2>&1 &)
sleep 2; P=$(ps -axo pid=,command= | awk -v b="$B" 'index($0, b" --home") && !/awk/ {print $1}' | head -1); echo $P > $S/pid
sleep 45
echo "== $L (pid $P)"
measure() {  # measure <tag> <scroll command>
  for i in $(seq 1 $N); do
    c0=$(ps -o cputime= -p $P)
    (sleep 0.5; $S/drive/drive $P $2 10) & d=$!
    sample $P 11 1 -mayDie -file $S/$L-$1-$i.txt >/dev/null 2>&1; wait $d
    c1=$(ps -o cputime= -p $P)
    echo "$1 run $i: $(python3 -I $S/busy.py $S/$L-$1-$i.txt); process cpu $c0 -> $c1"
  done
}
$S/drive/drive $P open >/dev/null; $S/drive/drive $P window >/dev/null; sleep 2
[[ ${MODES:-wip} == *w* ]] && measure window wscroll
$S/drive/drive $P click 420 260 >/dev/null; $S/drive/drive $P click 420 260 >/dev/null; sleep 1
screencapture -x -R62,242,1450,700 $S/$L-inspector.png
[[ ${MODES:-wip} == *i* ]] && measure inspector wscroll
$S/drive/drive $P open >/dev/null; sleep 1
[[ ${MODES:-wip} == *p* ]] && measure panel scroll
