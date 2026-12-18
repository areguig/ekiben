#!/usr/bin/env python3
"""Line coverage per package, checked against the floors in scripts/coverage-floors.json.

Run after `swift test --enable-code-coverage`. Fails when a package is more than TOLERANCE below its floor, has no floor,
or has a floor but no measure. The tolerance absorbs the measure's drift on unchanged code (timing and dates moved
EkibenCore from 90.8 to 90.7 between two days).
With --raise, writes the current coverage (rounded down to 0.1) as the new floors: they only go up, none is dropped,
and nothing is written when the check fails.
With --files, also lists each file's covered and total lines, most uncovered lines first.
"""
import json
import math
import subprocess
import sys
from pathlib import Path

repo = Path(__file__).resolve().parent.parent
floors_file = repo / "scripts" / "coverage-floors.json"
# Points a package may fall under its floor before the check fails.
TOLERANCE = 0.2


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


def rounded(percent):
    """Rounded down to 0.1, so a printed number can be copied as a floor."""
    return math.floor(percent * 10) / 10


def percentages(files):
    """Line coverage per package, from covered and total lines per file."""
    current = {}
    for package, lines in files.items():
        covered, count = map(sum, zip(*lines.values()))
        if count:
            current[package] = 100 * covered / count
    return current


def raised(current, floors):
    """Floors moved up to the current coverage. A floor never goes down, and one with no measure is kept."""
    return {**floors, **{p: max(floors.get(p, 0), rounded(c)) for p, c in current.items()}}


def check(current, floors):
    """A line per package, and whether any is more than TOLERANCE below its floor, has no floor, or has a floor but
    no measure. Within the tolerance it passes and says by how much it is under."""
    lines, failed = [], False
    for package in sorted(current.keys() | floors.keys()):
        percent, floor = current.get(package), floors.get(package)
        if percent is None:
            mark, failed = f"✘ not measured, floor {floor:.1f}", True
        elif floor is None:
            mark, failed = "✘ no floor", True
        elif percent + TOLERANCE + 1e-9 < floor:
            mark, failed = f"✘ below {floor:.1f}", True
        elif percent + 1e-9 < floor:
            mark = f"✔ floor {floor:.1f}, {floor - rounded(percent):.1f} under within {TOLERANCE}"
        else:
            mark = f"✔ floor {floor:.1f}"
        shown = "  ---" if percent is None else f"{rounded(percent):5.1f}"
        lines.append(f"{package:12} {shown}%  {mark}")
    return lines, failed


def gate(current, floors, raise_floors):
    """The check's lines and result, and the floors to write: with raise_floors, the raised ones if they pass."""
    if raise_floors:
        floors = raised(current, floors)
    lines, failed = check(current, floors)
    return lines, failed, floors if raise_floors and not failed else None


def main():
    files = coverage()
    current = percentages(files)
    if "--files" in sys.argv:
        for package in sorted(files):
            for name, (covered, count) in sorted(files[package].items(), key=lambda f: (f[1][0] - f[1][1], f[0])):
                print(f"{package}/{name:40} {covered:5} / {count:<5}")
    floors = json.loads(floors_file.read_text()) if floors_file.exists() else {}
    lines, failed, new_floors = gate(current, floors, "--raise" in sys.argv)
    if new_floors is not None:
        floors_file.write_text(json.dumps(dict(sorted(new_floors.items())), indent=2) + "\n")
    print("\n".join(lines))
    if failed:
        print("Coverage fell below a floor, or a package lost its measure: add tests, link the package into a test "
              "target again, or run scripts/coverage.py --raise only when coverage went up.", file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    main()
