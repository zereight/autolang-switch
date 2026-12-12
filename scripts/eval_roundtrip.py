#!/usr/bin/env python3
"""섞어 쓴 문장을 실제 Session에 흘려서 의도한 글자가 나오는지 잼. 사용자가 버그를 하나씩 제보하지 않아도 실패 유형을 찾으려는 용도.

    cd mac && xcrun swift build -c release && cd ..
    python3 scripts/eval_roundtrip.py [--sentences 4000] [--seed 1] [--show 25]

문장은 의도한 글자(정답)와 그것을 두벌식으로 치는 키로 만듦. 키는 모드와 상관없으므로 시작 모드를 영문/한글 둘 다 시험함.
토큰 종류
- ko: 한국어 단어            - en: 영어 단어 (사전에 없는 보류 단어)   - dev: 개발 용어 (사전에 없는 DEV_EVAL)
- en_josa: 영어 단어 + 조사 (API를)   - en_glued: 영어 약어 + 띄어쓰기 없는 한국어 (ci다돌면)   - en_digit: 영어 + 숫자 (e2e)
- ko_short: 짧은 한국어 단어 (오, 이, 내꺼)   - chat: 채팅 자모 (ㅋㅋ, ㅠㅠ)
사전은 단어의 80%로만 만든 것으로 바꿔서(트리와 언어 모델은 배포 모델 그대로) 보류 20% 단어가 사전 덕을 보지 않게 함.
정답과 다르면 실패: 문장 단위 성공률, 토큰 종류별 실패율, 앞 토큰 -> 이 토큰 전환별 실패율, 문장에서 처음 틀린 곳의 종류, 예시를 보여 줌.
처음 틀린 곳 뒤는 모드가 틀어진 영향일 수 있어서 따로 세지 않음.
마지막에 개발 약어(css, sql, aws ...)를 배포 모델 그대로 한글 모드로 쳐서 영어로 되돌아오는지 잼: 목록에 있는 흔한 단어(퇴행 확인)와
목록에 없는 약어(일반화), 소문자와 모두 대문자(SQL)로 쳤을 때를 따로 셈.
"""
from __future__ import annotations

import argparse
import json
import random
import subprocess
import sys
import tempfile
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "scripts"))

import train  # noqa: E402

from autolang.engine import en_to_ko, ko_to_en  # noqa: E402
from autolang.lexicon import SHORT_STEMS, Lexicon, _is_syllables  # noqa: E402

# 흔한 개발 단어. 사전 단어인지와 상관없이 한글 모드로 쳤을 때 영어로 되돌아와야 함
DEV_COMMON = """css html sql ssh aws gcp jwt cli cdn dns tcp udp http https json yaml xml git npm pnpm yarn bun vim ide sdk api orm ssr csr
spa seo cors csrf xss rpc grpc ssl tls vpn cpu gpu ram ssd ios pip uv tsx jsx zod vue lint test build push pull merge fork repo bug fix pr
ci cd mr diff log curl wget sudo chmod grep sed awk make cmake gcc clang rust go java kotlin swift ruby php perl lua dart node deno redis
kafka mysql mongo docker helm k8s eks ecs s3 ec2 rds sqs sns iam vpc ami cdk sam""".split()
# 목록(DEV_ABBR)에 일부러 넣지 않은 약어. 목록 밖의 약어가 얼마나 되돌아오는지 재는 용도라서, 여기 있는 것을 목록에 더하면 이 수치의 의미가 없어짐
DEV_HELD_OUT = """bff cdp cron dpi dsl ebs efs elb emr etcd faas fpga hmr hpc hsts idp iot jira jpa jpeg kms ldap lan lsp mfa mtls nat nfs nvme ogg pdf png ppt qps
rbac rdp rss sast sla slo snmp spdx sre svg tdd tgz tpu ttl ulid vcs vlan wal wan wsl xhr xlsx yml zlib""".split()
EN_DIGIT = ["e2e", "k8s", "i18n", "a11y", "mp3", "web3", "h264", "b2b", "p2p", "react18"]
CHAT = ["ㅋㅋ", "ㅋㅋㅋ", "ㅠㅠ", "ㅎㅎ", "ㄱㅅ", "ㅇㅇ"]
PUNCT = [".", ","]
WEIGHTS = {"ko": 40, "en": 14, "dev": 8, "en_josa": 9, "en_glued": 8, "en_digit": 5, "ko_short": 10, "chat": 6}


