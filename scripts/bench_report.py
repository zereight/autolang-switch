#!/usr/bin/env python3
"""autolang-bench 결과 파일들을 그룹별로 비교함.

    python3 scripts/bench_report.py models/bench/catchtype.json models/bench/autolang.json
"""
from __future__ import annotations

import json
import sys
from collections import defaultdict
from pathlib import Path


def main() -> None:
    paths = [Path(p) for p in sys.argv[1:]]
    runs = {p.stem: {o["id"]: o for o in json.loads(p.read_text(encoding="utf-8"))} for p in paths}
    common = set.intersection(*(set(r) for r in runs.values()))
    groups: dict[str, list[int]] = defaultdict(list)
    first = next(iter(runs.values()))
    for i in sorted(common):
        groups[first[i]["group"]].append(i)
    names = list(runs)
    print(f"| group | n | " + " | ".join(names) + " |")
    print("|---|---|" + "---|" * len(names))
    for g in sorted(groups):
        ids = groups[g]
        cells = [f"{sum(runs[n][i]['ok'] for i in ids)}/{len(ids)}" for n in names]
        print(f"| {g} | {len(ids)} | " + " | ".join(cells) + " |")
    total = [f"**{sum(runs[n][i]['ok'] for i in common)}/{len(common)}**" for n in names]
    print(f"| **all** | {len(common)} | " + " | ".join(total) + " |")
    for n in names:
        miss = [runs[n][i] for i in sorted(common) if not runs[n][i]["ok"]]
        print(f"\n{n} misses ({len(miss)}):")
        for o in miss:
            print(f"  [{o['mode']}] {o['keys']} -> {o['got']!r} (expected {o['expected']!r}) {o['group']}")


if __name__ == "__main__":
    main()
