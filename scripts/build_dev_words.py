#!/usr/bin/env python3
"""개발 용어 빈도 목록을 만듦 (data/en/dev_words.txt, "단어 빈도" 형식).

출처 (scripts/fetch_data.sh가 받음):
- Homebrew formula/cask API (BSD-2-Clause): 패키지 이름, 별칭, 실행 파일 이름, 설명문
- GitHub Linguist languages.yml (MIT): 언어 이름, 별칭, 확장자, 인터프리터

이름과 실행 파일은 2번씩 세서, 설명문에 한 번만 나온 단어보다 먼저 남게 함.
"""
from __future__ import annotations

import json
import re
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "data/dev"
OUT = ROOT / "data/en/dev_words.txt"
LETTERS = re.compile(r"[A-Za-z]+")
NAME_WEIGHT = 2
MIN_COUNT = 2


def tokens(text: str) -> list[str]:
    return [t.lower() for t in LETTERS.findall(text) if len(t) >= 2]


def main() -> None:
    counts: Counter[str] = Counter()

    def names(values: list[str] | None) -> None:
        for v in values or []:
            for t in tokens(v):
                counts[t] += NAME_WEIGHT

    for f in json.loads((SRC / "formula.json").read_text(encoding="utf-8")):
        names([f["name"]] + (f.get("aliases") or []) + (f.get("executables") or []))
        counts.update(tokens(f.get("desc") or ""))
    for c in json.loads((SRC / "cask.json").read_text(encoding="utf-8")):
        names([c["token"]] + (c.get("name") or []))
        counts.update(tokens(c.get("desc") or ""))

    # languages.yml: 맨 앞 칸의 "Name:" 줄과 그 아래 aliases/extensions/interpreters/filenames 목록
    for line in (SRC / "languages.yml").read_text(encoding="utf-8").splitlines():
        if re.match(r"^[^\s#].*:$", line):
            names([line[:-1]])
        elif m := re.match(r'^\s+- "?\.?([^"]+)"?$', line):
            names([m.group(1)])

    kept = [(w, n) for w, n in counts.most_common() if n >= MIN_COUNT]
    OUT.write_text("".join(f"{w} {n}\n" for w, n in kept), encoding="utf-8")
    print(f"wrote {len(kept)} words to {OUT} (from {len(counts)})")


if __name__ == "__main__":
    main()
