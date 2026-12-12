#!/usr/bin/env python3
"""치는 중 바꾸기를 앱과 같은 Session 경로(`autolang batch`)로 켜고 끈 결과를, 사용자가 의도한 글자(정답) 기준으로 비교함.

    cd mac && xcrun swift build -c release --product autolang && cd ..
    python3 scripts/eval_typing_switch.py

모두 학습에 쓰지 않은 입력임 (평가 분할 단어, NSMC 희귀 어절, 평가 분할 단어로 만든 오타·영어 + 조사·덩어리).
지표:
  정확도      단어 끝까지 친 뒤 입력칸 글자가 정답과 같은 비율 (끔 -> 켬)
  치는 중     치는 중에 바뀌고 끝까지 그 언어로 남은 비율, 그때 단어 끝보다 몇 글자 먼저 바뀌었는지
  되돌아감    치는 중에 바뀌었다가 단어 끝에서 처음 모습으로 돌아간 비율 (화면이 깜박인 것)
NSMC 리뷰는 원문 앞 4만 줄의 어절을 나온 횟수만큼 셈.
"""
from __future__ import annotations

import argparse
import random
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402
from eval_shape import typo  # noqa: E402

from autolang.engine import en_to_ko, ko_to_en  # noqa: E402
from autolang.lexicon import DEFAULT_TAILS  # noqa: E402

JAMO = re.compile(r"[ㄱ-ㅣ]")


def run(bin_: Path, model: Path, cases: list[tuple[str, str]], on: bool, min_keys: int = 3) -> list[tuple[str, int]]:
    """cases: (모드, 키). 돌려주는 값: (결과 글자, 치는 중에 바꾼 키 수)."""
    inp = "".join(f"{m}\t{k}\n" for m, k in cases)
    out = subprocess.run([str(bin_), "--model", str(model), "--typing-switch", "on" if on else "off",
                          "--typing-min-keys", str(min_keys), "batch"],
                         input=inp, capture_output=True, text=True, check=True).stdout
    rows = [line.split("\t") for line in out.splitlines()]
    assert len(rows) == len(cases), (len(rows), len(cases))
    return [(r[0], int(r[1])) for r in rows]


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", type=Path, default=ROOT / "models/detector.json")
    ap.add_argument("--bin", type=Path, default=ROOT / "mac/.build/release/autolang")
    ap.add_argument("--n", type=int, default=3000)
    ap.add_argument("--min-keys", type=int, default=3, help="치는 중에 바꾸는 가장 짧은 앞부분 (Session.typingSwitchMinKeys)")
    args = ap.parse_args()
    rng = random.Random(1)

    ko = train.load_ko_words(ROOT / "data/ko/ko_50k.txt", [ROOT / "data/ko/nsmc_words.txt"])
    en = train.load_en_words(ROOT / "data/en/en_50k.txt", [ROOT / "data/en/dev_words.txt"], ko)
    base_en = set(train.load_words(ROOT / "data/en/en_50k.txt", train.EN_WORD))
    _, _, ko_te = train.split(ko)
    _, _, en_te = train.split(en)
    kw = rng.sample([w for w in ko_te if not JAMO.search(w)], args.n)
    ew = rng.sample([w for w in en_te if w in base_en], args.n)
    dv = rng.sample([w for w in en_te if w not in base_en], args.n // 2)
    rare = train.load_words(ROOT / "data/ko/nsmc_rare.txt", train.KO_TOKEN)
    chat = sorted({w for w in rare if all(JAMO.match(c) for c in w)})
    tok: Counter[str] = Counter()
    for line in (ROOT / "data/nsmc/ratings.txt").read_text(encoding="utf-8").splitlines()[1:40001]:
        parts = line.split("\t")
        if len(parts) >= 2:
            tok.update(re.findall(r"[가-힣ㄱ-ㅣ]+", parts[1]))
    trng = random.Random(7)
    ko_typos = [(typo(ko_to_en(w), trng, True), w) for w in kw if len(ko_to_en(w)) >= 3]
    en_typos = [(typo(w, trng, True), w) for w in ew if len(w) >= 4]
    tails = [t for t in DEFAULT_TAILS if len(t) <= 3]
    stem_tail = [(w, rng.choice(tails)) for w in rng.sample([w for w in ew if len(w) >= 3], args.n // 2)]
    domains = ["com", "net", "io", "dev", "md", "py", "json"]
    compounds = [(w, rng.choice(domains)) for w in rng.sample(ew, args.n // 3)]

    # (이름, [(모드, 키, 정답, 무게)])
    groups: list[tuple[str, list[tuple[str, str, str, int]]]] = [
        ("Korean word, en mode", [("en", ko_to_en(w), w, 1) for w in kw]),
        ("English word, ko mode", [("ko", w, w, 1) for w in ew]),
        ("dev word, ko mode", [("ko", w, w, 1) for w in dv]),
        ("Korean word, ko mode (keep)", [("ko", ko_to_en(w), w, 1) for w in kw]),
        ("English word, en mode (keep)", [("en", w, w, 1) for w in ew]),
        ("dev word, en mode (keep)", [("en", w, w, 1) for w in dv]),
        ("chat jamo, ko mode (keep)", [("ko", ko_to_en(w), w, 1) for w in chat]),
        ("NSMC review tokens, ko mode (keep)", [("ko", ko_to_en(t), t, c) for t, c in tok.items()]),
        ("Korean typo, en mode", [("en", k, en_to_ko(k), 1) for k, _ in ko_typos]),
        ("Korean typo, ko mode (keep)", [("ko", k, en_to_ko(k), 1) for k, _ in ko_typos]),
        ("English typo, ko mode", [("ko", k, k, 1) for k, _ in en_typos]),
        ("English typo, en mode (keep)", [("en", k, k, 1) for k, _ in en_typos]),
        ("English + particle, en mode", [("en", w + ko_to_en(t), w + t, 1) for w, t in stem_tail]),
        ("English + particle, ko mode", [("ko", w + ko_to_en(t), w + t, 1) for w, t in stem_tail]),
        ("word.ext, ko mode", [("ko", f"{w}.{d}", f"{w}.{d}", 1) for w, d in compounds]),
        ("word.ext, en mode (keep)", [("en", f"{w}.{d}", f"{w}.{d}", 1) for w, d in compounds]),
    ]
    cases = [(m, k) for _, items in groups for m, k, _, _ in items]
    off = run(args.bin, args.model, cases, False)
    on = run(args.bin, args.model, cases, True, args.min_keys)

    print("| group | n | accuracy off -> on | switched while typing | keys early | reverted |")
    print("|---|---|---|---|---|---|")
    i = 0
    for name, items in groups:
        n = acc_off = acc_on = early = rev = 0
        saved = []
        for m, k, truth, w in items:
            (a, _), (b, at) = off[i], on[i]
            i += 1
            n += w
            acc_off += w * (a == truth)
            acc_on += w * (b == truth)
            if at:
                original = k if m == "en" else en_to_ko(k)
                if b == original:
                    rev += w
                else:
                    early += w
                    saved.append(len(k) - at)
        keys_early = f"{sum(saved) / len(saved):.1f}" if saved else "-"
        print(f"| {name} | {n} | {acc_off / n:.4f} -> {acc_on / n:.4f} | {early / n:.3f} | {keys_early} | {rev / n:.4f} |")


if __name__ == "__main__":
    main()
