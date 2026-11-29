#!/bin/zsh
# Usage: push.sh <seconds> <per-second>: pushes a changing value to the "ticker" push widget on :7653.
token=$(</tmp/ek-perf-home/token); end=$((SECONDS + $1)); i=0
while (( SECONDS < end )); do
  i=$((i + 1))
  curl -s -o /dev/null -H "Authorization: Bearer $token" --data "{\"v\":1,\"value\":$((1000 + i % 97)),\"unit\":\"ops\",\"spark\":[3,5,4,7,6,$((i % 9))]}" http://127.0.0.1:7653/state/ticker
  sleep $((1.0 / $2))
done
echo "pushed $i"
