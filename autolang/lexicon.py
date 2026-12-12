"""영어 사전과 조사/어미 목록으로 두 가지를 판정함 (결정 트리가 못 하는 경우).

1. 영어 단어 + 한국어 꼬리 (`low가`, `API를`): 토큰 하나를 한 언어로만 바꾸는 트리로는 `low가`가 나올 수 없어서,
   토큰 끝이 조사/어미의 영타이고 앞부분이 영어 사전 단어이면 앞은 영어, 뒤는 한글로 나눔.
   한글 모드로 친 토큰 전체가 온전한 한글이면, 온전한 음절로 읽히는 앞부분은 7번의 free_stems에 있을 때만 나눔
   (`믿을`=ale+을, `책을`=cor+을을 막음, korean_start).
2. 한글 모드로 친 짧은 영어 단어 (`ㅣㅐㅈ`=low, `ㅔㅑ`=pi): 한글로 읽으면 낱모음이 남고 채팅 자모가 아니면 영어로 바꿈.
3. 영문 모드로 친 짧은 한국어 단어 (`dh`=오, `dl`=이, `soRj`=내꺼): 두 글자 입력은 철자로 구분할 수 없어서(트리는 모두 P(KO) 0.68) 한국어와
   영어의 상대 빈도로 판정함. 한국어에서 흔하고 영어에서 거의 안 나오는 키(`dh`)만 바꾸고, `go`=해, `so`=내는 영어가 훨씬 흔해서 그대로 둠.
   네 글자는 `내가`(sork 0.76), `내꺼`(soRj 0.18)처럼 흔한 말도 트리가 못 잡아서 더 낮은 횟수 기준으로 같은 계산을 함.
   채팅 자모(`zz`=ㅋㅋ, `gg`=ㅎㅎ, `nn`=ㅜㅜ)도 구어체 말뭉치 횟수로 같은 계산을 해서 같은 목록에 넣음 (chat_korean_keys). `dd`=ㅇㅇ, `rt`=ㄱㅅ, `bb`=ㅠㅠ는 영어로도 써서 그대로 둠.
5. 영어 단어 바로 뒤에 떨어져 온 조사와 부사 (`ci eh`=ci 도, `api fh`=api 로, `ci Eh`=ci 또): 한국어에서 조사는 앞말에 붙어 쓰이므로 단독 빈도(`도` 300회,
   영어 `eh` 7.5만 회)로는 영어가 이기지만, 영어 단어 바로 뒤라면 한국어로 봄. 키 문자열이 아니라 한글로 읽은 결과로 맞춰서 Shift 모양이 다른 입력(`Eh`, `FH`)도 잡음.
   이 판정은 앞 단어를 알아야 해서 Session(Swift)이 하고, 여기서는 대상 낱말 목록만 저장함.
6. 한글 모드로 친 영어 + 숫자 토큰 (`e2e`=ㄷ2ㄷ, `k8s`=ㅏ8ㄴ, `web3`): 숫자 앞뒤 조각이 모두 한글로 읽으면 낱자모가 남는 영어 모양이면 영어로 되돌림.
   조각이 한 글자이면 낱자모가 되는 것이 당연해서 채팅 자모(채팅 목록에 한 글자가 전부 있음)로 막지 않고, 두 글자 이상인 조각만 채팅 자모(`zz2`=ㅋㅋ2)로 막음.
7. 한글 모드로 친, 사전에 없는 영어 모양 토큰 (`libobjc`=ㅣㅑㅠㅐㅠㅓㅊ, `pjoin`=ㅔㅓㅐㅑㅜ): 트리는 드문 영어와 학습용 임의 문자열을
   구별하지 못해 반반인 잎(P(KO) 0.50)에 넣음. 트리가 영어 쪽으로 기울었고(SHAPE_P_EN_MIN) 한글로 읽으면 절반 이상이 낱자모이며,
   ㅠㅜㅡ가 아닌 낱모음이 있고 같은 글자가 이어지지 않으면 영어로 되돌림. 채팅 자모는 대부분 낱자음과 ㅠㅜㅡ이고(ㅠㅠ, ㅡㅡ, ㅋㅋ)
   같은 글자가 이어져서(57%) 걸리지 않음. 한글 모드 임의 문자열 일부도 영어가 되는데, 이것은 우리가 정한 유지 기준을 조금 내려놓은 것임.
8. 한글 모드로 친 대문자 약어 (`TC`=ㅆㅊ, `QA`=ㅃㅁ, `DNS`=운, `TC를`=ㅆㅊ를): 한글에서 Shift가 다른 자모를 내는 키는 QWERTOP뿐이라, 그 밖의 글자를
   대문자로 쳤다면 한국어를 친 것이 아님. 글자가 모두 대문자(2~6글자)이고 QWERTOP가 아닌 글자가 하나라도 있으면 약어로 봄.
   QWERTOP가 아닌 글자로 시작하면 Shift가 걸릴 수 없으므로 읽기와 상관없이 약어임.
   QWERTOP로 시작하면 쌍자음 뒤에 Shift가 이어진 한국어(`RJ`=꺼, `RKRH`=까꼬, `TFR`=쌀)일 수 있어서, Shift를 뗀 읽기(`Rj`, `RkRh`, `Tfr`)로도
   낱자모가 남을 때만 약어로 봄 (`TC`는 `Tc`=ㅆㅊ라서 약어, 온전한 한국어로 읽히는 `TLS`=씬은 그대로 둠). 뒤의 QWERTOP 대문자는 진짜 Shift인지 이어진 Shift인지 알 수 없어서 대문자로 둔 읽기와 소문자로 바꾼 읽기가 모두 낱자모를 남겨야 함. 같은 글자의 반복(`ZZ`)과 채팅 자모도 제외함.
   약어 + 조사(`TCfmf`)도 영어 + 꼬리로 나눔. 약어는 한국어 문장 안에서 쓰는 일이 많아서 바꾼 뒤에도 한글 모드를 유지함 (Session).
4. 한글 모드로 친 짧은 영어 단어 (`ci`=챠, `the`=솓): 한글로 읽으면 온전한 음절이라 트리가 못 잡음(한글 모드 P(KO) 0.23~0.75).
   그 읽기가 한국어 목록에 한 번도 없고 영어 자막에서 흔한 키만 영어로 되돌림.
7. 영어 단어 바로 뒤에 띄어쓰기 없이 붙은 한국어 (`ci다돌면`, `PR올리고`): 1번과 같은 분리인데 꼬리가 조사/어미 목록에 없는 말임.
   조사 목록이 없으니 근거를 둘로 대신함: 꼬리가 한글로 읽으면 온전한 음절이고 트리가 아주 확실하게 한국어로 보며(P(KO) 0.97 이상, 6키 이상),
   앞부분이 한국어 어절의 시작으로는 드묾. 후자는 `믿습니다`=ale+습니다, `책임을`=cor+임을처럼 한국어 단어가 영어 단어 + 한국어로 잘못 갈리는 것을 막음.
   앞부분을 한글로 읽어 온전한 음절이면(`ci`=챠) 한국어 어절의 시작으로 20번 이하만 나온 단어(free_stems)만 허용하고,
   낱자모가 남으면(`pr`=ㅔㄱ) 채팅 자모가 아니고 이어 붙여 읽어도 낱자모가 남을 때 허용함. 1번으로 안 나뉠 때만 씀.

8. 개발 약어 (`css`=ㅊㄴㄴ, `sql`=ㄴ비, `dns`=운, `SQL`=ㄴ삐): 목록(DEV_ABBR)을 영어 사전에 더하고, 낱자음이 든 3키 읽기는 채팅 약어가 아니라서 풀고(2키 `ㅅㄱ`, `ㅇㅇ`은 그대로 막음),
   한글로 읽은 것이 흔한 한국어 단어가 아닌 약어는 4번의 목록에도 더함. 대문자로 친 약어(`SQL`, `DNS`, `SNS`)는 읽기가 달라지거나 한국어와 겹쳐도 영어로 봄:
   한국어를 모든 글자에 Shift를 눌러 칠 일이 없기 때문임.

상수는 모두 모델 파일(models/detector.json의 "lexicon")에 같이 저장함. Swift(mac/Sources/AutolangCore/Lexicon.swift)는
그 값을 읽어 같은 계산을 하고, scripts/export_golden.py의 정답 파일로 맞춰 봄.
"""
from __future__ import annotations

