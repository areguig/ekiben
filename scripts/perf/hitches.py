# Usage: python3 -I hitches.py <trace> <pid>: hitches of <pid> while the driver scrolls (4 s to 14 s).
import subprocess, sys, xml.etree.ElementTree as ET
trace, pid = sys.argv[1], sys.argv[2]
def table(schema):
    x = subprocess.run(["xcrun", "xctrace", "export", "--input", trace, "--xpath",
        f'/trace-toc/run[@number="1"]/data/table[@schema="{schema}"]'], capture_output=True, text=True).stdout
    root = ET.fromstring(x); ids = {}
    cols = [c.findtext("mnemonic") for c in root.iter("col")]
    rows = []
    for r in root.iter("row"):
        for d in r.iter():
            if "id" in d.attrib: ids[d.attrib["id"]] = d
        vals = []
        for e in r:
            if "ref" in e.attrib: e = ids[e.attrib["ref"]]
            elif "id" in e.attrib: ids[e.attrib["id"]] = e
            vals.append(e)
        rows.append(dict(zip(cols, vals)))
    return rows
rows = [r for r in table("hitches") if f"({pid})" in (r["process"].get("fmt") or "")]
win = [r for r in rows if 4.0 <= int(r["start"].text) / 1e9 <= 14.5]
durs = sorted(int(r["duration"].text) / 1e6 for r in win)
total = sum(durs)
print(f"hitches in scroll window: {len(win)}, total {total:.0f} ms ({total/105:.1f} ms/s hitch ratio over 10.5 s), "
      f">=25ms: {sum(d >= 25 for d in durs)}, max {max(durs, default=0):.0f} ms")
hangs = table("potential-hangs")
print("hitch durations ms:", [round(d) for d in durs[-12:]])
print("potential hangs:", [(r["start"].get("fmt"), r["duration"].get("fmt")) for r in hangs])
