#!/usr/bin/env python3
"""Swift 이식(mac/)이 Python과 같은 결과를 내는지 확인할 정답 파일을 만듦.

    python3 scripts/export_golden.py            # models/golden.json
    cd mac && xcrun swift run autolang --model ../models/detector.json verify ../models/golden.json
"""
from __future__ import annotations

import json
import random
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402
from eval_sticky_shift import stick  # noqa: E402

from autolang.detector import Detector  # noqa: E402
from autolang.features import extract, extract_prefix  # noqa: E402

EXTRA = ["typesafe", "jev", "zz", "gg", "ss", "dkssud", "rkatkgkqslek", "Rhr", "QQ", "HELLO", "useState", "a", "",
         "dkssud123", "rk-sk", "ekfrk", "rhk", "dmlrkxj",
         # 영어 + 조사, 한글 모드 영어 단어 (autolang/lexicon.py)
         "lowrk", "lowfh", "apifmf", "gitgoTdj", "Reactrk", "APIfmf", "uifmf", "pi", "low", "react", "tlvdms", "work",
         "ui", "hmm", "bb", "tr", "in", "api", "ok", "gitdl", "reactdmfh",
         # 꼬리 둘을 이어 붙인 것 (push + 까지 + 해줘)
         "pushRkwlgownj", "pushgownj", "pushRkwl", "gitdmfhgownj",
         # Shift가 이어진 채 친 키 (soRJ)와 되돌리면 안 되는 약어 (autolang/engine.py의 unstick_shift)
         "soRj", "soRJ", "goTDj", "EKfk", "wlsWK", "slRJdi", "RJwu", "RJ", "sork", "soRJdi", "TLS", "TODO", "README", "REST",
         "JSON", "GitHub", "OAuth", "iOS", "macOS", "TTl", "RHAI",
         # 영어 단어 바로 뒤의 도, 로, 또 (eh, fh, Eh)와 겹치는 모양
         "eh", "fh", "dp", "sms", "Eh", "EH", "eH", "Fh", "FH", "fH", "Ehl", "ehl",
         # 영어 + 숫자 (e2e=ㄷ2ㄷ)와 한국어일 수 있는 숫자 든 토큰 (autolang/lexicon.py의 english_alnum)
         "e2e", "k8s", "i18n", "a11y", "mp3", "web3", "s3", "h264", "b2b", "p2p", "r2d2", "x86", "E2E", "K8s", "c3po", "m1",
         "react18", "ES2022", "zz2", "tr2", "gks2", "gks2r", "go2", "abc123", "rkrk2", "gksrmf2", "ee2", "gks2zz", "2e", "123",
         # 한글 모드 영어 모양 규칙 (english_shape): 사전에 없는 개발 용어와, 막아야 할 채팅 자모
         "libobjc", "pjoin", "atopgpud", "pyepat", "kwds", "dgrep", "bmb", "bmn", "qt", "sss", "mmh", "hhh", "Libobjc", "ddo",
         # 한글 모드 대문자 약어 (english_acronym)와 약어 + 조사, 약어로 보면 안 되는 모양
         "TC", "QA", "SDK", "DB", "FAQ", "AWS", "GCP", "CD", "UI", "API", "TG", "TLS", "DNS", "RK", "TKDP", "TT", "QT", "ZZ", "SaaS", "A",
         "DKSSUD", "TCfmf", "QAdl", "TCgoTdj", "SDKdms", "DBfh", "TCf", "TCfm", "QAd", "DBdp", "RKdl", "TCTC", "ABCDEFG", "ABCDEF"]