import bisect

import re
from dataclasses import dataclass
from typing import TYPE_CHECKING

from .engine import en_to_ko, ko_to_en, unstick_shift
from .features import is_loose_consonant, is_loose_jamo

if TYPE_CHECKING:
    from .detector import Detector

# 영어 앞부분의 최소 길이. 두 글자는 아래 약어만 허용함 (is, it 같은 흔한 단어 뒤에 우연히 꼬리가 붙는 것을 막음)
MIN_STEM = 3
SHORT_STEMS = tuple(sorted("ui ux io os id ip db ci cd pr vm ai ml pc tv qa js ts py vs ok pi vr ar pm".split()))
# 앞부분을 영어로 보는 조건 (트리의 P(KO)).
# 영문 모드: 앞부분을 영문 모드로 쳤을 때 P(KO)가 이 값 이하여야 함. 사전에 섞인 잡음 단어(tlv, ska)는 한국어 같아서 걸러짐
EN_STEM_P_KO_MAX = 0.05
# 한글 모드: 앞부분을 한글로 읽었을 때 낱자모가 있거나, P(KO)가 이 값 이하여야 함
STEM_P_KO_MAX = 0.5
# 한글로 읽으면 낱자음만 남는 영어 단어(ㄱㄷㅁㅊㅅ=react)는 채팅 약어(ㅅㄱ, ㄱㅅ, ㅅㅂ)와 모양이 같아서 이 길이부터 바꿈.
# 3키(css=ㅊㄴㄴ, aws, get)부터 풀어도 오탐이 거의 없음: 보류 한국어 어절 0개, 학습에 안 쓴 희귀 어절 26.6만 개 중 5개(ㅇㅁㅇ ㄱㅊㅎ ㅎㅇㄹ ㅈㄷㄱ ㅆㄷㄱ).
# 2키(ㅇㅇ, ㅊㅇ)는 영어 사전 단어 163개에 한국어 토큰이 백만당 661개라서 계속 막음. 낱자음 + 음절(sql=ㄴ비)은 채팅 모양이 아니라서 3키부터 풀림
CONSONANT_ONLY_MIN_LEN = 3