def build_model(out: Path, full_lexicon: bool = False):
    """배포 모델의 트리와 언어 모델은 그대로 두고, 사전만 단어의 80%로 만든 것으로 바꾼 임시 모델을 씀.

    full_lexicon이면 사전도 배포 모델 것을 그대로 씀: 보류된 20%에 든 흔한 짧은 말(애, 미, 쇼)이
    영어(do, al, ty)로 읽히는 것은 배포판에서는 안 생기는 일이라, 두 수치를 나란히 보기 위함."""
    model = ROOT / "models/detector.json"
    payload = json.loads(model.read_text(encoding="utf-8"))
    ko_all = train.load_ko_words(train.ROOT / "data/ko/ko_50k.txt", [train.ROOT / "data/ko/nsmc_words.txt"])
    en_all = train.load_en_words(train.ROOT / "data/en/en_50k.txt", [train.ROOT / "data/en/dev_words.txt"], ko_all, 4)
    ko_lm, ko_tr, ko_te = train.split(ko_all)
    en_lm, en_tr, en_te = train.split(en_all)
    lex = Lexicon.build(
        en_lm + en_tr, ko_lm + ko_tr,
        ko_counts=train.load_counts_file(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD),
        en_counts=train.load_counts_file(train.ROOT / "data/en/en_50k.txt", train.EN_WORD),
        chat_counts=train.load_counts_file(train.ROOT / "data/ko/nsmc_words.txt", train.KO_TOKEN),
    )
    if full_lexicon:
        lex = Lexicon.from_dict(payload["lexicon"])
    else:
        payload["lexicon"] = lex.to_dict()
    out.write_text(json.dumps(payload, ensure_ascii=False), encoding="utf-8")
    return lex, ko_te, en_te, en_lm + en_tr


