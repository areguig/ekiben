#!/usr/bin/env python3
"""Line coverage per package, checked against the floors in scripts/coverage-floors.json.

Run after `swift test --enable-code-coverage`. Fails when a package's coverage is below its floor.
With --raise, writes the current coverage (rounded down to 0.1) as the new floors, so they only go up.
With --files, also lists each file's covered and total lines, most uncovered lines first.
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
    """Covered and total lines per source file under Sources/, by package."""
    products = Path(swift("build", "--show-bin-path"))
    profile = Path(swift("test", "--show-codecov-path")).parent / "default.profdata"
    objects = []
    for bundle in sorted(products.glob("*Tests.xctest")):
        objects += ["-object", str(bundle / "Contents" / "MacOS" / bundle.stem)]
    report = subprocess.run(
        ["xcrun", "llvm-cov", "export", *objects, f"-instr-profile={profile}", "-summary-only",
         "-ignore-filename-regex=(\\.build|Tests)/"],
        check=True, capture_output=True, text=True).stdout
    files = {}
    for file in json.loads(report)["data"][0]["files"]:
        package, _, name = file["filename"].split("/Sources/")[-1].partition("/")
        lines = file["summary"]["lines"]
        files.setdefault(package, {})[name] = (lines["covered"], lines["count"])
    return files


def main():
    files = coverage()
    current = {}
    for package, lines in files.items():
        covered, count = map(sum, zip(*lines.values()))
        if count:
            current[package] = 100 * covered / count
    if "--files" in sys.argv:
        for package in sorted(files):
            for name, (covered, count) in sorted(files[package].items(), key=lambda f: (f[1][0] - f[1][1], f[0])):
                print(f"{package}/{name:40} {covered:5} / {count:<5}")
    floors = json.loads(floors_file.read_text()) if floors_file.exists() else {}
    # A package with a floor but no measure has left the test bundles: its floor would go unchecked.
    unmeasured = sorted(set(floors) - set(current))
    for package in unmeasured:
        print(f"{package:12}   ---   ✘ not measured, floor {floors[package]:.1f}")
    if unmeasured:
        print("A package with a floor is missing from the coverage report: link it into a test target again.",
              file=sys.stderr)
        sys.exit(1)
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
        # Rounded down, as --raise records floors, so a printed number can be copied as a floor.
        print(f"{package:12} {math.floor(percent * 10) / 10:5.1f}%  {mark}")
    if failed:
        print("Coverage fell below a floor: add tests, or run scripts/coverage.py --raise only when coverage went up.",
              file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