# 짧은 한국어 단어(키 4개 이하)를 영문 모드에서 한글로 바꾸는 조건 (한국어 말뭉치 기준 횟수, 한국어/영어 상대 빈도 비율).
# 키 3개 이하: 영어 말뭉치 토큰 중 잘못 바뀌는 비율은 0.0007%이고, 한국어 짧은 토큰(전체의 15.5%) 중 바뀌는 비율은 46.2% -> 82.4%
# 키 4개: 철자 가짓수가 26^4로 많아 영어와 겹치는 일이 드물어서 횟수 기준을 낮춤 (SHORT_KO_MIN_COUNT_4KEYS)
SHORT_KO_MAX_KEYS = 4
SHORT_KO_MIN_COUNT = 1000
SHORT_KO_MIN_COUNT_4KEYS = 30
SHORT_KO_MIN_RATIO = 1000.0
# 영문 모드로 친 채팅 자모(zz=ㅋㅋ, gg=ㅎㅎ, nn=ㅜㅜ)를 한글로 바꾸는 조건: 구어체 말뭉치(NSMC)에서 이 횟수 이상 나오고 상대 빈도 비율이 SHORT_KO_MIN_RATIO 이상.
# 키 하나(z, g)와 Shift가 든 키(WWW=ㅉㅉㅉ)는 빼고, 개발 약어와 명령(ws=ㅈㄴ, fd=ㄹㅇ)도 뺌. 영어 사전은 잡음 단어(zz, gg)가 섞여 있어 기준으로 쓰지 않고 빈도 비율에 맡김.
# 영어로도 쓰는 bb(695배), dd(27배), ee, mm, rt는 비율이 모자라 그대로 둠.
# 영어 말뭉치 토큰 중 바뀌는 것은 zz 288 + gg 281 = 0.00008% (scripts/eval_roundtrip.py 문장 성공률 영문 시작 0.785 -> 0.830, 한글 시작 0.842 -> 0.863)
CHAT_KO_MIN_COUNT = 30
CHAT_KO_MIN_KEYS = 2
# 영어 자막 말뭉치에는 없지만 개발에서 쓰는 약어 (fd=ㄹㅇ: file descriptor)
CHAT_KEEP = frozenset("fd".split())
# 한글 모드로 친 짧은 영어 단어(키 2~3개)를 영어로 되돌리는 조건: 한글로 읽은 것이 한국어 목록에 없고(`챠`), 영어 자막에서 이 횟수 이상 나옴.
# 오탐은 목록에 없는(드문) 한국어 중 키 2~3개짜리의 4.5%(14/313, 앳 쵸 래 ...)이고, 흔한 한국어는 목록에 있어서 걸리지 않음 (scripts/eval_mixed.py)
SHORT_EN_MIN_KEYS = 2
SHORT_EN_MAX_KEYS = 3
SHORT_EN_MIN_COUNT = 1000
# 한글 모드 영어 모양 규칙 (7번). 트리가 본 영어 확률(1 - P(KO))이 이 값 이상이고 0.8(switch_at) 미만인 토큰에 씀.
# scripts/eval_shape.py, 시드 3개 평균: 개발 용어 목록 단어 전환 0.758 -> 0.806, 한국어 이웃 키 오타 유지 0.998 -> 0.997,
# 처음 보는 채팅 자모 유지 그대로, 한글 모드 임의 문자열 유지 0.953 -> 0.925. NSMC 리뷰 원문 어절 중 바꾸는 것 0.00045%
SHAPE_P_EN_MIN = 0.45
SHAPE_MIN_KEYS = 3
SHAPE_JAMO_RATIO_MIN = 0.5
# 채팅 자모에 흔한 낱모음 (ㅠㅠ, ㅜㅜ, ㅡㅡ). 이것 말고 다른 낱모음이 있어야 영어 모양으로 봄
CHAT_VOWELS = "ㅠㅜㅡ"
# 대문자 약어 규칙 (8번). 약어로 볼 글자 수의 상한. 하한은 2. 한글에서 Shift가 다른 자모를 내는 키
ACRONYM_MAX_KEYS = 6
KO_SHIFT_KEYS = "QWERTOP"
# 영어 단어 + 띄어쓰기 없는 한국어 (`ci다돌면`)의 꼬리 조건: 키 길이와 트리의 P(KO) 하한. 오탐은 한국어 어절 81,103개 중 8개(토큰 가중 0.0007%), 사전에 없는 영어 단어 4/11,554개(복합어)임
FREE_TAIL_MIN_KEYS = 6
FREE_TAIL_P_KO_MIN = 0.97
# 앞부분을 한글로 읽은 것으로 시작하는 한국어 어절이 이 횟수(말뭉치 기준) 이하이면 한국어의 시작이 아닌 것으로 봄 (챠=10회, 믿=5,763회, 책=2,727회)
FREE_STEM_MAX_STARTS = 20
FREE_STEM_MAX_KEYS = 12
# 한글 모드로 쳤을 때 영어로 되돌릴 흔한 개발 약어와 도구 이름 (소문자). 영어 사전에 더하고, 한글로 읽은 것이 흔한 한국어 단어가 아니면 한글 모드 짧은 영어 단어 목록에도 더함.
# zod(캥), zig(컇)는 읽기가 온전한 음절이지만 한국어 말뭉치에 한 번도 안 나오고, 영어 자막에서는 드물어(423, 446번) 짧은 영어 단어 기준(1000번)에 못 미쳐서 여기 적음.
# 숫자가 든 것(k8s, ec2, s3)은 english_alnum이 따로 맡음. 목록에 없는 약어는 결정 트리와 사전 규칙에 맡김
DEV_ABBR = tuple(sorted(set("""
    js ts py rb rs cs cpp php sql nosql css scss sass html xml json yaml toml csv tsv md mdx jsx tsx vue svelte astro wasm
    http https tcp udp ip dns dhcp tls ssl ssh sftp ftp smtp imap vpn cdn cors csrf xss sso jwt oauth oidc saml api rest grpc rpc ws wss
    ajax ssr csr ssg isr spa pwa seo dom url uri uuid cli gui tui sdk ide cmd
    aws gcp eks ecs rds sqs sns iam vpc ami cdk sam helm kube docker nginx apache
    orm redis mongo mysql sqlite postgres
    git npm pnpm yarn npx pip uv vim nvim vi emacs vscode bash zsh curl wget sed awk grep sudo chmod chown tar zip make cmake gcc clang llvm
    gdb lldb ls cd rm mv cp cat man top ps kill find diff tmux
    pr mr ci qa ux ui wip lgtm tbh imo fyi asap eta btw faq todo fixme
    cpu gpu ram rom ssd hdd usb os ios mac pc tv ar vr xr ai ml llm gpt nlp ocr rag mcp
    crud dto dao mvc mvvm oop fifo lifo lts jvm jdk jre elk etl saas paas iaas
    zod zig
""".split())))
# 이 키의 한글 읽기가 한국어 말뭉치에서 이 횟수 이상 나오면 실제 한국어 단어로 보고 소문자로 친 것은 영어로 되돌리지 않음 (운=dns 180, 신=tls 296, 눈=sns 918, 단=eks 773,
# 약=dir 709, 해=go 13,611). 500으로 두면 신(tls)을 쓰려던 문장 72개가 틀어졌음 (scripts/eval_roundtrip.py). 대문자로 친 것(DNS, TLS)은 이 검사를 하지 않음
DEV_ABBR_KO_MAX = 100
# 영어 단어 바로 뒤에서 한글로 볼 낱말. 영어 단어나 약어와 겹치지 않는 것만 고름: 도=eh, 로=fh, 또=Eh(Shift+E=ㄸ).
# 에=dp(DP), 는=sms(SMS), 든=ems(EMS), 님=sla(SLA)처럼 개발에서 쓰는 약어와 겹치는 조사는 뺌
CONTEXT_WORDS = ("도", "로", "또")
# 영문 모드로 치는 개발 명령과 약어 (2~3글자). 한국어 음절의 키와 겹쳐도(rm=그, du=여, dir=약, cut=첫) 한글로 바꾸면 안 됨
DEV_KEEP = frozenset(
    """cd ls rm mv cp ps df du ln vi ed sh ip id os db ui ux io js ts py pr ci vm ai ml pc tv qa vs ok
    cat man top dir pwd env git npm pip vim ssh tmp src bin usr etc var opt dev log tar zip sed awk cut tee dig scp ftp
    tty pid""".split()
)

