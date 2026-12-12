#!/usr/bin/env python3
"""학습된 판별기로 예시 입력을 판정함.

    python3 scripts/demo.py                    # 기본 예시를 두 모드에서 판정
    python3 scripts/demo.py --mode ko zz gg    # 한글 모드에서 친 키
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from autolang.detector import Detector  # noqa: E402

DEFAULT_CASES = ["typesafe", "jev", "kubectl", "cd", "hello", "dkssud", "gksrmf", "rkatkgkqslek", "zz", "gg", "go"]

if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--mode", choices=["en", "ko"], help="키를 칠 때의 입력 모드. 생략하면 두 모드 모두")
    ap.add_argument("keys", nargs="*")
    args = ap.parse_args()
    det = Detector.load(ROOT / "models/detector.json")
    for mode in [args.mode] if args.mode else ["en", "ko"]:
        for keys in args.keys or DEFAULT_CASES:
            p = det.predict(keys, mode)
            shown = p.ko_text if mode == "ko" else keys
            action = f"switch -> {p.text}" if p.switch else "keep"
            print(f"[{mode}] {shown:<14} P(KO)={p.p_ko:.3f}  {action}")