def make_token(kind: str, rng: random.Random, pools: dict) -> tuple[str, str]:
    """(의도한 글자, 키)"""
    if kind == "ko":
        w = rng.choice(pools["ko"])
        return w, ko_to_en(w)
    if kind == "ko_short":
        w = rng.choice(pools["ko_short"])
        return w, ko_to_en(w)
    if kind in ("en", "dev"):
        w = rng.choice(pools[kind])
        return w, w
    if kind == "en_josa":
        stem, tail = rng.choice(pools["stems"]), rng.choice(pools["tails"])
        return stem + en_to_ko(tail), stem + tail
    if kind == "en_glued":
        stem, w = rng.choice(pools["glued_stems"]), rng.choice(pools["ko_long"])
        return stem + w, stem + ko_to_en(w)
    if kind == "en_digit":
        w = rng.choice(EN_DIGIT)
        return w, w
    if kind == "chat":
        w = rng.choice(CHAT)
        return w, ko_to_en(w)
    raise ValueError(kind)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--sentences", type=int, default=4000)
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--show", type=int, default=25, help="보여 줄 실패 예시 수")
    ap.add_argument("--min-ko-count", type=int, default=20, help="한국어 단어는 말뭉치에서 이 횟수 이상 나온 것만 씀 (드문 단어는 영어와 겹쳐 구분이 안 됨)")
    ap.add_argument("--min-en-count", type=int, default=50, help="영어 단어도 마찬가지 (자막 잡음 단어 sby, sqtop을 거름)")
    ap.add_argument("--dump", type=Path, help="틀린 문장을 JSON 줄로 저장함 (두 모델의 결과를 비교하는 용도)")
    ap.add_argument("--full-lexicon", action="store_true", help="사전을 80%로 줄이지 않고 배포 모델 것을 그대로 씀 (단어 풀은 같음)")
    ap.add_argument("--binary", type=Path, default=ROOT / "mac/.build/release/autolang")
    args = ap.parse_args()
    if not args.binary.exists():
        sys.exit(f"{args.binary} 없음: cd mac && xcrun swift build -c release")

    tmp = Path(tempfile.mkdtemp(prefix="roundtrip-"))
    lex, ko_te, en_te, en_known = build_model(tmp / "model.json", args.full_lexicon)
    rng = random.Random(args.seed)
    ko_counts = train.load_counts_file(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    en_counts = train.load_counts_file(train.ROOT / "data/en/en_50k.txt", train.EN_WORD)
    ko_clean = [w for w in ko_te if _is_syllables(w) and ko_counts.get(w, 0) >= args.min_ko_count]
    common = {w for w in ko_clean if ko_counts.get(w, 0) >= 200}
    pools = {
        "ko": [w for w in ko_clean if len(ko_to_en(w)) >= 4],
        "ko_short": [w for w in ko_clean if len(ko_to_en(w)) <= 3 and w in common],
        "ko_long": [w for w in ko_clean if len(ko_to_en(w)) >= 6],
        "en": [w for w in en_te if w.isalpha() and len(w) >= 3 and en_counts.get(w, 0) >= args.min_en_count],
        "dev": [w for w in train.DEV_EVAL if w.isalpha()],
        "stems": [w for w in en_known if 3 <= len(w) <= 8 and w.isalpha()],
        "tails": [t for t in sorted(lex.tail_keys) if len(t) <= 4],
        "glued_stems": list(SHORT_STEMS),
    }
    kinds, weights = list(WEIGHTS), list(WEIGHTS.values())

    sentences = []
    for _ in range(args.sentences):
        toks = []
        for _ in range(rng.randint(2, 7)):
            kind = rng.choices(kinds, weights)[0]
            text, keys = make_token(kind, rng, pools)
            punct = rng.choice(PUNCT) if rng.random() < 0.15 else ""
            toks.append((kind, text + punct, keys + punct))
        sentences.append(toks)

    lines, meta = [], []
    for toks in sentences:
        keys = " ".join(t[2] for t in toks) + " "
        for mode in ("en", "ko"):
            lines.append(f"{mode}\t{keys}")
            meta.append((mode, toks))
    (tmp / "in.tsv").write_text("\n".join(lines) + "\n", encoding="utf-8")
    res = subprocess.run([str(args.binary), "--model", str(tmp / "model.json"), "batch", str(tmp / "in.tsv")],
                         capture_output=True, text=True, check=True)
    outs = res.stdout.split("\n")[: len(meta)]

    ok = Counter(); tot = Counter()
    tok_fail = Counter(); tok_tot = Counter()
    trans_fail = Counter(); trans_tot = Counter()
    first_fail = Counter(); examples = defaultdict(list)
    stem_fail = Counter(); stem_tot = Counter()
    count_mismatch = 0
    for (mode, toks), out in zip(meta, outs):
        text = out.split("\t", 1)[1] if "\t" in out else out
        want = " ".join(t[1] for t in toks) + " "
        tot[mode] += 1
        got_toks, want_toks = text.split(" "), want.split(" ")
        if text == want:
            ok[mode] += 1
            for i, t in enumerate(toks):
                tok_tot[t[0]] += 1
                trans_tot[((toks[i - 1][0] if i else "문장 첫머리"), t[0])] += 1
            continue
        if len(got_toks) != len(want_toks):
            count_mismatch += 1
        failed = False
        for i, t in enumerate(toks):
            prev = toks[i - 1][0] if i else "문장 첫머리"
            tok_tot[t[0]] += 1
            trans_tot[(prev, t[0])] += 1
            bad = i >= len(got_toks) or got_toks[i] != want_toks[i]
            if bad and not failed:
                failed = True
                first_fail[t[0]] += 1
                tok_fail[t[0]] += 1
                trans_fail[(prev, t[0])] += 1
                examples[t[0]].append((mode, " ".join(x[2] for x in toks[: i + 1]), " ".join(want_toks[: i + 1]), " ".join(got_toks[: i + 1])))
            # 처음 틀린 곳 뒤는 세지 않음 (모드가 틀어진 영향일 수 있음)

    # 붙은 한국어(en_glued): 앞부분(영어 약어)별 실패율. 한국어 어절 시작으로 흔한 앞부분(db=우, vm=프)은 설계상 안 나눔
    by_stem: dict[str, list[int]] = defaultdict(lambda: [0, 0])
    for (mode, toks), out in zip(meta, outs):
        text = out.split("\t", 1)[1] if "\t" in out else out
        got_toks = text.split(" ")
        for i, t in enumerate(toks):
            if t[0] == "en_glued" and i < len(got_toks):
                by_stem[t[2][:2].lower()][1] += 1
                by_stem[t[2][:2].lower()][0] += got_toks[i] != t[1]
    if args.dump:
        with args.dump.open("w", encoding="utf-8") as f:
            for (mode, toks), out in zip(meta, outs):
                text = out.split("\t", 1)[1] if "\t" in out else out
                want = " ".join(t[1] for t in toks) + " "
                if text != want:
                    f.write(json.dumps({"mode": mode, "keys": " ".join(t[2] for t in toks), "kinds": [t[0] for t in toks], "want": want, "got": text}, ensure_ascii=False) + "\n")
    n = sum(tot.values())
    print(f"문장 {args.sentences}개 x 시작 모드 2개 = {n}건, 사전은 {'배포 모델 그대로' if args.full_lexicon else '80%만 (보류 단어)'}")
    print(f"문장 단위 성공: 영문 시작 {ok['en'] / tot['en']:.3f}, 한글 시작 {ok['ko'] / tot['ko']:.3f}, 토큰 수가 달라진 문장 {count_mismatch}건")
    print("\n== 토큰 종류별: 문장에서 처음 틀린 곳이 이 종류인 비율 (그 종류가 나온 횟수 대비)")
    for kind in sorted(WEIGHTS, key=lambda k: -first_fail[k] / max(tok_tot[k], 1)):
        print(f"  {kind:9} 처음 틀림 {first_fail[kind]:5} / 등장 {tok_tot[kind]:5} = {first_fail[kind] / max(tok_tot[kind], 1):.3f}")
    print("\n== 전환별 (앞 토큰 -> 이 토큰), 처음 틀린 비율이 높은 순 (등장 150회 이상)")
    rows = [(k, trans_fail[k] / v, trans_fail[k], v) for k, v in trans_tot.items() if v >= 150]
    for (prev, cur), rate, f, v in sorted(rows, key=lambda r: -r[1])[:12]:
        print(f"  {prev:9} -> {cur:9} {f:4}/{v:5} = {rate:.3f}")
    print("\n== 붙은 한국어(en_glued)를 앞부분별로 (토큰 단위, 앞에서 틀어진 영향 포함)")
    print("  " + " ".join(f"{k}:{f}/{v}" for k, (f, v) in sorted(by_stem.items(), key=lambda kv: -kv[1][0] / max(kv[1][1], 1))))
    # 처음 틀린 곳이 chat, dev, ko_short인 토큰을 글자별로: 몇 개의 단어가 실패를 만드는지 봄
    per_tok: dict[str, list[int]] = defaultdict(lambda: [0, 0])
    for (mode, toks), out in zip(meta, outs):
        text = out.split("\t", 1)[1] if "\t" in out else out
        got_toks, want_toks = text.split(" "), (" ".join(t[1] for t in toks) + " ").split(" ")
        for i, t in enumerate(toks):
            if t[0] in ("chat", "dev", "ko_short"):
                per_tok[f"{t[0]}:{t[1].rstrip('.,')}"][1] += 1
        for i, t in enumerate(toks):
            if i >= len(got_toks) or got_toks[i] != want_toks[i]:
                if t[0] in ("chat", "dev", "ko_short"):
                    per_tok[f"{t[0]}:{t[1].rstrip('.,')}"][0] += 1
                break
    for kind in ("chat", "dev", "ko_short"):
        rows = sorted(((v[0] / v[1], k.split(":", 1)[1], v[0], v[1]) for k, v in per_tok.items() if k.startswith(kind + ":") and v[1] >= 20), reverse=True)
        print(f"\n== {kind}: 토큰별 처음 틀린 비율 (등장 20회 이상, 높은 순 10개 / 낮은 순 4개)")
        print("  높음: " + "  ".join(f"{w}({f}/{n})" for _, w, f, n in rows[:10]))
        print("  낮음: " + "  ".join(f"{w}({f}/{n})" for _, w, f, n in rows[-4:]))
    print("\n== 실패 예시 (키 -> 정답 / 실제)")
    shown = 0
    for kind in sorted(WEIGHTS, key=lambda k: -first_fail[k]):
        for mode, keys, want, got in examples[kind][: max(args.show // 6, 2)]:
            print(f"  [{mode} 시작/{kind}] {keys!r}\n      정답 {want!r}\n      실제 {got!r}")
            shown += 1
        if shown >= args.show:
            break
    dev_words_check(args.binary)


def dev_words_check(binary: Path) -> None:
    """개발 약어를 배포 모델 그대로 한글 모드로 쳐서 영어로 되돌아오는지 잼. 소문자와 모두 대문자(SQL)로 쳤을 때를 나눠서 잼.

    DEV_COMMON은 목록(DEV_ABBR)과 겹치는 흔한 단어라 퇴행 확인용이고, DEV_HELD_OUT은 목록에 없는 약어라 일반화를 재는 수치임."""
    tmp = Path(tempfile.mkdtemp(prefix="roundtrip-dev-"))
    groups = {"흔한 개발 단어": DEV_COMMON, "목록에 없는 약어": DEV_HELD_OUT}
    print()
    for name, words in groups.items():
        for form, fn in (("소문자", str.lower), ("대문자", str.upper)):
            toks = [fn(w) for w in words]
            (tmp / "in.tsv").write_text("".join(f"ko\t{t} \n" for t in toks), encoding="utf-8")
            res = subprocess.run([str(binary), "--model", str(ROOT / "models/detector.json"), "batch", str(tmp / "in.tsv")],
                                 capture_output=True, text=True, check=True)
            got = [line.split("\t", 1)[1].strip() for line in res.stdout.split("\n")[: len(toks)]]
            bad = [(t, g) for t, g in zip(toks, got) if g != t]
            by_len: dict[int, list[int]] = defaultdict(lambda: [0, 0])
            for t in toks:
                by_len[min(len(t), 5)][1] += 1
            for t, _ in bad:
                by_len[min(len(t), 5)][0] += 1
            print(f"== {name} {len(toks)}개를 {form}로 한글 모드에서 쳤을 때 영어로 못 되돌린 것 {len(bad)}개 (배포 모델)")
            print("  길이별: " + "  ".join(f"{k}{'+' if k == 5 else ''}글자 {v[0]}/{v[1]}" for k, v in sorted(by_len.items())))
            print("  못 되돌린 것: " + "  ".join(f"{t}->{g}" for t, g in bad[:40]))


def lex_common(words):
    """짧은 한국어 단어 중 흔한 것 (말뭉치 횟수가 많은 쪽)"""
    counts = train.load_counts_file(train.ROOT / "data/ko/ko_50k.txt", train.KO_WORD)
    return {w for w in words if counts.get(w, 0) >= 200}


if __name__ == "__main__":
    main()