# 조사 (닫힌 집합). 영어 단어 뒤에 바로 붙는 것들
JOSA = """
가 이 은 는 을 를 의 에 로 와 과 도 만 야 아 여 랑 나 라 서 께 며 고
에서 에게 에겐 에는 에도 에서는 에서도 에게는 에게도 에게서 에다 에다가 한테 한텐 한테는 한테도 한테서
으로 으로는 으로도 으로서 으로써 로는 로도 로서 로써 로부터 으로부터 까지 까지는 까지도 부터 부터는 부터도
마저 조차 처럼 처럼은 같이 보다 보다는 마다 밖에 이나 이라 이라고 라고 이라는 라는 이란 란 이랑 이든 든
이며 이고 이다 입니다 입니까 인데 인가 인지 이에요 예요 이야 이지 이죠 죠 이니까 니까 이면 면 이라서 라서
이라도 라도 이라면 라면 들 들이 들을 들은 들의 님 씨 적 적인 화 용 형 식 중 별
""".split()

# '하다/되다' 어미. 한국어 어절 목록에서 서로 다른 앞부분 12개 이상에 붙어 나온 것 중 깨끗한 것만 고름
VERBAL = """
한 하고 하는 해 할 하게 하지 해서 하다 해요 된 합니다 하면 했다 한다 했어 했어요 해야 하기 했던 하지만 되는
하네 하네요 했는데 한데 하죠 해도 하세요 했습니다 했고 하는데 했지만 했지 하면서 된다 하며 되고 하려고 하라
했을 해라 하러 하니 했죠 하자 할게 할게요 하니까 하라고 해봐 해줘 됐어 돼 됩니다 됐다 되어 되서 되면 되게
되네요 하셨어요 하겠습니다 해주세요 해준 해줄 해보자 해볼게
""".split()

DEFAULT_TAILS: tuple[str, ...] = tuple(dict.fromkeys(JOSA + VERBAL))


@dataclass(frozen=True)
class Split:
    stem: str  # 친 그대로 영어로 둘 앞부분 (키)
    tail: str  # 한글로 바꿀 꼬리 (키)

    def text(self) -> str:
        return self.stem + en_to_ko(self.tail)


def _is_syllables(s: str) -> bool:
    """온전한 한글 음절로만 된 글자 (낱자모가 없음)"""
    return bool(s) and all("\uac00" <= c <= "\ud7a3" for c in s)


def _is_repeat(s: str) -> bool:
    """같은 글자가 둘 이상 반복 (ㅋㅋ, ㅠㅠㅠ)"""
    return len(s) >= 2 and len(set(s)) == 1


