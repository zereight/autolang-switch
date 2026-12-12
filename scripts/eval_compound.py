#!/usr/bin/env python3
""".으로 이어진 덩어리(github.com, README.md, 좋다.근데)를 판정하는 방식을 비교함.

    python3 scripts/eval_compound.py

덩어리는 처음부터 끝까지 같은 모드로 쳤다고 보고, 기대 결과는 모든 조각이 의도한 언어인 것임.
- seq:    지금 앱 동작. 조각마다 .에서 판정하고, 바뀌면 이후 조각은 바뀐 모드로 친 것으로 봄
- concat: 조각을 이어 붙인 키열 하나로 처음 모드에서 판정함
- logit:  조각마다 처음 모드에서 판정한 P(KO)의 로짓을 더해 판정함
- seq+concat: seq대로 보여 주다가 덩어리가 끝나면 concat이 확신할 때(0.8 이상) 전체를 그 언어로 다시 씀
- seq+logit:  seq+concat과 같지만 덩어리 판정에 logit을 씀
"""
from __future__ import annotations

import argparse
import math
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


def render(keys: str, lang: str) -> str:
    return en_to_ko(keys) if lang == "ko" else keys


def seq(det: Detector, segs: list[str], mode: str) -> list[str]:
    out = []
    for s in segs:
        p = det.predict(s, mode)
        out.append(render(s, p.intended))
        mode = p.intended
    return out


def joint_lang(p_ko: float, mode: str, switch_at: float) -> str | None:
    """확신하면 그 언어, 아니면 None."""
    if p_ko >= switch_at:
        return "ko"
    if 1 - p_ko >= switch_at:
        return "en"
    return None


def concat(det: Detector, segs: list[str], mode: str) -> list[str]:
    p = det.predict("".join(segs), mode)
    return [render(s, p.intended) for s in segs]


def joint_p_ko(det: Detector, segs: list[str], mode: str) -> float:
    """조각마다 처음 모드에서 낸 P(KO)의 로짓을 더함 (조각을 서로 독립인 증거로 봄)."""
    eps = 1e-4
    z = 0.0
    for s in segs:
        p = min(max(det.predict(s, mode).p_ko, eps), 1 - eps)
        z += math.log(p / (1 - p))
    return 1 / (1 + math.exp(-z))


def logit(det: Detector, segs: list[str], mode: str) -> list[str]:
    lang = joint_lang(joint_p_ko(det, segs, mode), mode, det.switch_at) or mode
    return [render(s, lang) for s in segs]


def seq_logit(det: Detector, segs: list[str], mode: str) -> list[str]:
    shown = seq(det, segs, mode)
    lang = joint_lang(joint_p_ko(det, segs, mode), mode, det.switch_at)
    return [render(s, lang) for s in segs] if lang else shown


def seq_concat(det: Detector, segs: list[str], mode: str) -> list[str]:
    shown = seq(det, segs, mode)
    lang = joint_lang(det.predict("".join(segs), mode).p_ko, mode, det.switch_at)
    return [render(s, lang) for s in segs] if lang else shown


STRATEGIES = {"seq": seq, "concat": concat, "logit": logit, "seq+concat": seq_concat, "seq+logit": seq_logit}


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--n", type=int, default=1500)
    ap.add_argument("--model", type=Path, default=ROOT / "models/detector.json")
    args = ap.parse_args()
    rng = random.Random(5)
    det = Detector.load(args.model)

    ko = train.load_ko_words(ROOT / "data/ko/ko_50k.txt", [ROOT / "data/ko/nsmc_words.txt"])
    en = train.load_words(ROOT / "data/en/en_50k.txt", train.EN_WORD)
    _, _, ko_test = train.split(ko)
    _, _, en_test = train.split(en)
    ko_pool = [w for w in ko_test if 1 <= len(w) <= 5 and not re.search(r"[ㄱ-ㅣ]", w)]
    en_pool = [w for w in en_test if 2 <= len(w) <= 10]
    exts = sorted({m.group(1).lower() for m in re.finditer(r'^\s+- "\.([A-Za-z]{1,5})"$',
                                                            (ROOT / "data/dev/languages.yml").read_text(), re.M)})
    tlds = ["com", "net", "org", "io", "dev", "kr", "co", "app", "ai"]

    groups: dict[str, tuple[str, list[list[str]]]] = {
        "en word.ext": ("en", [[rng.choice(en_pool), rng.choice(exts)] for _ in range(args.n)]),
        "en word.tld": ("en", [[rng.choice(en_pool), rng.choice(tlds)] for _ in range(args.n)]),
        "en word.word": ("en", [[rng.choice(en_pool), rng.choice(en_pool)] for _ in range(args.n)]),
        "dev.ext": ("en", [[w, rng.choice(exts)] for w in train.DEV_EVAL for _ in range(10)]),
        "ko word.word": ("ko", [[ko_to_en(rng.choice(ko_pool)), ko_to_en(rng.choice(ko_pool))]
                                for _ in range(args.n)]),
    }
    print(f"extensions: {len(exts)}  e.g. {' '.join(exts[:12])}")
    names = list(STRATEGIES)
    print("| group | typed in | n | " + " | ".join(names) + " |")
    print("|---|---|---|" + "---|" * len(names))
    for g, (lang, items) in groups.items():
        for mode in ("en", "ko"):
            exp = [[render(s, lang) for s in segs] for segs in items]
            cells = []
            for name in names:
                ok = sum(STRATEGIES[name](det, segs, mode) == e for segs, e in zip(items, exp))
                cells.append(f"{ok / len(items):.3f}")
            print(f"| {g} | {mode} | {len(items)} | " + " | ".join(cells) + " |", flush=True)


if __name__ == "__main__":
    main()
