#!/usr/bin/env python3
"""단어 빈도 목록으로 언어 모델과 결정 트리를 학습하고 평가함.

샘플은 (키 입력, 입력 모드, 의도한 언어)임. 단어를 올바른 모드로 친 샘플은 전부 넣고,
잘못된 모드로 친 샘플은 --wrong-mode-rate 비율만 넣음. 그래서 모델은 근거가 약하면 현재 모드를 유지함.
"""
from __future__ import annotations

import argparse
import hashlib
import random
import re
import string
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from autolang import tree  # noqa: E402
from autolang.detector import Detector, Mode  # noqa: E402
from autolang.engine import en_to_ko, ko_to_en  # noqa: E402
from autolang.features import LanguageModels, extract  # noqa: E402
from autolang.lexicon import Lexicon  # noqa: E402
from autolang.lm import CharNgram  # noqa: E402
from autolang.prefix import fit_prefix  # noqa: E402

KO_WORD = re.compile(r"[가-힣]+")
KO_TOKEN = re.compile(r"[가-힣ㄱ-ㅣ]+")  # 자모가 섞인 구어체 어절까지 (NSMC 등)
EN_WORD = re.compile(r"[a-z]+")

Sample = tuple[str, Mode, int]  # (키 입력, 입력 모드, 한국어를 의도했으면 1)


def load_words(path: Path, pattern: re.Pattern[str]) -> list[str]:
    words = []
    for line in path.read_text(encoding="utf-8").splitlines():
        word = line.split(" ", 1)[0]
        if pattern.fullmatch(word):
            words.append(word)
    return words


def load_ko_words(base: Path, extra: list[Path]) -> list[str]:
    """기본 한국어 목록 뒤에 추가 목록의 새 어절을 붙임."""
    words = load_words(base, KO_WORD)
    seen = set(words)
    for path in extra:
        for w in load_words(path, KO_TOKEN):
            if w not in seen:
                seen.add(w)
                words.append(w)
    return words


# 손으로 고른 평가용 개발 용어. 벤치마크(scripts/bench_cases.py)와 CASES에서 씀. 학습 데이터에서는 뺌
DEV_EVAL = ["typesafe", "jev", "kubectl", "useState", "npm", "pnpm", "tsx", "nginx", "vite", "zod", "localhost",
            "async", "await", "github", "docker", "pytest", "uvicorn", "webpack", "eslint", "tailwind", "supabase",
            "redis", "grep", "sudo", "chmod", "json", "yaml", "README", "TODO", "macOS", "iPhone", "API", "URL", "CLI",
            "SDK", "gitignore", "monorepo", "refactor", "codegen", "kwargs"]


