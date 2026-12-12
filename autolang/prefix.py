"""치는 중인 단어의 앞부분을 판정하는 트리를 학습함 (치는 중 바꾸기).

단어 끝에서 쓰는 트리는 완성된 단어로만 학습해서, 언어 모델 점수에 끝 기호가 들어가고 `믿ㅇ`(aled)처럼 음절 중간에서
멈춘 앞부분을 낯설게 봄. 그래서 앞부분 전용 특징(features.extract_prefix)으로 트리를 따로 학습함.

정답은 그 단어를 끝까지 쳤을 때 판정기가 내리는 결정(Detector.word_switch)임. 진짜 언어 대신 이것을 쓰는 까닭:
치는 중에 바꾼 결정이 단어 끝 결정과 어긋나면 화면이 바뀌었다 되돌아가므로, 단어 끝 결정을 앞당겨 맞히는 것이 목표임.
학습 분할(train.split의 트리 학습 20%) 단어, 임의 문자열, 채팅 자모를 두 모드로 치고, 단어마다 길이 3 이상의 앞부분을
몇 개 골라 씀 (끝까지 친 단어 자체도 포함: 마지막 글자를 친 순간에도 판정하기 때문).
"""
from __future__ import annotations

import random
import re

from . import tree
from .detector import Detector, Mode
from .engine import ko_to_en
from .features import extract_prefix

MIN_KEYS = 3
_JAMO = re.compile(r"[ㄱ-ㅣ]")


def prefix_samples(
    det: Detector, words: list[tuple[str, Mode]], rng: random.Random, per_word: int
) -> list[tuple[str, Mode, int]]:
    out = []
    for keys, mode in words:
        lengths = list(range(MIN_KEYS, len(keys) + 1))
        if not lengths:
            continue
        intended_ko = int((mode == "ko") != det.word_switch(keys, mode))
        for k in rng.sample(lengths, min(per_word, len(lengths))):
            out.append((keys[:k], mode, intended_ko))
    return out


def fit_prefix(
    det: Detector,
    ko_words: list[str],
    en_words: list[str],
    noise: list[str],
    *,
    n_words: int = 24000,
    per_word: int = 3,
    chat_repeat: int = 5,
    depth: int = 10,
    min_leaf: int = 40,
    seed: int = 0,
) -> tree.Node:
    """det.prefix_root를 학습해 넣고 돌려줌. ko_words, en_words는 트리 학습 분할 단어."""
    rng = random.Random(seed)
    ko_keys = [ko_to_en(w) for w in ko_words]
    pool = rng.sample(ko_keys, min(n_words, len(ko_keys))) + rng.sample(en_words, min(n_words, len(en_words)))
    words: list[tuple[str, Mode]] = [(w, m) for w in pool + noise for m in ("en", "ko")]
    chat = [ko_to_en(w) for w in ko_words if all(_JAMO.match(c) for c in w)]
    words += [(k, "ko") for k in chat] * chat_repeat
    samples = prefix_samples(det, words, rng, per_word)
    X = [extract_prefix(k, det.lms, m, det.lexicon.english_prefix(k) if det.lexicon else False) for k, m, _ in samples]
    y = [label for *_, label in samples]
    det.prefix_root = tree.fit(X, y, max_depth=depth, min_leaf=min_leaf)
    return det.prefix_root
