#!/usr/bin/env python3
"""영어 + 조사 분리와 한글 모드 영어 단어 판정(autolang/lexicon.py)을 보류 데이터로 측정함.

    python3 scripts/eval_mixed.py

사전은 단어의 80%(언어 모델 + 트리 학습 몫)로만 만들고, 나머지 20%(사전에 없는 단어)로 오탐을 잼.
- 재현율: 사전에 있는 영어 앞부분 + 조사/어미를 한 토큰으로 쳤을 때 (앞부분, 꼬리)로 나누는 비율
- 오탐: 사전에 없는 영어 단어, 한국어 단어를 쳤을 때 잘못 나누거나 영어로 바꾸는 비율
"""
from __future__ import annotations

import argparse
import random
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402

from autolang.detector import Detector  # noqa: E402
from autolang.engine import en_to_ko, ko_to_en  # noqa: E402
from autolang.features import is_loose_consonant, is_loose_jamo  # noqa: E402
from autolang.lexicon import SHORT_EN_MAX_KEYS, SHORT_EN_MIN_COUNT, SHORT_EN_MIN_KEYS, SHORT_KO_MAX_KEYS, Lexicon  # noqa: E402

SYL = re.compile(r"[가-힣]+")


def pct(n: int, d: int) -> str:
    return f"{n / max(d, 1):.4f} ({n}/{d})"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", type=Path, default=ROOT / "models/detector.json")
    ap.add_argument("--n", type=int, default=4000)
    args = ap.parse_args()
    rng = random.Random(9)
    det = Detector.load(args.model)

    ko = train.load_ko_words(ROOT / "data/ko/ko_50k.txt", [ROOT / "data/ko/nsmc_words.txt"])
    en = train.load_en_words(ROOT / "data/en/en_50k.txt", [ROOT / "data/en/dev_words.txt"], ko, 4)
    ko_lm, ko_tr, ko_te = train.split(ko)
    en_lm, en_tr, en_te = train.split(en)
    lex = Lexicon.build(en_lm + en_tr, ko_lm + ko_tr)
    print(f"사전: 영어 {len(lex.english)}개, 채팅 자모 {len(lex.chat)}개, 꼬리 {len(lex.tails)}개 (보류 20%는 사전에서 뺌)")

    # 1. 재현율: 사전 단어 + 꼬리
    stems = [w for w in en_lm + en_tr if 3 <= len(w) <= 10 and w.isalpha()]
    sample = rng.sample(stems, min(args.n, len(stems)))
    tails = list(lex.tail_keys)
    print("\n[재현율] 사전의 영어 단어 + 조사/어미 키를 한 토큰으로 침 (앞부분, 꼬리로 나누면 성공)")
    for mode in ("en", "ko"):
        ok, miss = 0, []
        for w in sample:
            t = rng.choice(tails)
            sp = lex.split(w + t, mode, det)
            if sp is not None and sp.stem == w and sp.tail == t:
                ok += 1
            else:
                miss.append((w, t))
        shown = " ".join(f"{w}+{t}" for w, t in miss[:10])
        print(f"  {mode} 모드: {pct(ok, len(sample))}   못 나눔 예: {shown}")

    # 2. 오탐
    print("\n[오탐] 잘못 나누는 비율 (낮을수록 좋음)")
    en_unseen = [w for w in en_te if len(w) >= 4 and w.lower() not in lex.english]
    for mode in ("en", "ko"):
        bad = [w for w in en_unseen if lex.split(w, mode, det)]
        print(f"  사전에 없는 영어 단어를 {mode} 모드로: {pct(len(bad), len(en_unseen))}  예: {' '.join(bad[:12])}")
    counts = train.load_counts_file(ROOT / "data/en/en_50k.txt", train.EN_WORD)
    total = sum(counts.get(w, 0) for w in en_unseen)
    for mode in ("en", "ko"):
        bad_w = sum(counts.get(w, 0) for w in en_unseen if lex.split(w, mode, det))
        print(f"  (사용 빈도로 가중, {mode} 모드) {bad_w / max(total, 1):.4f}")
    ko_keys = [(w, ko_to_en(w)) for w in ko_te if SYL.fullmatch(w) and len(w) >= 2]
    for mode in ("ko", "en"):
        bad = [w for w, k in ko_keys if lex.split(k, mode, det)]
        print(f"  보류 한국어 단어를 {mode} 모드로 친 키: {pct(len(bad), len(ko_keys))}  예: {' '.join(bad[:12])}")

    # 3. 한글 모드의 영어 단어
    print("\n[한글 모드 영어 단어] 사전 단어를 한글 모드로 쳤을 때 영어로 바꾸는 비율 (트리만 -> 사전 규칙 함께)")
    words = [w for w in en_lm + en_tr if 2 <= len(w) <= 8 and w.isalpha()]

    def loose_kind(w: str) -> str:
        loose = [c for c in en_to_ko(w) if is_loose_jamo(c)]
        if not loose:
            return "온전한 한글"
        return "낱자음만" if all(is_loose_consonant(c) for c in loose) else "낱모음 포함"

    for kind in ("낱모음 포함", "낱자음만", "온전한 한글"):
        pool = [w for w in words if loose_kind(w) == kind]
        for lo, hi in ((2, 2), (3, 3), (4, 5), (6, 8)):
            sub = [w for w in pool if lo <= len(w) <= hi]
            if sub:
                t = sum(det.predict(w, "ko").switch for w in sub)
                b = sum(det.predict(w, "ko").switch or lex.english_only(w, "ko") for w in sub)
                print(f"  {kind} {lo}~{hi}글자 n={len(sub)}: {t / len(sub):.3f} -> {b / len(sub):.3f}")

    print("\n[한글 모드 오탐] 한국어를 한글 모드로 쳤을 때 영어로 잘못 바꾸는 비율")
    rare = train.load_words(ROOT / "data/ko/nsmc_rare.txt", train.KO_TOKEN)
    groups = (
        ("낱자모가 든 보류 어절", [w for w in ko_te if any(is_loose_jamo(c) for c in w)]),
        ("자모만 있는 보류 어절", [w for w in ko_te if w and all(is_loose_jamo(c) for c in w)]),
        ("학습에 안 쓴 희귀 자모만 어절", [w for w in rare if w and all(is_loose_jamo(c) for c in w)]),
        ("학습에 안 쓴 희귀 음절+자모 어절", [w for w in rare if any(is_loose_jamo(c) for c in w) and SYL.search(w)]),
        ("온전한 한글 보류 어절", [w for w in ko_te if SYL.fullmatch(w)]),
    )
    for name, ws in groups:
        bad = [w for w in ws if lex.english_only(ko_to_en(w), "ko")]
        print(f"  {name}: {pct(len(bad), len(ws))}  예: {' '.join(bad[:12])}")
    clash = [w for w in lex.chat if lex.english_only(ko_to_en(w), "ko")]
    print(f"  사전 채팅 자모 {len(lex.chat)}개 중 영어로 바꾸는 것: {len(clash)}개 {' '.join(clash[:12])}")

    # 4. 영문 모드로 친 짧은 한국어 단어 (배포 사전: 모든 단어와 빈도로 만든 것)
    prod = det.lexicon
    if prod is not None and prod.short_ko:
        groups = (("키 3개 이하", 1, 3), ("키 4개", 4, 4))
        print(f"\n[영문 모드 짧은 한국어 단어] 키 {SHORT_KO_MAX_KEYS}개 이하 한국어 단어를 영문 모드로 쳤을 때 바꾸는 비율 (빈도 가중), 목록 {len(prod.short_ko)}개")
        nsmc = train.load_counts_file(ROOT / "data/ko/nsmc_words.txt", train.KO_WORD)
        corpora = (("자막(선택에 쓴 말뭉치)", train.load_counts_file(ROOT / "data/ko/ko_50k.txt", train.KO_WORD)),
                   ("NSMC 영화 리뷰(선택에 안 쓴 말뭉치)", nsmc))
        for name, counts in corpora:
            for label, lo, hi in groups:
                short = {w: c for w, c in counts.items() if lo <= len(ko_to_en(w)) <= hi}
                tot = sum(short.values())
                tree = sum(c for w, c in short.items() if det.predict(ko_to_en(w), "en").switch)
                both = sum(c for w, c in short.items()
                           if det.predict(ko_to_en(w), "en").switch or prod.short_korean(ko_to_en(w), "en"))
                print(f"  {name} {label}: 전체 토큰의 {tot / sum(counts.values()):.1%}, 트리만 {tree / tot:.3f} -> 함께 {both / tot:.3f}")
        en_c = train.load_counts_file(ROOT / "data/en/en_50k.txt", train.EN_WORD)
        dev_c = train.load_counts_file(ROOT / "data/en/dev_words.txt", train.EN_WORD)
        for label, lo, hi in groups:
            keys = [k for k in prod.short_ko if lo <= len(k) <= hi]
            hij = sum(en_c.get(k.lower(), 0) for k in keys)
            print(f"  {label} {len(keys)}개: 영어 자막 토큰 중 잘못 바뀌는 비율 {hij / sum(en_c.values()):.5f} ({hij}/{sum(en_c.values())})")
            hits = {k: dev_c.get(k.lower(), 0) for k in keys if dev_c.get(k.lower(), 0)}
            print(f"    개발 용어 사전(Homebrew, Linguist) 토큰 중: {sum(hits.values()) / sum(dev_c.values()):.5f}  많은 순: "
                  + " ".join(f"{k}({v})" for k, v in sorted(hits.items(), key=lambda kv: -kv[1])[:8]))

    # 5. 한글 모드로 친 짧은 영어 단어 (ci=챠, the=솓): 목록은 한국어 단어의 80%로만 만들고, 보류 20%와 희귀 어절로 오탐을 잼
    en_c = train.load_counts_file(ROOT / "data/en/en_50k.txt", train.EN_WORD)
    keys = Lexicon.short_english_keys(en_c, ko_lm + ko_tr)
    short_en = {k: c for k, c in en_c.items() if SHORT_EN_MIN_KEYS <= len(k) <= SHORT_EN_MAX_KEYS}
    tot = sum(short_en.values())
    tree = sum(c for k, c in short_en.items() if det.predict(k, "ko").switch)
    both = sum(c for k, c in short_en.items() if det.predict(k, "ko").switch or k in keys)
    print(f"\n[한글 모드 짧은 영어 단어] 목록 {len(keys)}개 (한글로 읽은 것이 한국어 목록에 없고 영어 자막 {SHORT_EN_MIN_COUNT}회 이상)")
    print(f"  영어 자막의 키 {SHORT_EN_MIN_KEYS}~{SHORT_EN_MAX_KEYS}개 영어 토큰을 한글 모드로 쳤을 때 영어로 되돌리는 비율 (빈도 가중): 트리만 {tree / tot:.3f} -> 함께 {both / tot:.3f}")
    fire = sorted(keys, key=lambda k: -en_c[k])[:12]
    print("  많은 순: " + " ".join(f"{k}({en_to_ko(k)})" for k in fire))
    rare_ok = [w for w in train.load_words(ROOT / "data/ko/nsmc_rare.txt", train.KO_TOKEN) if SYL.fullmatch(w)]
    for name, ws in (("온전한 한글 보류 어절", [w for w in ko_te if SYL.fullmatch(w)]),
                     ("학습에 안 쓴 희귀 어절", rare_ok)):
        ws = [w for w in ws if SHORT_EN_MIN_KEYS <= len(ko_to_en(w)) <= SHORT_EN_MAX_KEYS]
        bad = [w for w in ws if ko_to_en(w) in keys and not det.predict(ko_to_en(w), "ko").switch]
        print(f"  오탐 {name}(키 {SHORT_EN_MIN_KEYS}~{SHORT_EN_MAX_KEYS}개): {pct(len(bad), len(ws))}  예: {' '.join(bad[:12])}")

if __name__ == "__main__":
    main()