def main() -> None:
    det = Detector.load(ROOT / "models/detector.json")
    ko = train.load_words(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en = train.load_words(train.ROOT / "data/en/en_50k.txt", train.EN_WORD)
    nsmc = train.load_words(train.ROOT / "data/ko/nsmc_words.txt", train.KO_TOKEN)
    rng = random.Random(3)
    keys = EXTRA + [train.ko_to_en(w) for w in rng.sample(ko, 1500) + rng.sample(nsmc, 1500)]
    keys += [w.capitalize() if rng.random() < 0.2 else w for w in rng.sample(en, 1500)]
    keys += train.noise_strings(500, set(en), set(ko), rng)
    lex = det.lexicon
    if lex is not None:
        # 영어 단어 + 조사/어미 합성 토큰 (영어 사전의 단어를 앞부분으로)
        stems = [w for w in en if 3 <= len(w) <= 10 and w.isalpha()]
        tails = sorted(lex.tail_keys)
        keys += [rng.choice(stems) + rng.choice(tails) for _ in range(800)]
        keys += [rng.choice(stems).capitalize() + rng.choice(tails) for _ in range(200)]
        # 대문자 약어와 약어 + 조사/어미, 아무 대문자 문자열
        upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
        acr = ["".join(rng.choice(upper) for _ in range(rng.randint(2, 6))) for _ in range(800)]
        keys += acr + [rng.choice(acr[:200]) + rng.choice(tails) for _ in range(400)]
        # 영어 단어를 한글 모드로 쳤을 때 낱모음이 남는 짧은 단어
        keys += [w for w in rng.sample(en, 3000) if len(w) <= 4]
        # 짧은 한국어 단어 (영문 모드로 친 키): 목록에 있는 것과 없는 것
        keys += sorted(lex.short_ko)
        keys += [train.ko_to_en(w) for w in rng.sample(ko, 3000) if len(train.ko_to_en(w)) <= 3]
        # 영어 단어 + 꼬리 둘 (앞의 표본 추출 순서를 바꾸지 않게 맨 끝에 붙임)
        keys += [rng.choice(stems) + rng.choice(tails) + rng.choice(tails) for _ in range(500)]
        # 4글자 한국어 단어 키와, 쌍자음 뒤에 Shift가 이어진 모양 (앞의 표본 추출 순서를 바꾸지 않게 맨 끝에 붙임)
        keys += [train.ko_to_en(w) for w in rng.sample(ko, 3000) if len(train.ko_to_en(w)) == 4]
        keys += [stick(k, rng) for k in sorted(lex.short_ko) if len(k) == 4]
        pool = [train.ko_to_en(w) for w in rng.sample(ko, 3000)]
        keys += [stick(k, rng) for k in pool if any(c in "QWERTOP" for c in k)]
        # 한글 모드로 친 짧은 영어 단어 (ci=챠): 목록에 있는 것, 대문자로 친 것, 없는 것
        shorts = sorted(lex.short_en)
        keys += shorts + [k.upper() for k in shorts] + [k.capitalize() for k in shorts]
        keys += [w for w in rng.sample(en, 2000) if 2 <= len(w) <= 3]
        # 영어 단어 + 숫자, 한국어 단어 + 숫자 (앞의 표본 추출 순서를 바꾸지 않게 맨 끝 쪽에 붙임)
        keys += [rng.choice(stems) + str(rng.randint(0, 99)) for _ in range(300)]
        keys += [train.ko_to_en(w) + str(rng.randint(0, 99)) for w in rng.sample(ko, 300)]
        keys += [rng.choice(stems)[:3] + str(rng.randint(0, 9)) + rng.choice(stems)[:2] for _ in range(300)]
        # 영어 약어: QWERTOP 대문자로 시작해 대문자가 이어지는 것
        keys += [w.upper() for w in rng.sample(en, 800)] + [w[0].upper() + w[1:-1] + w[-1].upper() for w in rng.sample(en, 800) if len(w) > 2]
        # 개발 용어 목록의 단어 (영어 모양 규칙이 걸리는 꼴이 많음, 앞의 표본 추출 순서를 바꾸지 않게 맨 끝에 붙임)
        dev = sorted(train.load_counts_file(train.ROOT / "data/en/dev_words.txt", train.EN_WORD))
        keys += rng.sample(dev, 2000)
        # 치는 중인 앞부분 (치는 중 바꾸기의 앞부분 트리): 단어마다 길이 3 이상의 앞부분, 영어 + 조사의 앞부분
        words = [train.ko_to_en(w) for w in rng.sample(ko, 600)] + rng.sample(en, 600) + rng.sample(dev, 300)
        keys += [w[:rng.randint(3, len(w))] for w in words if len(w) >= 3]
        keys += [(s + t)[:rng.randint(len(s) + 1, len(s + t))] for s, t in
                 ((rng.choice(stems), rng.choice(tails)) for _ in range(300))]
        # 영어 단어 + 띄어쓰기 없는 한국어 (ci다돌면=ciekehfaus, PR올리고): 한글로 읽으면 온전한 앞부분(free_stems)과 낱자모가 남는 앞부분,
        # 한국어 단어만 친 것(오탐 쪽, 믿습니다=ale+습니다), 영어 단어 두 개를 이은 것. 앞의 표본 추출 순서를 바꾸지 않게 맨 끝에 붙임
        free = sorted(lex.free_stems)
        keys += ["ciekehfaus", "CIekehfaus", "Ciekehfaus", "PRdhfflrh", "prdhfflrh", "apiTmqnsek"]
        keys += [train.ko_to_en(w) for w in ("믿습니다", "책임을", "얌전한", "갠적으로", "우리가", "프로그램을")]
        if free:
            keys += [rng.choice(free) + train.ko_to_en(w) for w in rng.sample(ko, 700)]
        keys += [rng.choice(stems) + train.ko_to_en(w) for w in rng.sample(ko, 700)]
        keys += [rng.choice(stems).upper() + train.ko_to_en(w) for w in rng.sample(ko, 200)]
        # 개발 약어 (autolang/lexicon.py의 DEV_ABBR): 소문자, 모두 대문자, 첫 글자만 대문자, 한 글자만 대문자와 낱자음만 읽히는 3글자 영어 단어.
        # 앞의 표본 추출 순서를 바꾸지 않게 맨 끝에 붙임
        keys += [train.ko_to_en(w) for w in rng.sample(ko, 3000) if len(train.ko_to_en(w)) >= 7]
        keys += [rng.choice(stems) + rng.choice(stems) for _ in range(600)]
        abbr = sorted(lex.dev_abbr)
        keys += abbr + [k.upper() for k in abbr] + [k.capitalize() for k in abbr] + [k[0] + k[1:].upper() for k in abbr if len(k) > 2]
        keys += [k.upper() for k in sorted(lex.short_en)[:80]] + ["THE", "AND", "OK", "ID", "DH", "SQLX", "SQ1", "S"]
        keys += [w for w in rng.sample(en, 4000) if len(w) == 3 and not any(c in "yuiophjklbnm" for c in w)]
    cases = []
    for k in keys:
        for mode in ("en", "ko"):
            p = det.predict(k, mode)
            case = {"keys": k, "mode": mode, "hangul": p.ko_text, "p_ko": p.p_ko,
                    "intended": p.intended, "features": extract(k, det.lms, mode)}
            if lex is not None:
                sp = lex.split(k, mode, det)
                case["split"] = {"stem": sp.stem, "tail": sp.tail} if sp else None
                case["english_only"] = lex.english_only(k, mode)
                case["short_korean"] = lex.short_korean(k, mode)
                case["short_english"] = lex.short_english(k, mode)
                case["context_word"] = lex.is_context_word(k, mode)
                case["english_alnum"] = lex.english_alnum(k, mode)
                case["english_shape"] = lex.english_shape(k, mode, det)
                case["english_acronym"] = lex.english_acronym(k, mode)
            if det.prefix_root is not None:
                en_prefix = lex.english_prefix(k) if lex is not None else False
                case["prefix_p_ko"] = det.prefix_p_ko(k, mode)
                case["prefix_features"] = extract_prefix(k, det.lms, mode, en_prefix)
                case["english_prefix"] = en_prefix
                case["stem_partial_tail"] = lex.stem_with_partial_tail(k) if lex is not None else False
            cases.append(case)
    out = ROOT / "models/golden.json"
    out.write_text(json.dumps(cases, ensure_ascii=False), encoding="utf-8")
    print(f"wrote {len(cases)} cases to {out}")


if __name__ == "__main__":
    main()
