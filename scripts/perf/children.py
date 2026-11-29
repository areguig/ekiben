# Usage: python3 -I children.py <sample file> <frame substring> [depth]: children (summed) of every occurrence of a frame.
import re, sys, collections
lines = open(sys.argv[1]).read().splitlines(); want = sys.argv[2]; depth = int(sys.argv[3]) if len(sys.argv) > 3 else 1
def parse(l):
    m = re.match(r"^([\s+!:|]*)(\d+) (.+?)  \(in ", l)
    return (len(m.group(1)), int(m.group(2)), m.group(3)) if m else None
c = collections.Counter()
for i, l in enumerate(lines):
    p = parse(l)
    if not p or want not in p[2]: continue
    ind = p[0]; levels = []
    for l2 in lines[i + 1:]:
        q = parse(l2)
        if not q: continue
        if q[0] <= ind: break
        while levels and q[0] <= levels[-1]: levels.pop()
        levels.append(q[0])
        if len(levels) == depth: c[q[2]] += q[1]
for k, v in c.most_common(25): print(v, k[:140])
