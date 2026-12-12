#!/usr/bin/env python3
"""Fail when a package's test coverage is below its floor.

    python tools/coverage_gate.py <coverage.json> [--floors tools/coverage_floors.json]

<coverage.json> is either the file tools/coverage.R writes (R) or the one
`coverage json` writes (Python). The floor for its language is read from
tools/coverage_floors.json. Prints the total, the floor and the least-covered
files; on GitHub Actions the same lines go to the run's summary page.

Exit status: 0 at or above the floor, 1 below it, 2 for a file it cannot read.
Standard library only.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
FLOORS = HERE / "coverage_floors.json"
LABEL = {"r": "R line coverage", "python": "Python line and branch coverage"}
SHOWN = 8  # least-covered files listed
NUDGE = 2.0  # points above the floor at which the report suggests raising it


def read_coverage(path: Path) -> tuple[str, float, dict[str, float]]:
    """(language, total percent, {file name: percent}) from either format."""
    data = json.loads(path.read_text(encoding="utf-8"))
    if data.get("language") == "r":
        return "r", float(data["percent"]), {
            Path(f).name: float(p) for f, p in data.get("files", {}).items()
        }
    if "totals" in data and "files" in data:
        return "python", float(data["totals"]["percent_covered"]), {
            Path(f).name: float(v["summary"]["percent_covered"])
            for f, v in data["files"].items()
        }
    raise ValueError(f"{path}: neither tools/coverage.R nor `coverage json` output")


def read_floor(language: str, floors: Path) -> float:
    value = json.loads(floors.read_text(encoding="utf-8"))[language]
    if not isinstance(value, (int, float)) or not 0 <= value <= 100:
        raise ValueError(f"{floors}: the {language} floor must be a number from 0 to 100")
    return float(value)


def report(language: str, percent: float, floor: float, files: dict[str, float]) -> tuple[bool, list[str]]:
    """(passed, markdown lines)."""
    passed = percent >= floor
    verdict = "pass" if passed else "FAIL: below the floor"
    lines = [f"**{LABEL[language]}: {percent:.2f}%** (floor {floor:g}%): {verdict}", ""]
    if passed and percent - floor >= NUDGE:
        lines += [
            f"Coverage is {percent - floor:.1f} points above the floor: raise "
            f"`{language}` in tools/coverage_floors.json to {int(percent)}.",
            "",
        ]
    lowest = sorted(files.items(), key=lambda kv: (kv[1], kv[0]))[:SHOWN]
    if lowest:
        lines += ["| Least-covered file | Coverage |", "|---|---:|"]
        lines += [f"| {name} | {pct:.1f}% |" for name, pct in lowest]
    return passed, lines


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("coverage", type=Path)
    parser.add_argument("--floors", type=Path, default=FLOORS)
    args = parser.parse_args(argv)
    try:
        language, percent, files = read_coverage(args.coverage)
        floor = read_floor(language, args.floors)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        print(f"coverage_gate: {exc}", file=sys.stderr)
        return 2
    passed, lines = report(language, percent, floor, files)
    text = "\n".join(lines) + "\n"
    print(text, end="")
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a", encoding="utf-8") as fh:
            fh.write(text + "\n")
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