def load_counts_file(path: Path, pattern: re.Pattern[str]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        word, _, n = line.partition(" ")
        if pattern.fullmatch(word) and n.isdigit():
            counts[word] = int(n)
    return counts


def load_en_words(
    base: Path, extra: list[Path], ko_words: list[str], min_count: int = 4, min_len: int = 3
) -> list[str]:
    """기본 영어 목록 뒤에 추가 목록(개발 용어 등)의 새 단어를 붙임.

    빈도가 min_count 미만이거나 min_len 글자보다 짧은 단어, 한글 모드로 치면 한국어 단어가 되는 단어(go -> 해),
    평가용 용어(DEV_EVAL, CASES)는 뺌. 두 글자 토큰(sh, py, uu)은 한글 모드에서 채팅 자모(ㄴㄴ, ㅅㅅ)와
    모양이 같아서 기본으로 뺌.
    """
    words = load_words(base, EN_WORD)
    seen = set(words)
    ko_vocab = set(ko_words)
    held = {w.lower() for w in DEV_EVAL} | {k.lower() for _, _, keys in CASES.values() for k in keys}
    for path in extra:
        for w, n in load_counts_file(path, EN_WORD).items():
            if n >= min_count and len(w) >= min_len and w not in seen and w not in held and en_to_ko(w) not in ko_vocab:
                seen.add(w)
                words.append(w)
    return words


def bucket(word: str) -> int:
    return int(hashlib.md5(word.encode("utf-8")).hexdigest(), 16) % 10


def split(words: list[str]) -> tuple[list[str], list[str], list[str]]:
    """언어 모델 60% / 트리 학습 20% / 평가 20%."""
    lm, train, test = [], [], []
    for w in words:
        b = bucket(w)
        (lm if b < 6 else train if b < 8 else test).append(w)
    return lm, train, test


def noise_strings(n: int, en_vocab: set[str], ko_vocab: set[str], rng: random.Random) -> list[str]:
    out: list[str] = []
    while len(out) < n:
        s = "".join(rng.choice(string.ascii_lowercase) for _ in range(rng.randint(2, 8)))
        if s not in en_vocab and en_to_ko(s) not in ko_vocab:
            out.append(s)
    return out


def word_keys(ko_words: list[str], en_words: list[str], rng: random.Random) -> list[tuple[str, int]]:
    out = [(ko_to_en(w), 1) for w in ko_words]
    out += [(w.capitalize() if rng.random() < 0.2 else w, 0) for w in en_words]
    return out


def train_samples(
    words: list[tuple[str, int]], noise: list[str], wrong_rate: float, rng: random.Random
) -> list[Sample]:
    samples: list[Sample] = []
    for keys, label in words:
        right: Mode = "ko" if label else "en"
        wrong: Mode = "en" if label else "ko"
        samples.append((keys, right, label))
        if rng.random() < wrong_rate:
            samples.append((keys, wrong, label))
    # 어느 언어도 아닌 문자열은 현재 모드를 유지하도록 학습함
    for s in noise:
        mode: Mode = rng.choice(("en", "ko"))
        samples.append((s, mode, int(mode == "ko")))
    return samples


def evaluate(det: Detector, words: list[tuple[str, int]], noise: list[str]) -> None:
    """모드마다 (올바른 모드로 친 단어를 유지한 비율, 무작위 문자열을 유지한 비율, 잘못된 모드로 친 단어를 바꾼 비율)."""
    for mode in ("en", "ko"):
        label = int(mode == "ko")
        right = [k for k, y in words if y == label]
        wrong = [k for k, y in words if y != label]
        stay_right = sum(not det.predict(k, mode).switch for k in right) / len(right)
        stay_noise = sum(not det.predict(k, mode).switch for k in noise) / len(noise)
        switch_wrong = sum(det.predict(k, mode).switch for k in wrong) / len(wrong)
        print(
            f"  mode={mode}: keep {'EN' if mode == 'en' else 'KO'} words {stay_right:.4f} (n={len(right)})"
            f"  keep noise {stay_noise:.4f} (n={len(noise)})"
            f"  switch {'KO' if mode == 'en' else 'EN'} words {switch_wrong:.4f} (n={len(wrong)})"
        )


# (입력 모드, 의도한 언어, 키 입력)
CASES: dict[str, tuple[Mode, Mode, list[str]]] = {
    "en mode, keep chat-like keys": ("en", "en", ["zz", "zzz", "gg", "dd", "ss", "bb"]),
    "ko mode, keep chat jamo": ("ko", "ko", ["zz", "zzz", "zzzzz", "gg", "dd", "ss", "bb", "nn", "dz", "fd", "rr",
                                             "ee", "rt", "tt", "g", "gee"]),
    "en mode, keep English/dev terms": ("en", "en", ["typesafe", "jev", "kubectl", "useState", "npm", "cd", "ts",
                                                     "ls", "we", "at", "localhost", "hello"]),
    "ko mode, keep Korean": ("ko", "ko", ["dkssud", "gksrmf", "rkatkgkqslek", "tkfkd", "rmsid", "go", "rk"]),
    "en mode, switch to ko": ("en", "ko", ["dkssud", "gksrmf", "rkatkgkqslek", "tkfkd", "rmsid", "dlrjs"]),
    "ko mode, switch to en": ("ko", "en", ["typesafe", "kubectl", "useState", "localhost", "hello", "async",
                                           "function", "github"]),
    "en mode, keep short ambiguous": ("en", "en", ["go", "rk", "dk"]),
}


def evaluate_cases(det: Detector) -> None:
    for name, (mode, want, keys) in CASES.items():
        preds = [det.predict(k, mode) for k in keys]
        miss = " ".join(f"{p.keys}({p.p_ko:.2f})" for p in preds if p.intended != want)
        ok = sum(p.intended == want for p in preds)
        print(f"  {name}: {ok}/{len(keys)}" + (f"  miss: {miss}" if miss else ""))


def fit_detector(
    ko_words: list[str],
    en_words: list[str],
    *,
    depth: int = 7,
    min_leaf: int = 20,
    wrong_rate: float = 0.2,
    switch_at: float = 0.8,
    seed: int = 0,
) -> tuple[Detector, list[tuple[str, int]], list[str], int]:
    """언어 모델과 트리를 학습해 (판별기, 평가 단어, 평가용 임의 문자열, 학습 샘플 수)를 돌려줌."""
    ko_lm, ko_train, ko_test = split(ko_words)
    en_lm, en_train, en_test = split(en_words)
    lms = LanguageModels(
        en_keys=CharNgram(3).fit(en_lm),
        ko_keys=CharNgram(3).fit(ko_to_en(w) for w in ko_lm),
        ko_syllables=CharNgram(2, lambdas=(0.3, 0.7)).fit(ko_lm),
    )
    rng = random.Random(seed)
    en_vocab, ko_vocab = set(en_words), set(ko_words)
    train_words = word_keys(ko_train, en_train, rng)
    train_noise = noise_strings(len(en_train) // 5, en_vocab, ko_vocab, rng)
    train = train_samples(train_words, train_noise, wrong_rate, rng)
    test_words = word_keys(ko_test, en_test, rng)
    test_noise = noise_strings(len(en_test) // 5, en_vocab, ko_vocab, rng)

    X = [extract(keys, lms, mode) for keys, mode, _ in train]
    y = [label for _, _, label in train]
    root = tree.fit(X, y, max_depth=depth, min_leaf=min_leaf)
    return Detector(lms, root, switch_at=switch_at), test_words, test_noise, len(train)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--ko", type=Path, default=ROOT / "data/ko/ko_50k.txt")
    ap.add_argument("--en", type=Path, default=ROOT / "data/en/en_50k.txt")
    ap.add_argument(
        "--extra-ko", type=Path, action="append",
        help="추가 한국어 어절 목록 (여러 번 지정 가능). 기본: data/ko/nsmc_words.txt",
    )
    ap.add_argument("--no-extra-ko", action="store_true", help="추가 한국어 목록을 쓰지 않음 (비교용)")
    ap.add_argument(
        "--extra-en", type=Path, action="append",
        help="추가 영어 단어 목록 (여러 번 지정 가능). 기본: data/en/dev_words.txt",
    )
    ap.add_argument("--no-extra-en", action="store_true", help="추가 영어 목록을 쓰지 않음 (비교용)")
    ap.add_argument("--extra-en-min-count", type=int, default=4)
    ap.add_argument("--out", type=Path, default=ROOT / "models/detector.json")
    ap.add_argument("--depth", type=int, default=7)
    ap.add_argument("--min-leaf", type=int, default=20)
    ap.add_argument("--wrong-mode-rate", type=float, default=0.2, help="잘못된 모드로 친 샘플을 넣을 비율")
    ap.add_argument("--switch-at", type=float, default=0.8)
    ap.add_argument("--seed", type=int, default=0)
    ap.add_argument("--quiet", action="store_true", help="트리 구조를 출력하지 않음")
    ap.add_argument("--no-prefix", action="store_true", help="치는 중 바꾸기용 앞부분 트리를 만들지 않음 (autolang/prefix.py)")
    args = ap.parse_args()

    extra = [] if args.no_extra_ko else args.extra_ko or [ROOT / "data/ko/nsmc_words.txt"]
    ko_words = load_ko_words(args.ko, extra)
    extra_en = [] if args.no_extra_en else args.extra_en or [ROOT / "data/en/dev_words.txt"]
    en_words = load_en_words(args.en, extra_en, ko_words, args.extra_en_min_count)
    base_en = set(load_words(args.en, EN_WORD))
    print(f"words: ko={len(ko_words)} en={len(en_words)} (extra {len(en_words) - len(base_en)})")
    t0 = time.time()
    det, test_words, test_noise, n_train = fit_detector(
        ko_words, en_words, depth=args.depth, min_leaf=args.min_leaf,
        wrong_rate=args.wrong_mode_rate, switch_at=args.switch_at, seed=args.seed,
    )
    print(f"trained on {n_train} samples in {time.time() - t0:.1f}s")

    if not args.quiet:
        print(det.describe())
    print("test (base word lists):")
    evaluate(det, [(k, y) for k, y in test_words if y or k.lower() in base_en], test_noise)
    dev_test = [k for k, y in test_words if not y and k.lower() not in base_en]
    if dev_test:
        print(f"  extra en test words: ko mode switch {sum(det.predict(k, 'ko').switch for k in dev_test) / len(dev_test):.4f}"
              f"  en mode keep {sum(not det.predict(k, 'en').switch for k in dev_test) / len(dev_test):.4f}"
              f" (n={len(dev_test)})")
    held = [w for w in DEV_EVAL]
    miss = [w for w in held if not det.predict(w, "ko").switch]
    print(f"  held-out dev terms: ko mode switch {1 - len(miss) / len(held):.3f}"
          f"  en mode keep {sum(not det.predict(w, 'en').switch for w in held) / len(held):.3f}  ko misses: {' '.join(miss)}")
    print("cases:")
    evaluate_cases(det)
    # 사전은 평가용으로 뺀 단어와 개발 용어(DEV_EVAL: API, URL 등)까지 모두 넣어 만듦. 사전 규칙의 오탐은 scripts/eval_mixed.py가 따로 잼
    det.lexicon = Lexicon.build(
        en_words + DEV_EVAL, ko_words,
        ko_counts=load_counts_file(args.ko, KO_WORD), en_counts=load_counts_file(args.en, EN_WORD),
        chat_counts=load_counts_file(extra[0], KO_TOKEN) if extra else None,
    )
    print(f"lexicon: english={len(det.lexicon.english)} chat={len(det.lexicon.chat)} tails={len(det.lexicon.tail_keys)}"
          f" short_ko={len(det.lexicon.short_ko)} short_en={len(det.lexicon.short_en)} free_stems={len(det.lexicon.free_stems)} dev_abbr={len(det.lexicon.dev_abbr)}")
    if not args.no_prefix:
        t0 = time.time()
        _, ko_tr, _ = split(ko_words)
        _, en_tr, _ = split(en_words)
        noise = noise_strings(4800, set(en_words), set(ko_words), random.Random(args.seed + 1))
        fit_prefix(det, ko_tr, en_tr, noise, seed=args.seed)
        print(f"prefix tree (typing-time switch) trained in {time.time() - t0:.1f}s")
    det.save(args.out)
    print(f"saved {args.out} ({args.out.stat().st_size / 1e6:.1f} MB)")


if __name__ == "__main__":
    main()
