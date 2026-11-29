# Usage: python3 -I frames.py <sample file> [pattern]: main-thread frames, max count per name (inclusive), top 45.
import re, sys, collections
lines = open(sys.argv[1]).read().splitlines()
start = next(i for i, l in enumerate(lines) if "Main Thread" in l and "Thread_" in l)
end = next((i for i in range(start + 1, len(lines)) if re.match(r"\s{4}\d+ Thread_", lines[i])), len(lines))
c = collections.Counter()
for l in lines[start:end]:
    m = re.match(r"^[\s+!:|]*(\d+) (.+?)  \(in ", l)
    if m: c[m.group(2)] = max(c[m.group(2)], int(m.group(1)))
pat = re.compile(sys.argv[2]) if len(sys.argv) > 2 else None
for k, v in c.most_common():
    if pat and not pat.search(k): continue
    print(v, k[:150])
