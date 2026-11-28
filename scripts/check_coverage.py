#!/usr/bin/env python3
"""CI gate: fail the build if coverage of src/ falls below the targets in docs/testing/results.md.

Usage: python3 scripts/check_coverage.py [lcov.info]

Reads an LCOV trace (from `forge coverage --report lcov`), keeps only files under src/, and compares line,
function and branch coverage against the targets. Exits non-zero (failing CI) if any target is missed.

Why a gate: coverage is only useful if it cannot silently fall. A new function added without tests would drop
function coverage below 100% and block the merge.
"""

import sys
from pathlib import Path

TARGETS = {"lines": 100.0, "functions": 100.0, "branches": 95.0}  # docs/testing/results.md §Targets


def main():
    path = Path(sys.argv[1] if len(sys.argv) > 1 else "lcov.info")
    totals = {"lines": [0, 0], "functions": [0, 0], "branches": [0, 0]}  # [hit, found]
    in_src = False
    for line in path.read_text().splitlines():
        if line.startswith("SF:"):
            in_src = line[3:].startswith("src/")
        elif in_src:
            key, _, value = line.partition(":")
            field = {"LH": ("lines", 0), "LF": ("lines", 1), "FNH": ("functions", 0), "FNF": ("functions", 1),
                     "BRH": ("branches", 0), "BRF": ("branches", 1)}.get(key)
            if field:
                totals[field[0]][field[1]] += int(value)

    failed = False
    for metric, (hit, found) in totals.items():
        pct = 100.0 * hit / found if found else 100.0
        ok = pct >= TARGETS[metric]
        failed |= not ok
        print(f"{metric:<10} {hit:>4}/{found:<4} = {pct:6.2f}%   target >= {TARGETS[metric]:.0f}%   {'OK' if ok else 'FAIL'}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
