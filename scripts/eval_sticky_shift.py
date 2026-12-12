#!/usr/bin/env python3
"""Shift를 못 뗀 채 이어 친 글자(`내꺼`=soRj -> soRJ)의 판정을 전과 후로 비교함.

    python3 scripts/eval_sticky_shift.py

두벌식에서 Shift가 다른 자모를 내는 키(QWERTOP) 뒤에 Shift를 누른 채 이어 치면 나머지 글자가 대문자로 나옴.
- 한국어: 쌍자음 키 뒤 한두 글자를 대문자로 바꾼 단어를 영문 모드로 쳤을 때 한국어로 바꾸는 비율, 한글 모드에서 한글로 두는 비율
- 영어: QWERTOP 대문자로 시작해 대문자가 이어지는 영어 토큰(TODO, REST, README ...)을 영문 모드에서 그대로 두는 비율,
  한글 모드에서 영어로 바꾸는 비율. 이 토큰들은 되돌리면 모양이 바뀌어서 오탐 위험이 있음.
전: 키를 그대로 트리에 넣음. 후: Detector.predict (Shift를 뗀 키의 판정도 함께 봄).
"""
from __future__ import annotations

import argparse
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402

from autolang import tree  # noqa: E402
from autolang.detector import Detector  # noqa: E402
from autolang.engine import ko_to_en, unstick_shift  # noqa: E402
from autolang.features import extract  # noqa: E402

SHIFT = "QWERTOP"


def old_switch(det: Detector, keys: str, mode: str) -> bool:
    p = tree.predict_proba(det.root, extract(keys, det.lms, mode))
    return (1.0 - p if mode == "ko" else p) >= det.switch_at


def stick(keys: str, rng: random.Random) -> str:
    """QWERTOP 뒤의 소문자 한두 글자를 Shift가 눌린 것처럼 대문자로 바꿈. 바꿀 곳이 없으면 그대로."""
    out = list(keys)
    for i, ch in enumerate(keys):
        if ch in SHIFT:
            for j in range(i + 1, min(i + 1 + rng.randint(1, 2), len(keys))):
                if keys[j].islower():
                    out[j] = keys[j].upper()
                else:
                    break
    return "".join(out)


def pct(n: int, d: int) -> str:
    return f"{n / max(d, 1):.4f} ({n}/{d})"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", type=Path, default=ROOT / "models/detector.json")
    args = ap.parse_args()
    rng = random.Random(5)
    det = Detector.load(args.model)

    ko = train.load_ko_words(ROOT / "data/ko/ko_50k.txt", [ROOT / "data/ko/nsmc_words.txt"])
    en = train.load_en_words(ROOT / "data/en/en_50k.txt", [ROOT / "data/en/dev_words.txt"], ko, 4)

    # 한국어: 쌍자음 키가 든 온전한 한글 단어
    words = [w for w in ko if train.KO_WORD.fullmatch(w) and any(c in SHIFT for c in ko_to_en(w))]
    pairs = [(ko_to_en(w), stick(ko_to_en(w), rng)) for w in words]
    pairs = [(k, s) for k, s in pairs if s != k]
    print(f"[한국어] 쌍자음 키가 든 단어 {len(words)}개 중 Shift가 이어진 모양으로 바꿀 수 있는 {len(pairs)}개")
    print("  바르게 친 키 (참고):")
    for mode, want in (("en", "바꿈"), ("ko", "한글로 둠")):
        n_ok = sum(old_switch(det, k, mode) == (mode == "en") for k, _ in pairs)
        print(f"    {mode} 모드 {want}: {pct(n_ok, len(pairs))}")
    print("  Shift가 이어진 키:")
    for mode, want in (("en", "한국어로 바꿈"), ("ko", "한글로 둠")):
        before = sum(old_switch(det, s, mode) == (mode == "en") for _, s in pairs)
        after = sum(det.predict(s, mode).switch == (mode == "en") for _, s in pairs)
        print(f"    {mode} 모드 {want}: {pct(before, len(pairs))} -> {pct(after, len(pairs))}")

    # 영어: QWERTOP 대문자로 시작해 대문자가 이어지는 토큰 (되돌리면 모양이 바뀌는 것)
    base = [w for w in en if w.isalpha() and 2 <= len(w) <= 10]
    forms: list[str] = []
    for w in base:
        forms.append(w.upper())
    for w in rng.sample(base, 6000):
        forms.append(w[0].upper() + w[1:-1] + w[-1].upper() if len(w) > 2 else w.upper())  # 처음과 끝만 대문자
    for a, b in zip(rng.sample(base, 4000), rng.sample(base, 4000)):
        forms.append(a + b.capitalize())  # camelCase
        forms.append(a.capitalize() + b.upper())
    affected = sorted({f for f in forms if unstick_shift(f) != f})
    print(f"\n[영어] 대문자가 든 토큰 {len(set(forms))}개 중 Shift를 뗀 키와 달라지는 {len(affected)}개 (QWERTOP 대문자 + 이어진 대문자)")
    for mode, label in (("en", "영문 모드에서 그대로 둠"), ("ko", "한글 모드에서 영어로 바꿈")):
        keep = mode == "en"
        before = sum(old_switch(det, k, mode) != keep for k in affected)
        after = sum(det.predict(k, mode).switch != keep for k in affected)
        print(f"  {label}: {pct(before, len(affected))} -> {pct(after, len(affected))}")
    flipped = [k for k in affected if old_switch(det, k, "en") != det.predict(k, "en").switch]
    print(f"  영문 모드에서 판정이 달라진 토큰 {len(flipped)}개  예: {' '.join(flipped[:15])}")
    flipped = [k for k in affected if old_switch(det, k, "ko") != det.predict(k, "ko").switch]
    print(f"  한글 모드에서 판정이 달라진 토큰 {len(flipped)}개  예: {' '.join(flipped[:15])}")
    named = ["TODO", "REST", "README", "TEST", "ERROR", "POST", "PUT", "PATH", "OK", "OS", "QA", "TTL", "TTS", "PR", "PDF",
             "PNG", "TLS", "WIP", "TBD", "EOF", "ETA", "RGB", "WARN", "OAuth", "PUBLIC", "ROOT", "WEB", "TCP", "TypeScript"]
    print("  자주 쓰는 약어 (영문 모드에서 바꾸면 안 되는 것 / 한글 모드에서 영어로 바꿔야 하는 것):")
    bad_en = [k for k in named if det.predict(k, "en").switch]
    miss_ko = [k for k in named if not det.predict(k, "ko").switch]
    old_miss_ko = [k for k in named if not old_switch(det, k, "ko")]
    print(f"    영문 모드에서 잘못 바뀜: {bad_en or '없음'}")
    print(f"    한글 모드에서 영어로 안 바뀜: 전 {old_miss_ko or '없음'} -> 후 {miss_ko or '없음'}")


if __name__ == "__main__":
    main()
