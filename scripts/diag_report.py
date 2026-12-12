#!/usr/bin/env python3
"""진단 벤치마크(scripts/diag_cases.py) 결과 두 개를 비교해, 다른 제품만 맞힌 사례와 그 특징값을 보여 줌.

    python3 scripts/diag_report.py models/bench/diag-catchtype.json models/bench/diag-autolang.json

첫 번째 파일이 비교 대상(다른 제품), 두 번째가 우리 앱 결과임. 두 파일 모두 autolang-bench가 실제 키 입력으로 만든 것이어야 함.
특징값과 사전 여부는 --model의 판정기로 오프라인 계산함. 앱이 쓴 모델과 같은 파일을 줘야 맞음.
이 보고서는 새 특징을 찾는 데만 씀. 다른 제품의 출력을 학습 라벨로 쓰지 않음.
"""
from __future__ import annotations

import argparse
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from autolang.detector import Detector  # noqa: E402
from autolang.engine import en_to_ko  # noqa: E402
from autolang.features import FEATURE_NAMES, extract, is_loose_consonant, is_loose_jamo  # noqa: E402

SHOWN = ("en_lp", "ko_lp", "lp_diff", "jamo_ratio", "syl_lp")


def load(path: Path) -> dict[int, dict]:
    return {o["id"]: o for o in json.loads(path.read_text(encoding="utf-8"))}


def shape(keys: str) -> str:
    ko = en_to_ko(keys)
    if ko and all(is_loose_consonant(c) for c in ko):
        return "consonants only"
    if ko and all(is_loose_jamo(c) for c in ko):
        return "jamo only"
    if any(is_loose_jamo(c) for c in ko):
        return "syllables + jamo"
    return "syllables only"


def describe(det: Detector, o: dict) -> str:
    keys, mode = o["keys"], o["mode"]
    p = det.predict(keys, mode)
    f = dict(zip(FEATURE_NAMES, extract(keys, det.lms, mode)))
    lex = det.lexicon
    flags = []
    if lex is not None:
        if keys.lower() in lex.english:
            flags.append("in-lexicon")
        if lex.english_only(keys, mode):
            flags.append("english_only")
        if lex.english_shape(keys, mode, det):
            flags.append("english_shape")
        if en_to_ko(keys) in lex.chat:
            flags.append("chat")
    feats = " ".join(f"{k}={f[k]:.2f}" for k in SHOWN)
    return (f"[{mode}] {keys} ({en_to_ko(keys)}) got {o['got']!r}  P(KO)={p.p_ko:.3f}"
            f"  {shape(keys)}  {feats}  {' '.join(flags) or '-'}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("other", type=Path, help="비교 대상 결과 (예: models/bench/diag-catchtype.json)")
    ap.add_argument("ours", type=Path, help="우리 앱 결과 (예: models/bench/diag-autolang.json)")
    ap.add_argument("--model", type=Path, default=ROOT / "models/detector.json")
    args = ap.parse_args()
    other, ours = load(args.other), load(args.ours)
    a, b = args.other.stem, args.ours.stem
    common = sorted(set(other) & set(ours))
    for i in common:
        if other[i]["keys"] != ours[i]["keys"] or other[i]["mode"] != ours[i]["mode"]:
            sys.exit(f"case {i} differs between files; were both runs made from the same diag_cases.json?")
    det = Detector.load(args.model)

    groups: dict[str, list[int]] = defaultdict(list)
    for i in common:
        groups[ours[i]["group"]].append(i)
    print(f"| group | n | {a} | {b} | {a} only | {b} only |")
    print("|---|---|---|---|---|---|")
    for g in sorted(groups):
        ids = groups[g]
        oa = sum(other[i]["ok"] for i in ids)
        ob = sum(ours[i]["ok"] for i in ids)
        only_a = sum(other[i]["ok"] and not ours[i]["ok"] for i in ids)
        only_b = sum(ours[i]["ok"] and not other[i]["ok"] for i in ids)
        print(f"| {g} | {len(ids)} | {oa} | {ob} | {only_a} | {only_b} |")
    print(f"| **all** | {len(common)} | {sum(other[i]['ok'] for i in common)} | {sum(ours[i]['ok'] for i in common)}"
          f" | {sum(other[i]['ok'] and not ours[i]['ok'] for i in common)}"
          f" | {sum(ours[i]['ok'] and not other[i]['ok'] for i in common)} |")

    wins = [ours[i] for i in common if other[i]["ok"] and not ours[i]["ok"]]
    losses = [ours[i] for i in common if ours[i]["ok"] and not other[i]["ok"]]
    print(f"\n{a} right, {b} wrong ({len(wins)}): 고칠 후보")
    by_shape = Counter((o["mode"], shape(o["keys"])) for o in wins)
    print("  shape: " + ", ".join(f"[{m}] {s} {n}" for (m, s), n in by_shape.most_common()))
    for g in sorted({o["group"] for o in wins}):
        print(f"  {g}:")
        for o in wins:
            if o["group"] == g:
                print("    " + describe(det, o))
    print(f"\n{b} right, {a} wrong ({len(losses)}): 고칠 때 지켜야 할 사례")
    for o in losses:
        print(f"  {o['group']}: [{o['mode']}] {o['keys']} -> {other[o['id']]['got']!r} (expected {o['expected']!r})")


if __name__ == "__main__":
    main()
