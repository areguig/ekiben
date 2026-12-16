#!/usr/bin/env python3
"""Line coverage per package, checked against the floors in scripts/coverage-floors.json.

Run after `swift test --enable-code-coverage`. Fails when a package's coverage is below its floor.
With --raise, writes the current coverage (rounded down to 0.1) as the new floors, so they only go up.
"""
import json
import math
import subprocess
import sys
from pathlib import Path

repo = Path(__file__).resolve().parent.parent
floors_file = repo / "scripts" / "coverage-floors.json"


def swift(*args):
    return subprocess.run(["swift", *args], cwd=repo, check=True, capture_output=True, text=True).stdout.strip()


def coverage():
    """Covered and total lines per package under Sources/."""
    products = Path(swift("build", "--show-bin-path"))
    profile = Path(swift("test", "--show-codecov-path")).parent / "default.profdata"
    objects = []
    for bundle in sorted(products.glob("*Tests.xctest")):
        objects += ["-object", str(bundle / "Contents" / "MacOS" / bundle.stem)]
    report = subprocess.run(
        ["xcrun", "llvm-cov", "export", *objects, f"-instr-profile={profile}", "-summary-only",
         "-ignore-filename-regex=(\\.build|Tests)/"],
        check=True, capture_output=True, text=True).stdout
    totals = {}
    for file in json.loads(report)["data"][0]["files"]:
        package = file["filename"].split("/Sources/")[-1].split("/")[0]
        lines = file["summary"]["lines"]
        covered, count = totals.get(package, (0, 0))
        totals[package] = (covered + lines["covered"], count + lines["count"])
    return {package: 100 * covered / count for package, (covered, count) in totals.items() if count}


def main():
    current = coverage()
    floors = json.loads(floors_file.read_text()) if floors_file.exists() else {}
    if "--raise" in sys.argv:
        raised = {p: max(floors.get(p, 0), math.floor(c * 10) / 10) for p, c in sorted(current.items())}
        floors_file.write_text(json.dumps(raised, indent=2) + "\n")
        floors = raised
    failed = False
    for package, percent in sorted(current.items()):
        floor = floors.get(package)
        if floor is None:
            mark, failed = "✘ no floor", True
        elif percent + 1e-9 < floor:
            mark, failed = f"✘ below {floor:.1f}", True
        else:
            mark = f"✔ floor {floor:.1f}"
        print(f"{package:12} {percent:5.1f}%  {mark}")
    if failed:
        print("Coverage fell below a floor: add tests, or run scripts/coverage.py --raise only when coverage went up.",
              file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
