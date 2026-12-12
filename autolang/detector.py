"""언어 모델 특징 + 결정 트리로, 현재 입력 모드를 유지할지 반대 모드로 바꿀지 판정함."""
from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Literal

from . import tree
from .engine import en_to_ko, unstick_shift
from .features import FEATURE_NAMES, PREFIX_FEATURE_NAMES, LanguageModels, extract, extract_prefix
from .lexicon import Lexicon

Mode = Literal["en", "ko"]


@dataclass(frozen=True)
class Prediction:
    keys: str
    mode: Mode  # 키를 칠 때의 입력 모드
    ko_text: str
    p_ko: float  # 사용자가 한국어를 의도했을 확률
    intended: Mode

    @property
    def switch(self) -> bool:
        return self.intended != self.mode

    @property
    def text(self) -> str:
        return self.ko_text if self.intended == "ko" else self.keys


class Detector:
    def __init__(
        self, lms: LanguageModels, root: tree.Node, switch_at: float = 0.8, lexicon: Lexicon | None = None
    ):
        self.lms = lms
        # 영어 + 조사 분리, 한글 모드 영어 단어 판정에 쓰는 사전 (autolang/lexicon.py). 없으면 트리만 씀
        self.lexicon = lexicon
        self.root = root
        # 반대 모드일 확률이 이 값 이상일 때만 바꿈. 잘못 바꾸는 쪽이 놓치는 쪽보다 비싸므로 높게 둠
        self.switch_at = switch_at
        # 치는 중 바꾸기 (autolang/prefix.py). 없으면(예전 모델) 단어 끝에서만 판정함
        self.prefix_root: tree.Node | None = None
        # 앞부분이 반대 언어일 확률이 이 값 이상이면 치는 중에 바꿈
        self.prefix_switch_at = 0.98
        # 치는 중에 바꾼 단어는, 단어 끝에서 처음 언어일 확률이 이 값 이상일 때만 되돌림
        self.revert_at = 0.8

    def predict(self, keys: str, mode: Mode) -> Prediction:
        p = tree.predict_proba(self.root, extract(keys, self.lms, mode))
        # 쌍자음 뒤에 Shift가 눌린 채 이어 친 글자(soRJ)는 대문자 약어처럼 보여 영어로 기움.
        # Shift를 뗀 키(soRj)로도 판정해서 한국어 쪽이 더 높으면 그 값을 씀
        released = unstick_shift(keys)
        if released != keys:
            p = max(p, tree.predict_proba(self.root, extract(released, self.lms, mode)))
        p_other = 1.0 - p if mode == "ko" else p
        other: Mode = "en" if mode == "ko" else "ko"
        intended = other if p_other >= self.switch_at else mode
        return Prediction(keys=keys, mode=mode, ko_text=en_to_ko(keys), p_ko=p, intended=intended)

    def prefix_p_ko(self, keys: str, mode: Mode) -> float | None:
        """치는 중인 앞부분이 한국어일 확률. 앞부분 트리가 없으면 None."""
        if self.prefix_root is None:
            return None
        en_prefix = self.lexicon.english_prefix(keys) if self.lexicon is not None else False
        return tree.predict_proba(self.prefix_root, extract_prefix(keys, self.lms, mode, en_prefix))

    def word_switch(self, keys: str, mode: Mode) -> bool:
        """단어 하나를 끝까지 쳤을 때 반대 언어로 통째로 바꾸는지 (트리 + 단어 하나로 정하는 사전 규칙).
        Session의 단어 끝 판정 중 앞 단어나 덩어리에 기대지 않는 부분과 같음. 앞부분 트리의 정답으로 씀."""
        lex = self.lexicon
        if lex is not None:
            if (lex.english_only(keys, mode) or lex.short_english(keys, mode) or lex.english_shape(keys, mode, self)
                    or lex.english_acronym(keys, mode)):
                return mode == "ko"
            if lex.short_korean(keys, mode):
                return mode == "en"
        return self.predict(keys, mode).switch

    def describe(self) -> str:
        return tree.describe(self.root, FEATURE_NAMES)

    def save(self, path: str | Path) -> None:
        payload = {
            "features": list(FEATURE_NAMES),
            "switch_at": self.switch_at,
            "tree": tree.to_dict(self.root),
            "lms": self.lms.to_dict(),
        }
        if self.lexicon is not None:
            payload["lexicon"] = self.lexicon.to_dict()
        if self.prefix_root is not None:
            payload["prefix"] = {
                "features": list(PREFIX_FEATURE_NAMES),
                "tree": tree.to_dict(self.prefix_root),
                "switch_at": self.prefix_switch_at,
                "revert_at": self.revert_at,
            }
        Path(path).parent.mkdir(parents=True, exist_ok=True)
        Path(path).write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")

    @classmethod
    def load(cls, path: str | Path) -> Detector:
        d = json.loads(Path(path).read_text(encoding="utf-8"))
        if tuple(d["features"]) != FEATURE_NAMES:
            raise ValueError("model was trained with a different feature set")
        lexicon = Lexicon.from_dict(d["lexicon"]) if "lexicon" in d else None
        det = cls(LanguageModels.from_dict(d["lms"]), tree.from_dict(d["tree"]), d["switch_at"], lexicon)
        if "prefix" in d:
            if tuple(d["prefix"]["features"]) != PREFIX_FEATURE_NAMES:
                raise ValueError("prefix tree was trained with a different feature set")
            det.prefix_root = tree.from_dict(d["prefix"]["tree"])
            det.prefix_switch_at = d["prefix"]["switch_at"]
            det.revert_at = d["prefix"]["revert_at"]
        return det