class Lexicon:
    def __init__(
        self,
        english: frozenset[str],
        chat: frozenset[str],
        tails: tuple[str, ...] = DEFAULT_TAILS,
        short_ko: frozenset[str] = frozenset(),
        short_en: frozenset[str] = frozenset(),
        context_words: frozenset[str] = frozenset(),
        shape_p_en_min: float | None = SHAPE_P_EN_MIN,
        acronym_max_keys: int | None = ACRONYM_MAX_KEYS,
        free_stems: frozenset[str] = frozenset(),
        dev_abbr: frozenset[str] = frozenset(),
    ):
        self.english = english  # 소문자 영어 단어
        self.chat = chat  # 낱자모로만 된 한국어 어절 (ㅋㅋ, ㅠㅠ, ㄱㅅ ...)
        self.tails = tails
        self.tail_keys = frozenset(ko_to_en(t) for t in tails)
        self.short_ko = short_ko  # 영문 모드에서 한글로 바꿀 짧은 한국어 단어의 키 (dh=오)
        self.short_en = short_en  # 한글 모드에서 영어로 되돌릴 짧은 영어 단어의 키 (ci=챠, 소문자)
        self.context_words = context_words  # 영어 단어 바로 뒤에서 한글로 볼 낱말 (도, 로, 또)
        self.shape_p_en_min = shape_p_en_min  # None이면 영어 모양 규칙(english_shape)을 쓰지 않음 (예전 모델 파일)
        self.acronym_max_keys = acronym_max_keys  # None이면 대문자 약어 규칙(english_acronym)을 쓰지 않음 (예전 모델 파일)
        self.free_stems = free_stems  # 한글로 읽으면 온전한 음절이지만 한국어 어절의 시작으로는 드문 영어 단어의 키 (ci=챠, 소문자)
        self.dev_abbr = dev_abbr  # 대문자로 친 개발 약어(SQL, DNS)를 영어로 되돌릴 키 (소문자). DEV_ABBR 전부

    @staticmethod
    def short_korean_keys(ko_counts: dict[str, int], en_counts: dict[str, int]) -> frozenset[str]:
        """한국어에서 흔하고 영어에서 거의 안 나오는 짧은 한국어 단어의 키."""
        n_ko, n_en = sum(ko_counts.values()), sum(en_counts.values())
        keys = set()
        for w, c in ko_counts.items():
            if c < SHORT_KO_MIN_COUNT_4KEYS or not all("\uac00" <= ch <= "\ud7a3" for ch in w):
                continue
            k = ko_to_en(w)
            if len(k) > SHORT_KO_MAX_KEYS or k.lower() in DEV_KEEP:
                continue
            if len(k) < SHORT_KO_MAX_KEYS and c < SHORT_KO_MIN_COUNT:
                continue
            e = en_counts.get(k.lower(), 0)
            if (c / n_ko) / ((e + 0.5) / n_en) >= SHORT_KO_MIN_RATIO:
                keys.add(k)
        return frozenset(keys)

    @staticmethod
    def chat_korean_keys(chat_counts: dict[str, int], en_counts: dict[str, int]) -> frozenset[str]:
        """구어체 한국어에서 흔하고 영어에서 거의 안 나오는 채팅 자모의 키 (zz=ㅋㅋ, zzz=ㅋㅋㅋ, gg=ㅎㅎ, nn=ㅜㅜ)."""
        n_ko, n_en = sum(chat_counts.values()), sum(en_counts.values())
        keys = set()
        for w, c in chat_counts.items():
            if c < CHAT_KO_MIN_COUNT or not w or not all(is_loose_jamo(ch) for ch in w):
                continue
            k = ko_to_en(w)
            if len(k) < CHAT_KO_MIN_KEYS or k != k.lower() or k in DEV_KEEP or k in DEV_ABBR or k in CHAT_KEEP:
                continue
            if (c / n_ko) / ((en_counts.get(k, 0) + 0.5) / n_en) >= SHORT_KO_MIN_RATIO:
                keys.add(k)
        return frozenset(keys)

    @staticmethod
    def short_english_keys(en_counts: dict[str, int], ko_words: list[str]) -> frozenset[str]:
        """한글로 읽으면 온전한 음절인데 한국어 목록에 없고, 영어 자막에서 흔한 짧은 영어 단어의 키 (소문자)."""
        vocab = set(ko_words)
        keys = set()
        for k, c in en_counts.items():
            if c < SHORT_EN_MIN_COUNT or not SHORT_EN_MIN_KEYS <= len(k) <= SHORT_EN_MAX_KEYS:
                continue
            hangul = en_to_ko(k)
            if all("\uac00" <= ch <= "\ud7a3" for ch in hangul) and hangul not in vocab:
                keys.add(k)
        return frozenset(keys)

    @staticmethod
    def dev_abbr_short_keys(ko_counts: dict[str, int], chat: frozenset[str]) -> frozenset[str]:
        """DEV_ABBR 중 한글 모드로 쳤을 때 영어로 되돌려도 한국어와 겹치지 않는 키.

        읽기가 채팅 자모(ㅊㅇ이 아니라 ㅋㅋ 같은)이거나 같은 자모의 반복이면 빼고, 한국어 말뭉치에서 DEV_ABBR_KO_MAX번 이상 나오는 읽기도 뺌."""
        keys = set()
        for k in DEV_ABBR:
            hangul = en_to_ko(k)
            if hangul in chat or _is_repeat(hangul) or ko_counts.get(hangul, 0) >= DEV_ABBR_KO_MAX:
                continue
            keys.add(k)
        return frozenset(keys)

    @staticmethod
    def free_stem_keys(english: frozenset[str], ko_counts: dict[str, int], ko_words: list[str]) -> frozenset[str]:
        """한글로 읽으면 온전한 음절인데 그 읽기로 시작하는 한국어 어절이 드문 영어 단어의 키 (소문자).

        `ci`=챠로 시작하는 어절은 말뭉치에서 10번뿐이지만 `ale`=믿은 5,763번이라 ci+다돌면은 나누고 믿습니다는 안 나눔."""
        vocab = set(ko_words)
        starts: dict[str, int] = {}
        for w, c in ko_counts.items():
            if w in vocab and _is_syllables(w):
                for k in range(1, len(w) + 1):
                    starts[w[:k]] = starts.get(w[:k], 0) + c
        keys = set()
        for k in english:
            if not (k.isascii() and k.isalpha()) or len(k) > FREE_STEM_MAX_KEYS:
                continue
            if len(k) < MIN_STEM and k not in SHORT_STEMS:
                continue
            hangul = en_to_ko(k)
            if _is_syllables(hangul) and starts.get(hangul, 0) <= FREE_STEM_MAX_STARTS:
                keys.add(k)
        return frozenset(keys)

    @classmethod
    def build(
        cls,
        en_words: list[str],
        ko_words: list[str],
        tails: tuple[str, ...] = DEFAULT_TAILS,
        ko_counts: dict[str, int] | None = None,
        en_counts: dict[str, int] | None = None,
        chat_counts: dict[str, int] | None = None,
    ) -> Lexicon:
        # SHORT_STEMS는 정의상 영어 약어라서 단어 목록에 없어도 사전에 넣음 (js, py, ux, vm)
        english = frozenset(w.lower() for w in en_words if len(w) >= 2) | frozenset(SHORT_STEMS) | frozenset(DEV_ABBR)
        chat = frozenset(w for w in ko_words if w and all(is_loose_jamo(c) for c in w))
        short_ko = cls.short_korean_keys(ko_counts, en_counts) if ko_counts and en_counts else frozenset()
        if chat_counts and en_counts:
            short_ko |= cls.chat_korean_keys(chat_counts, en_counts)
        short_en = cls.short_english_keys(en_counts, ko_words) if en_counts else frozenset()
        if ko_counts:
            short_en |= cls.dev_abbr_short_keys(ko_counts, chat)
        free_stems = cls.free_stem_keys(english, ko_counts, ko_words) if ko_counts else frozenset()
        return cls(english, chat, tails, short_ko, short_en, frozenset(CONTEXT_WORDS), free_stems=free_stems, dev_abbr=frozenset(DEV_ABBR))

    def to_dict(self) -> dict:
        return {
            "english": sorted(self.english),
            "chat": sorted(self.chat),
            "tail_keys": sorted(self.tail_keys),
            "short_ko": sorted(self.short_ko),
            "short_en": sorted(self.short_en),
            "context_words": sorted(self.context_words),
            "free_stems": sorted(self.free_stems),
            "dev_abbr": sorted(self.dev_abbr),
            "free_tail_min_keys": FREE_TAIL_MIN_KEYS,
            "free_tail_p_ko_min": FREE_TAIL_P_KO_MIN,
            "short_stems": list(SHORT_STEMS),
            "min_stem": MIN_STEM,
            "stem_p_ko_max": STEM_P_KO_MAX,
            "en_stem_p_ko_max": EN_STEM_P_KO_MAX,
            "consonant_only_min_len": CONSONANT_ONLY_MIN_LEN,
            "shape_p_en_min": self.shape_p_en_min,
            "acronym_max_keys": self.acronym_max_keys,
            "shape_min_keys": SHAPE_MIN_KEYS,
            "shape_jamo_ratio_min": SHAPE_JAMO_RATIO_MIN,
            "chat_vowels": CHAT_VOWELS,
        }

    @classmethod
    def from_dict(cls, d: dict) -> Lexicon:
        # tails는 한글 꼬리 목록인데 저장하지 않고 키만 저장하므로, 키 집합을 그대로 씀
        lex = cls(frozenset(d["english"]), frozenset(d["chat"]), (), frozenset(d.get("short_ko", ())),
                  frozenset(d.get("short_en", ())), frozenset(d.get("context_words", ())), d.get("shape_p_en_min"),
                  d.get("acronym_max_keys"), frozenset(d.get("free_stems", ())), frozenset(d.get("dev_abbr", ())))
        lex.tail_keys = frozenset(d["tail_keys"])
        return lex

    def is_stem(self, stem: str, mode: str, det: Detector | None) -> bool:
        """영어 앞부분으로 볼 수 있는가.

        한글로 읽었을 때 낱자모가 남으면 영어임: 온전한 한국어 단어에는 나오지 않는 모양이라 모드와 상관없음.
        아니면 트리가 한국어 같다고 보지 않아야 함 (det가 없으면 영문 모드에서는 이 검사를 건너뜀)."""
        low = stem.lower()
        if self.acronym_shape(stem):  # TC, QA: 사전에 없어도 약어이면 영어 앞부분
            return True
        if low not in self.english:
            return False
        if len(stem) < MIN_STEM and low not in SHORT_STEMS:
            return False
        if any(is_loose_jamo(c) for c in en_to_ko(stem)):
            return True
        if mode == "en":
            return det is None or det.predict(stem, "en").p_ko <= EN_STEM_P_KO_MAX
        return det is not None and det.predict(stem, "ko").p_ko <= STEM_P_KO_MAX

    def is_tail(self, keys: str) -> bool:
        """꼬리 하나이거나, 꼬리 둘을 이어 붙인 것(`까지해줘`=까지+해줘, `에서는`처럼 목록에 없는 조합)이면 참."""
        if keys in self.tail_keys:
            return True
        return any(keys[:j] in self.tail_keys and keys[j:] in self.tail_keys for j in range(1, len(keys)))

    def split(self, keys: str, mode: str, det: Detector | None = None) -> Split | None:
        """영어 앞부분 + 한국어 꼬리로 나눔. 가장 긴 앞부분을 고름. 토큰 전체가 영어 단어이면 나누지 않음.

        영문 모드로 친 한국어(`싶은`=tlvdms)가 사전의 잡음 단어 tlv + 꼬리로 갈라지지 않게 앞부분이 영어처럼 보이는지
        봄 (is_stem). 이 검사가 없으면 영문 모드로 친 보류 한국어 단어의 0.50%를 잘못 나눔."""
        n = len(keys)
        if n < 3 or keys.lower() in self.english:
            return None
        best: Split | None = None
        # 한글 모드에서만 봄: 영문 모드는 오판이 적고(0.024%), 막으면 gpt를·cmd에서 같은 개발 용어가 안 나뉨
        whole_syllables = mode == "ko" and _is_syllables(en_to_ko(keys))
        for i in range(2, n):
            if (self.is_tail(keys[i:]) and self.is_stem(keys[:i], mode, det)
                    and not (whole_syllables and self.korean_start(keys[:i]))):
                best = Split(keys[:i], keys[i:])
        return best if best is not None else self.free_split(keys, mode, det)

    def korean_start(self, stem: str) -> bool:
        """한글 모드로 친 토큰 전체가 온전한 한글로 읽힐 때, 앞부분이 흔한 한국어 어절의 시작으로 읽혀 나누면 안 되는가 (`믿을`=ale+을, `책을`=cor+을).

        앞부분이 온전한 음절로 읽히고 free_stems(한국어 어절 시작으로 드문 영어 단어)에 없으면 참. 약어 모양(TC)과
        free_stems가 없는 예전 모델 파일에서는 거짓."""
        if not self.free_stems or self.acronym_shape(stem):
            return False
        hangul = en_to_ko(stem)
        if not _is_syllables(hangul):
            return False
        low = stem.lower()
        return not (low in self.free_stems and hangul == en_to_ko(low))

    def is_free_stem(self, stem: str, keys: str) -> bool:
        """꼬리가 조사가 아닌 분리(7번)에서 앞부분으로 볼 수 있는 영어 단어인가. keys는 앞부분과 꼬리를 이어 붙인 토큰 전체."""
        if not (stem.isascii() and stem.isalpha()):
            return False
        hangul = en_to_ko(stem)
        low = stem.lower()
        if _is_syllables(hangul):
            # Shift로 읽기가 달라지는 키(The)는 목록을 고른 소문자 읽기와 다르므로 제외함
            return low in self.free_stems and hangul == en_to_ko(low)
        # 낱자모가 남는 앞부분(pr=ㅔㄱ)은 채팅 자모나 반복이 아니고, 이어 붙여 읽어도 낱자모가 남을 때만
        return hangul not in self.chat and not _is_repeat(hangul) and not _is_syllables(en_to_ko(keys))

    def free_split(self, keys: str, mode: str, det: Detector | None) -> Split | None:
        """영어 앞부분 + 띄어쓰기 없이 붙은 한국어 (`ci다돌면`, `PR올리고`). 조사 목록에 없는 꼬리라서 트리로 꼬리를 확인함.

        꼬리는 FREE_TAIL_MIN_KEYS키 이상이고, 한글로 읽으면 온전한 음절이며, 트리의 P(KO)가 FREE_TAIL_P_KO_MIN 이상이어야 함.
        앞부분은 is_stem과 is_free_stem을 모두 통과해야 함. 가장 긴 앞부분을 고름."""
        if det is None or not self.free_stems:  # 예전 모델 파일(free_stems 없음)에서는 쓰지 않음
            return None
        best: Split | None = None
        for i in range(2, len(keys) - FREE_TAIL_MIN_KEYS + 1):
            stem, tail = keys[:i], keys[i:]
            if (_is_syllables(en_to_ko(tail)) and self.is_free_stem(stem, keys)
                    and det.predict(tail, mode).p_ko >= FREE_TAIL_P_KO_MIN and self.is_stem(stem, mode, det)):
                best = Split(stem, tail)
        return best

    def english_only(self, keys: str, mode: str) -> bool:
        """한글 모드로 친 영어 사전 단어가 한글로 읽으면 낱모음이 남고 채팅 자모도 아니면 참.

        낱자음만 남으면 채팅 약어(ㅅㄱ 같은)와 모양이 같아서 CONSONANT_ONLY_MIN_LEN 글자부터 바꿈."""
        if mode != "ko" or len(keys) < 2 or keys.lower() not in self.english:
            return False
        hangul = en_to_ko(keys)
        loose = [c for c in hangul if is_loose_jamo(c)]
        if not loose:
            return False
        if all(is_loose_consonant(c) for c in loose) and len(keys) < CONSONANT_ONLY_MIN_LEN:
            return False
        return hangul not in self.chat and not _is_repeat(hangul)

    def english_shape(self, keys: str, mode: str, det: Detector) -> bool:
        """한글 모드로 친 영문자 토큰이 영어 모양이고 트리도 영어 쪽으로 기울었으면 참 (7번 규칙)."""
        if self.shape_p_en_min is None or mode != "ko" or len(keys) < SHAPE_MIN_KEYS or not re.fullmatch(r"[A-Za-z]+", keys):
            return False
        hangul = en_to_ko(keys)
        loose = [c for c in hangul if is_loose_jamo(c)]
        if len(loose) < SHAPE_JAMO_RATIO_MIN * len(hangul):
            return False
        if not any(c >= "ㅏ" and c not in CHAT_VOWELS for c in loose):
            return False
        if any(a == b for a, b in zip(hangul, hangul[1:])) or hangul in self.chat:
            return False
        return 1.0 - det.predict(keys, mode).p_ko >= self.shape_p_en_min

    def acronym_shape(self, keys: str) -> bool:
        """대문자 약어 모양이면 참 (8번 규칙). 모드와 상관없이 키만 봄.

        모두 대문자(2~ACRONYM_MAX_KEYS글자)이고, 한글에서 Shift가 의미 없는 글자(QWERTOP 밖)가 하나 이상 있고, 같은 글자의 반복이 아니고
        채팅 자모가 아니어야 함. QWERTOP로 시작하면 Shift가 이어진 한국어일 수 있어서, Shift를 뗀 읽기(첫 글자와 QWERTOP만 대문자로 둠)로도
        낱자모가 남아야 함 (뒤의 QWERTOP는 대문자로 둔 읽기와 소문자로 바꾼 읽기 둘 다)."""
        if self.acronym_max_keys is None or not 2 <= len(keys) <= self.acronym_max_keys or not re.fullmatch(r"[A-Z]+", keys):
            return False
        if all(c in KO_SHIFT_KEYS for c in keys) or _is_repeat(keys):
            return False
        if en_to_ko(keys) in self.chat:
            return False
        if keys[0] in KO_SHIFT_KEYS:
            # 뒤의 QWERTOP 대문자는 진짜 Shift인지 이어진 Shift인지 알 수 없으므로 둘 다로 읽어 봄
            keep = keys[0] + "".join(c if c in KO_SHIFT_KEYS else c.lower() for c in keys[1:])
            lower = keys[0] + keys[1:].lower()
            return all(any(is_loose_jamo(c) for c in en_to_ko(r)) for r in (keep, lower))
        return True

    def english_acronym(self, keys: str, mode: str) -> bool:
        """한글 모드로 친 대문자 약어(TC=ㅆㅊ)이면 참. 영문 모드에서는 이미 영어로 보임."""
        return mode == "ko" and self.acronym_shape(keys)

    def english_prefix(self, keys: str) -> bool:
        """영어 사전에 이 키(소문자)로 시작하는 단어가 있으면 참 (치는 중인 영어 단어일 수 있음)."""
        if not hasattr(self, "_sorted_english"):
            self._sorted_english = sorted(self.english)
        low = keys.lower()
        i = bisect.bisect_left(self._sorted_english, low)
        return i < len(self._sorted_english) and self._sorted_english[i].startswith(low)

    def stem_with_partial_tail(self, keys: str) -> bool:
        """앞부분이 영어 사전 단어이고 나머지가 조사/어미 키의 앞부분이면 참 (`githubd`=github + 에의 앞부분).
        영문 모드에서 치는 중 바꾸기를 막는 데 씀: 단어가 끝나면 영어 + 조사로 나뉠 수 있음."""
        if not hasattr(self, "_tail_prefixes"):
            self._tail_prefixes = frozenset(t[:i] for t in self.tail_keys for i in range(1, len(t) + 1))
        low = keys.lower()
        return any(keys[i:] in self._tail_prefixes and ((i >= MIN_STEM and low[:i] in self.english) or self.acronym_shape(keys[:i]))
                   for i in range(2, len(keys)))

    def short_korean(self, keys: str, mode: str) -> bool:
        """영문 모드로 친 짧은 한국어 단어(dh=오)이면 참. 한글 모드에서는 이미 한글로 보임.

        Shift가 이어진 채 친 키(soRJ)도 목록의 soRj로 찾음."""
        return mode == "en" and unstick_shift(keys) in self.short_ko

    def short_english(self, keys: str, mode: str) -> bool:
        """한글 모드로 친 짧은 영어 단어(ci=챠)이면 참. 영문 모드에서는 이미 영어로 보임.

        Shift로 읽기가 달라지는 키(The=쏟)는 목록을 고른 소문자 읽기와 다르므로 제외함 (CI, AND는 같은 읽기라 포함).
        단, 모든 글자를 대문자로 친 두 글자 이상의 토큰(THE, SQL, DNS)은 읽기가 달라지거나 한국어와 겹쳐도 영어로 봄: 한국어를 모든 글자에
        Shift를 눌러 칠 일이 없기 때문이고, 대상은 short_en과 개발 약어(dev_abbr)임."""
        if mode != "ko":
            return False
        low = keys.lower()
        if low in self.short_en and en_to_ko(keys) == en_to_ko(low):
            return True
        return len(keys) >= 2 and keys.isascii() and keys.isalpha() and keys.isupper() and (low in self.short_en or low in self.dev_abbr)

    def is_context_word(self, keys: str, mode: str) -> bool:
        """영문 모드로 친 키가 한글로 읽으면 도, 로, 또(eh, fh, Eh)이면 참. 앞 단어가 영어일 때만 한글로 바꾸는 것은 Session이 정함."""
        return mode == "en" and en_to_ko(keys) in self.context_words

    def english_alnum(self, keys: str, mode: str) -> bool:
        """한글 모드로 친 영어 + 숫자 토큰(e2e=ㄷ2ㄷ, k8s=ㅏ8ㄴ)이면 참.

        글자로 시작하고 숫자가 하나 이상 있는 영문자/숫자 토큰에서, 숫자로 나눈 조각이 모두 한글로 읽으면 낱자모가 남아야 함.
        한 글자 조각은 항상 낱자모라서 그것만으로는 근거가 안 되므로 모두 낱자모여야 하고, 두 글자 이상인 조각은 채팅 자모나
        같은 자모의 반복(ㅋㅋ2)이 아니어야 함. 조각 하나라도 온전한 한글로 읽히면(gks2=한2, abc123=뮻123) 한국어일 수 있어 건드리지 않음."""
        if mode != "ko" or not re.fullmatch(r"[A-Za-z][A-Za-z0-9]*", keys) or not re.search(r"[0-9]", keys):
            return False
        for run in re.split(r"[0-9]+", keys):
            if not run:
                continue
            hangul = en_to_ko(run)
            if not any(is_loose_jamo(c) for c in hangul):
                return False
            if len(run) > 1 and (hangul in self.chat or _is_repeat(hangul)):
                return False
        return True
