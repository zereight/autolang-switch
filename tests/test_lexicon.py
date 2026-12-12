import unittest
from types import SimpleNamespace

from autolang.engine import en_to_ko, ko_to_en
from autolang.lexicon import CONSONANT_ONLY_MIN_LEN, DEV_ABBR, Lexicon, Split

ENGLISH = ["low", "react", "api", "git", "pi", "in", "work", "ui", "tr", "hmm", "go", "bb", "zz", "sha", "tlv", "push"]
KOREAN = ["ㅋㅋ", "ㅠㅠ", "ㄱㅅ", "안녕", "ㅅㄱ"]


class FakeDetector:
    """트리 대신 쓰는 고정 판정: 한국어 꼬리로 정한 키만 P(KO) 0.99, 나머지는 영어 앞부분처럼 낮음"""

    def __init__(self, korean_keys, default=0.0):
        self.korean_keys = set(korean_keys)
        self.default = default

    def predict(self, keys, mode):
        p = 0.99 if keys in self.korean_keys else (0.2 if mode == "ko" else self.default)
        return SimpleNamespace(p_ko=p)


class FreeTailTest(unittest.TestCase):
    """영어 단어 + 띄어쓰기 없이 붙은 한국어 (ci다돌면): 조사 목록에 없는 꼬리"""

    def setUp(self):
        words = ["다돌면", "올리고", "믿습니다", "책임을", "재밌어요"]
        english = ENGLISH + ["ci", "ale", "cor", "zzz"]
        # ale=믿, cor=책으로 시작하는 한국어는 많고, ci=챠로 시작하는 한국어는 없음
        counts = {"믿습니다": 5000, "책임을": 3000, "다돌면": 3, "올리고": 400}
        self.lex = Lexicon.build(english, KOREAN + words, ko_counts=counts)
        self.det = FakeDetector({ko_to_en(w) for w in words})

    def split(self, keys, mode):
        return self.lex.split(keys, mode, self.det)

    def test_syllable_stem_that_rarely_starts_korean_words(self):
        # ci=챠: 한글 모드에서는 화면에 챠다돌면으로 보임
        for mode in ("en", "ko"):
            sp = self.split("ci" + ko_to_en("다돌면"), mode)
            self.assertEqual(sp, Split("ci", "ekehfaus"), mode)
            self.assertEqual(sp.text(), "ci다돌면")
        self.assertEqual(self.split("CI" + ko_to_en("다돌면"), "ko").text(), "CI다돌면")

    def test_stem_with_stray_jamo(self):
        # pr=ㅔㄱ: 낱자모가 남아서 온전한 한국어 시작과 겹치지 않음
        for mode in ("en", "ko"):
            self.assertEqual(self.split("pr" + ko_to_en("올리고"), mode).text(), "pr올리고")
        self.assertEqual(self.split("PR" + ko_to_en("올리고"), "ko").text(), "PR올리고")
        self.assertEqual(self.split("api" + ko_to_en("올리고"), "en").text(), "api올리고")

    def test_stem_that_commonly_starts_korean_words_is_not_split(self):
        # 믿습니다=ale+습니다, 책임을=cor+임을
        for word in ("믿습니다", "책임을"):
            for mode in ("en", "ko"):
                self.assertIsNone(self.split(ko_to_en(word), mode), (word, mode))
        self.assertNotIn("ale", self.lex.free_stems)
        self.assertNotIn("cor", self.lex.free_stems)
        self.assertIn("ci", self.lex.free_stems)

    def test_josa_split_skips_common_korean_start_in_korean_mode(self):
        # 한글 모드로 친 믿을=ale+을, 책을=cor+을: 토큰 전체가 온전한 한글이고 앞부분이 흔한 한국어 시작
        for word in ("믿을", "책을", "믿고"):
            self.assertIsNone(self.split(ko_to_en(word), "ko"), word)
        # 영문 모드는 그대로 나눔 (gpt를, cmd에서 같은 개발 용어를 지킴)
        self.assertEqual(self.split(ko_to_en("믿을"), "en"), Split("ale", "dmf"))
        # free_stems에 있는 앞부분(ci=챠)과 약어, 낱자모가 남는 앞부분은 한글 모드에서도 나눔
        self.assertEqual(self.split("ci" + ko_to_en("를"), "ko").text(), "ci를")
        self.assertEqual(self.split("TC" + ko_to_en("를"), "ko").text(), "TC를")
        self.assertEqual(self.split("api" + ko_to_en("를"), "ko").text(), "api를")
        # 예전 모델 파일(free_stems 없음)은 예전처럼 나눔
        old = Lexicon.from_dict({k: v for k, v in self.lex.to_dict().items() if not k.startswith("free_")})
        self.assertEqual(old.split(ko_to_en("믿을"), "ko", self.det), Split("ale", "dmf"))

    def test_chat_jamo_stem_is_not_split(self):
        # zzz=ㅋㅋㅋ + 재밌어요
        self.assertIsNone(self.split("zzz" + ko_to_en("재밌어요"), "ko"))

    def test_short_tail_is_not_split(self):
        # 꼬리 5키(다돌)는 짧아서 우연히 한국어처럼 읽힐 수 있음
        self.assertIsNone(self.lex.split("ci" + ko_to_en("다돌"), "ko", FakeDetector({"ekehf"})))
        self.assertIsNotNone(self.lex.split("ci" + ko_to_en("다돌면"), "ko", self.det))

    def test_tail_must_be_confident_korean(self):
        # 트리가 꼬리를 한국어로 확신하지 않으면 나누지 않음 (P(KO) 0.97 미만)
        weak = FakeDetector((), default=0.9)
        self.assertIsNone(self.lex.split("ci" + ko_to_en("다돌면"), "en", weak))

    def test_josa_split_is_unchanged_and_wins(self):
        self.assertEqual(self.split("lowrk", "en"), Split("low", "rk"))
        self.assertEqual(self.split("pushgownj", "ko").text(), "push해줘")

    def test_needs_detector_and_free_stems(self):
        keys = "ci" + ko_to_en("다돌면")
        self.assertIsNone(self.lex.split(keys, "en"))  # 트리 없이는 꼬리를 확인할 수 없음
        # 예전 모델 파일(free_stems 없음)에서는 쓰지 않음
        old = Lexicon.from_dict({k: v for k, v in self.lex.to_dict().items() if not k.startswith("free_")})
        self.assertIsNone(old.split(keys, "en", self.det))
        self.assertIsNotNone(Lexicon.from_dict(self.lex.to_dict()).split(keys, "en", self.det))

    def test_whole_english_word_is_not_split(self):
        self.assertIsNone(self.split("zzz", "ko"))
        self.assertIsNone(self.split("work", "ko"))


class SplitTest(unittest.TestCase):
    def setUp(self):
        self.lex = Lexicon.build(ENGLISH, KOREAN)

    def test_english_stem_with_particle_in_en_mode(self):
        # 영문 모드로 친 low가: 앞은 그대로, 꼬리만 한글로
        sp = self.lex.split("lowrk", "en")
        self.assertEqual(sp, Split("low", "rk"))
        self.assertEqual(sp.text(), "low가")

    def test_english_stem_with_particle_in_ko_mode(self):
        # 한글 모드로 친 low로: 화면에는 ㅣㅐㅈ로. 앞은 영어로 되돌리고 꼬리는 한글로
        self.assertEqual(self.lex.split("lowfh", "ko").text(), "low로")

    def test_particles_and_endings(self):
        self.assertEqual(self.lex.split("apifmf", "en").text(), "api를")
        self.assertEqual(self.lex.split("reactdmfh", "en").text(), "react으로")
        self.assertEqual(self.lex.split("gitgoTdj", "en").text(), "git했어")

    def test_two_tails_chained(self):
        # push까지해줘를 한글 모드로 치면 ㅔㅕ노까지해줘: 까지 + 해줘를 이어 붙인 꼬리도 하나로 봄
        for mode in ("en", "ko"):
            sp = self.lex.split("pushRkwlgownj", mode)
            self.assertEqual(sp, Split("push", "Rkwlgownj"))
            self.assertEqual(sp.text(), "push까지해줘")
        # 한쪽이 꼬리가 아니면 나누지 않음
        self.assertIsNone(self.lex.split("pushRkwlxx", "en"))
        self.assertIsNone(self.lex.split("pushxxgownj", "ko"))
        # 꼬리 하나는 그대로 나눔
        self.assertEqual(self.lex.split("pushgownj", "ko").text(), "push해줘")

    def test_uppercase_stem_keeps_case(self):
        self.assertEqual(self.lex.split("Reactrk", "en").text(), "React가")
        self.assertEqual(self.lex.split("APIfmf", "ko").text(), "API를")

    def test_short_stem_needs_whitelist(self):
        self.assertEqual(self.lex.split("uifmf", "en").text(), "ui를")
        # 'go'는 흔한 단어라 두 글자 앞부분으로 쓰지 않음
        self.assertIsNone(self.lex.split("gorkrk", "en"))

    def test_short_stems_are_in_the_lexicon_by_definition(self):
        # js는 단어 목록에 없어도 약어 허용 목록에 있으면 앞부분으로 씀
        self.assertEqual(self.lex.split("jsdmfh", "en").text(), "js으로")
        self.assertEqual(self.lex.split("pifmf", "en").text(), "pi를")

    def test_whole_english_word_is_not_split(self):
        # work = wo + rk 로 보면 안 됨
        self.assertIsNone(self.lex.split("work", "en"))
        self.assertIsNone(self.lex.split("work", "ko"))

    def test_unknown_stem_is_not_split(self):
        self.assertIsNone(self.lex.split("dkssudrk", "en"))
        self.assertIsNone(self.lex.split("xyzrk", "en"))

    def test_no_stem_means_no_split(self):
        self.assertIsNone(self.lex.split("rk", "en"))
        self.assertIsNone(self.lex.split("lowrk"[:2], "en"))

    def test_korean_word_typed_in_en_mode_is_not_split(self):
        # 영문 모드로 친 한국어는 사전의 잡음 단어(tlv)가 앞부분으로 잡혀 갈라지면 안 됨. 한국어 같은 앞부분은 거름
        class Det:
            def predict(self, keys, mode):
                class P:
                    p_ko = 0.97 if keys == "tlv" else 0.0  # tlv는 한국어 키처럼 보임

                return P()

        self.assertIsNone(self.lex.split("tlvdms", "en", Det()))
        self.assertEqual(self.lex.split("lowdms", "en", Det()).text(), "low은")
        self.assertIsNotNone(self.lex.split("tlvdms", "en", None))  # 검사가 없으면 갈라짐 (이 테스트가 검사를 지킴)

    def test_ko_mode_stem_must_not_look_korean(self):
        class Det:
            def __init__(self, p_ko):
                self.p_ko = p_ko

            def predict(self, keys, mode):
                class P:
                    pass

                p = P()
                p.p_ko = self.p_ko
                p.switch = False
                return p

        # git은 한글로 읽으면 한 음절(햣)이라 낱자모가 없음 -> 트리가 한국어 같다고 하면 나누지 않음
        self.assertIsNone(self.lex.split("gitdl", "ko", Det(0.9)))
        self.assertEqual(self.lex.split("gitdl", "ko", Det(0.2)).text(), "git이")

    def test_roundtrip(self):
        again = Lexicon.from_dict(self.lex.to_dict())
        self.assertEqual(again.split("lowrk", "en"), Split("low", "rk"))
        self.assertEqual(again.english, self.lex.english)
        self.assertEqual(again.chat, self.lex.chat)


class EnglishOnlyTest(unittest.TestCase):
    def setUp(self):
        self.lex = Lexicon.build(ENGLISH + ["react", "ctrl", "tq"], KOREAN)

    def test_short_english_with_stray_vowels(self):
        for word in ("pi", "low", "in", "ui", "api"):
            self.assertTrue(self.lex.english_only(word, "ko"), word)

    def test_only_in_ko_mode(self):
        self.assertFalse(self.lex.english_only("low", "en"))

    def test_chat_jamo_and_repeats_are_kept(self):
        for word in ("zz", "bb", "tr"):
            self.assertFalse(self.lex.english_only(word, "ko"), word)

    def test_hangul_syllable_result_is_left_to_the_tree(self):
        self.assertFalse(self.lex.english_only("go", "ko"))  # go -> 해

    def test_consonant_only_needs_length(self):
        self.assertTrue(self.lex.english_only("react", "ko"))  # ㄱㄷㅁㅊㅅ
        self.assertFalse(self.lex.english_only("tr", "ko"))  # ㅅㄱ (채팅 약어)

    def test_unknown_word_is_left_alone(self):
        self.assertFalse(self.lex.english_only("qjx", "ko"))


class ShortKoreanTest(unittest.TestCase):
    def setUp(self):
        ko_counts = {"오": 5000, "아": 4000, "그": 4000, "해": 3000, "이": 100, "안녕": 9000,
                     "내꺼": 30, "해요": 5800, "아이": 100, "알": 100, "가나": 29, "재가": 1500, "안녕하세요": 9000}
        # 영어 말뭉치: go는 아주 흔함, dh와 rm은 드묾. 합계가 커야 상대 빈도가 의미 있음
        en_counts = {"the": 10_000_000, "go": 900_000, "dh": 2, "rm": 500, "work": 300_000}
        self.lex = Lexicon.build(ENGLISH, KOREAN, ko_counts=ko_counts, en_counts=en_counts)

    def test_frequent_korean_syllable_typed_in_en_mode(self):
        self.assertIn("dh", self.lex.short_ko)  # 오
        self.assertTrue(self.lex.short_korean("dh", "en"))
        self.assertFalse(self.lex.short_korean("dh", "ko"))  # 한글 모드에서는 이미 한글로 보임

    def test_common_english_word_is_not_converted(self):
        self.assertNotIn("go", self.lex.short_ko)  # 해: 영어 go가 훨씬 흔함

    def test_dev_commands_are_not_converted(self):
        self.assertNotIn("rm", self.lex.short_ko)  # 그: 명령이라 한글로 바꾸면 안 됨

    def test_rare_korean_word_is_not_converted(self):
        self.assertNotIn("dl", self.lex.short_ko)  # 이: 횟수가 모자람

    def test_only_up_to_four_keys(self):
        self.assertNotIn("dkssud", self.lex.short_ko)  # 안녕은 짧지 않음 (트리가 판정)
        self.assertNotIn("dkssudgktpdy", self.lex.short_ko)

    def test_four_keys_need_fewer_occurrences_than_shorter_words(self):
        self.assertIn("soRj", self.lex.short_ko)  # 내꺼: 30회여도 네 글자는 철자가 겹치지 않음
        self.assertIn("gody", self.lex.short_ko)  # 해요
        self.assertIn("dkdl", self.lex.short_ko)  # 아이: 100회
        self.assertNotIn("dkf", self.lex.short_ko)  # 알(3키): 같은 100회여도 모자람
        self.assertNotIn("rksk", self.lex.short_ko)  # 가나(4키): 30회 미만
        self.assertNotIn("work", self.lex.short_ko)  # 재가: 영어 work가 훨씬 흔함

    def test_chat_jamo_common_in_korean_and_rare_in_english(self):
        en_counts = {"the": 10_000_000, "zz": 3, "dd": 50_000, "bb": 20}
        chat_counts = {"영화": 20_000, "ㅋㅋ": 2700, "ㅋㅋㅋ": 1500, "ㅇㅇ": 130, "ㅠㅠ": 29, "ㅋ": 1300, "ㅉㅉㅉ": 96, "ㅈㄴ": 41, "ㄹㅇ": 41}
        lex = Lexicon.build(ENGLISH, KOREAN, ko_counts={"오": 5000}, en_counts=en_counts, chat_counts=chat_counts)
        self.assertTrue(lex.short_korean("zz", "en"))  # ㅋㅋ
        self.assertTrue(lex.short_korean("zzz", "en"))  # ㅋㅋㅋ
        self.assertFalse(lex.short_korean("zz", "ko"))  # 한글 모드에서는 이미 ㅋㅋ로 보임
        self.assertFalse(lex.short_korean("ZZ", "en"))  # 대문자로 친 것은 그대로
        self.assertNotIn("dd", lex.short_ko)  # ㅇㅇ: 영어 dd가 흔함
        self.assertNotIn("bb", lex.short_ko)  # ㅠㅠ: 횟수가 모자람
        self.assertNotIn("z", lex.short_ko)  # ㅋ: 키 하나는 바꾸지 않음
        self.assertNotIn("WWW", lex.short_ko)  # ㅉㅉㅉ: Shift가 든 키는 뺌
        self.assertNotIn("ws", lex.short_ko)  # ㅈㄴ: 개발 약어 ws
        self.assertNotIn("fd", lex.short_ko)  # ㄹㅇ: file descriptor
        self.assertEqual(Lexicon.build(ENGLISH, KOREAN, ko_counts={"오": 5000}, en_counts=en_counts).short_ko & {"zz", "zzz"}, frozenset())

    def test_shift_held_keys_are_found_by_their_released_form(self):
        self.assertTrue(self.lex.short_korean("soRJ", "en"))
        self.assertTrue(self.lex.short_korean("soRj", "en"))
        self.assertFalse(self.lex.short_korean("soRJ", "ko"))
        self.assertFalse(self.lex.short_korean("SORJ", "en"))  # 전부 대문자는 약어나 CapsLock이라 되돌리지 않음

    def test_roundtrip_and_old_models(self):
        again = Lexicon.from_dict(self.lex.to_dict())
        self.assertEqual(again.short_ko, self.lex.short_ko)
        old = self.lex.to_dict()
        del old["short_ko"]  # 짧은 한국어 목록이 없는 예전 모델 파일
        self.assertEqual(Lexicon.from_dict(old).short_ko, frozenset())

    def test_no_counts_means_no_rule(self):
        self.assertEqual(Lexicon.build(ENGLISH, KOREAN).short_ko, frozenset())


class EnglishAlnumTest(unittest.TestCase):
    def setUp(self):
        self.lex = Lexicon.build(ENGLISH, KOREAN)

    def test_english_with_digits_typed_in_korean_mode(self):
        # e2e=ㄷ2ㄷ, k8s=ㅏ8ㄴ, web3=ㅈ듀3: 숫자 앞뒤 조각이 모두 낱자모가 남는 모양
        for keys in ("e2e", "k8s", "i18n", "a11y", "mp3", "web3", "s3", "h264", "b2b", "r2d2", "x86", "E2E", "K8s", "react18"):
            with self.subTest(keys=keys):
                self.assertTrue(self.lex.english_alnum(keys, "ko"))

    def test_english_mode_is_left_alone(self):
        self.assertFalse(self.lex.english_alnum("e2e", "en"))

    def test_korean_that_may_be_intended_stays(self):
        # 조각 하나라도 온전한 한글로 읽히면 한국어일 수 있음 (한2, 안녕123, 뮻123, 해2)
        for keys in ("gks2", "dkssud123", "abc123", "go2", "gks2r", "gks2zz", "rkrk2"):
            with self.subTest(keys=keys):
                self.assertFalse(self.lex.english_alnum(keys, "ko"))

    def test_chat_jamo_runs_of_two_or_more_are_blocked_but_single_letters_are_not(self):
        for keys in ("zz2", "tr2", "ee2"):  # ㅋㅋ(채팅), ㅅㄱ(채팅), ㄷㄷ(같은 자모 반복)
            with self.subTest(keys=keys):
                self.assertFalse(self.lex.english_alnum(keys, "ko"))
        self.assertTrue(self.lex.english_alnum("e2e", "ko"))  # 한 글자 조각 ㄷ은 채팅 목록에 있어도 근거에서 뺌

    def test_needs_a_leading_letter_a_digit_and_only_ascii_alphanumerics(self):
        for keys in ("", "e", "123", "2e", "e2e-", "e2 e", "e2é"):
            with self.subTest(keys=keys):
                self.assertFalse(self.lex.english_alnum(keys, "ko"))


class ContextWordTest(unittest.TestCase):
    def test_words_follow_the_constant(self):
        lex = Lexicon.build(ENGLISH, KOREAN)
        self.assertEqual(lex.context_words, frozenset({"도", "로", "또"}))
        self.assertTrue(lex.is_context_word("eh", "en"))
        self.assertFalse(lex.is_context_word("eh", "ko"))  # 한글 모드에서는 이미 도로 보임
        for keys in ("dp", "sms", "ehl", "e"):  # 에(DP), 는(SMS)은 약어와 겹쳐서 뺌
            self.assertFalse(lex.is_context_word(keys, "en"), keys)

    def test_matches_the_hangul_reading_so_shift_variants_are_included(self):
        lex = Lexicon.build(ENGLISH, KOREAN)
        # Shift+E는 ㄸ이라 Eh=또. 쌍자음이 아닌 키의 대문자(Fh, FH, eH)는 소문자와 같은 읽기
        for keys, hangul in (("eh", "도"), ("Eh", "또"), ("EH", "또"), ("fh", "로"), ("Fh", "로"), ("FH", "로"), ("eH", "도")):
            with self.subTest(keys=keys):
                self.assertTrue(lex.is_context_word(keys, "en"))
                self.assertEqual(en_to_ko(keys), hangul)

    def test_roundtrip_and_old_models(self):
        lex = Lexicon.build(ENGLISH, KOREAN)
        self.assertEqual(Lexicon.from_dict(lex.to_dict()).context_words, lex.context_words)
        old = lex.to_dict()
        del old["context_words"]  # 낱말 목록이 없는 예전 모델 파일
        self.assertEqual(Lexicon.from_dict(old).context_words, frozenset())


class ShortEnglishTest(unittest.TestCase):
    def setUp(self):
        # 영어 자막 횟수: ci, the는 흔하고, ab는 모자람, do(=애)는 한국어 목록에 있음
        en_counts = {"ci": 1094, "the": 5_000_000, "ab": 10, "do": 900_000, "work": 300_000, "a": 9_000_000}
        self.lex = Lexicon.build(ENGLISH, ["애", "안녕", "ㅋㅋ"], en_counts=en_counts)

    def test_english_word_that_reads_as_a_rare_syllable_is_restored_in_ko_mode(self):
        for keys in ("ci", "the", "CI", "Ci"):  # 챠, 솓
            with self.subTest(keys=keys):
                self.assertTrue(self.lex.short_english(keys, "ko"))

    def test_english_mode_is_already_english(self):
        self.assertFalse(self.lex.short_english("ci", "en"))

    def test_korean_words_and_rare_english_are_left_alone(self):
        self.assertFalse(self.lex.short_english("do", "ko"))  # 애: 한국어 목록에 있음
        self.assertFalse(self.lex.short_english("ab", "ko"))  # 영어 횟수 모자람
        self.assertFalse(self.lex.short_english("work", "ko"))  # 키 4개는 트리가 판정
        self.assertFalse(self.lex.short_english("a", "ko"))  # 키 1개

    def test_shift_changes_the_reading_so_it_is_not_the_listed_one(self):
        # 첫 글자만 대문자인 The는 문장 첫머리의 대문자일 수 있어서 읽기가 달라지면(쏟 != 솓) 제외함
        self.assertFalse(self.lex.short_english("The", "ko"))
        self.assertTrue(self.lex.short_english("tHe", "ko"))  # H는 읽기가 같아서 목록의 the와 같음

    def test_all_caps_token_is_english_even_when_shift_changes_the_reading(self):
        # THE=쏘ㄸ: 한국어를 모든 글자에 Shift를 눌러 칠 일이 없어서 영어로 봄
        self.assertTrue(self.lex.short_english("THE", "ko"))
        self.assertFalse(self.lex.short_english("THE", "en"))
        self.assertFalse(self.lex.short_english("DO", "ko"))  # 목록에 없음 (do=애는 한국어 목록에 있음)
        self.assertFalse(self.lex.short_english("T", "ko"))  # 한 글자
        self.assertFalse(self.lex.short_english("T2", "ko"))  # 숫자가 섞임

    def test_roundtrip_and_old_models(self):
        self.assertEqual(Lexicon.from_dict(self.lex.to_dict()).short_en, self.lex.short_en)
        old = self.lex.to_dict()
        del old["short_en"]  # 짧은 영어 목록이 없는 예전 모델 파일
        self.assertEqual(Lexicon.from_dict(old).short_en, frozenset())

    def test_no_counts_means_no_rule(self):
        self.assertEqual(Lexicon.build(ENGLISH, KOREAN).short_en, frozenset())


class FixedTree:
    """트리 대신 쓰는 고정 판정: 모든 입력의 P(KO)를 p_ko로 돌려줌."""

    def __init__(self, p_ko: float):
        self.p_ko = p_ko

    def predict(self, keys, mode):
        return type("P", (), {"p_ko": self.p_ko})()


class EnglishShapeTest(unittest.TestCase):
    def setUp(self):
        self.lex = Lexicon.build(ENGLISH, KOREAN + ["ㅡㅡㅋ"])
        self.unsure = FixedTree(0.5)  # 영어 확률 0.5: 트리 혼자서는 안 바꿈 (0.8 미만)

    def test_unknown_dev_terms_with_odd_vowels_switch(self):
        # libobjc=ㅣㅑㅠㅐㅠㅓㅊ, pjoin=ㅔㅓㅐㅑㅜ, atopgpud=ㅁ새ㅔ헤ㅕㅇ
        for keys in ("libobjc", "pjoin", "atopgpud"):
            self.assertTrue(self.lex.english_shape(keys, "ko", self.unsure), keys)

    def test_chat_jamo_shapes_are_kept(self):
        # ㅠㅡㅠ(ㅠㅜㅡ만), ㅂㅅ(낱자음만), ㅜㅜㅜ(반복), ㅗㅗㅗ(반복), ㅡㅡㅋ(채팅 목록)
        for keys in ("bmb", "qt", "nnn", "hhh", "mmz"):
            self.assertFalse(self.lex.english_shape(keys, "ko", self.unsure), keys)

    def test_needs_tree_to_lean_english(self):
        self.assertFalse(self.lex.english_shape("libobjc", "ko", FixedTree(0.6)))  # 영어 확률 0.4
        self.assertTrue(self.lex.english_shape("libobjc", "ko", FixedTree(0.54)))

    def test_mostly_syllables_and_other_cases_are_left_alone(self):
        self.assertFalse(self.lex.english_shape("gksrmfdl", "ko", self.unsure))  # 한글이 (음절)
        self.assertFalse(self.lex.english_shape("libobjc", "en", self.unsure))  # 영문 모드
        self.assertFalse(self.lex.english_shape("pj", "ko", self.unsure))  # 두 글자
        self.assertFalse(self.lex.english_shape("lib2c", "ko", self.unsure))  # 숫자는 english_alnum이 맡음

    def test_old_models_without_the_constant_skip_the_rule(self):
        d = self.lex.to_dict()
        self.assertTrue(Lexicon.from_dict(d).english_shape("libobjc", "ko", self.unsure))
        del d["shape_p_en_min"]
        self.assertFalse(Lexicon.from_dict(d).english_shape("libobjc", "ko", self.unsure))


class EnglishAcronymTest(unittest.TestCase):
    def setUp(self):
        self.lex = Lexicon.build(ENGLISH, KOREAN)

    def test_uppercase_letters_that_shift_cannot_make_are_an_acronym(self):
        # TC=ㅆㅊ, QA=ㅃㅁ, SDK=ㄴ아, DB=유(온전한 음절이어도 D, B는 Shift가 의미 없음), DNS=운
        for keys in ("TC", "QA", "SDK", "DB", "DNS", "SLA", "AWS", "UI", "TCP", "PDF", "OS", "WIP"):
            self.assertTrue(self.lex.english_acronym(keys, "ko"), keys)

    def test_only_in_korean_mode(self):
        self.assertFalse(self.lex.english_acronym("TC", "en"))

    def test_shift_held_korean_is_not_an_acronym(self):
        # RJ=꺼는 soRJ의 꼬리, TL=씨, RKRH=까꼬, TKF=쌀, TLS=씬: QWERTOP로 시작하고 Shift를 떼고 읽으면 온전한 한국어
        for keys in ("RJ", "TL", "QK", "RK", "RKRH", "TKF", "TLS", "RHQRH"):
            self.assertFalse(self.lex.english_acronym(keys, "ko"), keys)

    def test_letters_that_only_shift_can_change_are_left_alone(self):
        # ERP, PO, PR, TT: 모두 QWERTOP라서 Shift를 눌러 친 한국어(ㅖㅒ, ㅆㅆ)일 수 있음
        for keys in ("ERP", "PO", "PR", "TT", "QT"):
            self.assertFalse(self.lex.english_acronym(keys, "ko"), keys)

    def test_repeats_chat_jamo_lowercase_and_length(self):
        for keys in ("ZZ", "DDD", "tc", "Tc", "TCp1", "T", "ABCDEFG", ""):
            self.assertFalse(self.lex.english_acronym(keys, "ko"), keys)
        self.assertTrue(self.lex.english_acronym("ABCDEF", "ko"))
        lex = Lexicon.build(ENGLISH, KOREAN + ["ㅁㅁㅇ"])  # 채팅 목록에 있는 모양(AAD=ㅁㅁㅇ)
        self.assertFalse(lex.english_acronym("AAD", "ko"))

    def test_acronym_with_particle_is_split(self):
        for mode in ("ko", "en"):
            self.assertEqual(self.lex.split("TCfmf", mode), Split("TC", "fmf"))
            self.assertEqual(self.lex.split("SDKdms", mode), Split("SDK", "dms"))
            self.assertEqual(self.lex.split("TCgoTdj", mode).text(), "TC했어")
        self.assertIsNone(self.lex.split("TCxx", "ko"))  # 꼬리가 아님
        self.assertIsNone(self.lex.split("RJrk", "ko"))  # 두 글자 Shift 한국어는 앞부분이 아님

    def test_typing_switch_waits_for_an_acronym_with_a_partial_particle(self):
        # TCf는 TC + 를(fmf)의 앞부분. 두 글자 영어 단어(in + ...)까지는 넓히지 않음
        for keys in ("TCf", "TCfm", "SDKd"):
            self.assertTrue(self.lex.stem_with_partial_tail(keys), keys)
        self.assertFalse(self.lex.stem_with_partial_tail("inf"))

    def test_old_models_without_the_constant_skip_the_rule(self):
        d = self.lex.to_dict()
        self.assertTrue(Lexicon.from_dict(d).english_acronym("TC", "ko"))
        del d["acronym_max_keys"]
        old = Lexicon.from_dict(d)
        self.assertFalse(old.english_acronym("TC", "ko"))
        self.assertIsNone(old.split("TCfmf", "ko"))


class TypingPrefixTest(unittest.TestCase):
    def setUp(self):
        self.lex = Lexicon.build(ENGLISH, KOREAN)

    def test_english_prefix(self):
        for keys in ("rea", "REA", "react", "pus", "lo"):
            self.assertTrue(self.lex.english_prefix(keys), keys)
        for keys in ("reax", "dks", "zzq"):
            self.assertFalse(self.lex.english_prefix(keys), keys)

    def test_stem_with_partial_tail(self):
        # push + 까지(Rkwl)의 앞부분, git + 했어(goTdj)의 앞부분
        for keys in ("pushR", "pushRkw", "gitgoT"):
            self.assertTrue(self.lex.stem_with_partial_tail(keys), keys)
        # 앞부분만 있거나(push), 두 글자 앞부분(pi + ...)이거나, 꼬리가 아닌 것
        for keys in ("push", "pirk", "pushxx", "dkssud"):
            self.assertFalse(self.lex.stem_with_partial_tail(keys), keys)


class DevAbbrTest(unittest.TestCase):
    """개발 약어 (css=ㅊㄴㄴ, sql=ㄴ비, dns=운, SQL=ㄴ삐)"""

    def setUp(self):
        # 운(dns)은 180번, 신(tls)은 296번, 눈(sns)은 918번 나옴: 모두 DEV_ABBR_KO_MAX(100) 이상이라 소문자로는 한국어 단어로 봄
        counts = {"운": 180, "눈": 918, "신": 296, "해": 13611, "안녕": 1000}
        self.lex = Lexicon.build(ENGLISH, ["운", "눈", "ㅋㅋ", "안녕"], ko_counts=counts)

    def test_abbreviations_are_in_the_english_dictionary_by_definition(self):
        for k in ("css", "sql", "aws", "xml", "dns", "ssh", "tsx"):
            self.assertIn(k, self.lex.english)
        self.assertEqual(self.lex.dev_abbr, frozenset(DEV_ABBR))

    def test_tool_names_read_as_a_whole_syllable_absent_from_korean(self):
        # zod=캥, zig=컇: 온전한 음절이지만 한국어 말뭉치에 없음. 한글 모드에서만 영어로 되돌림
        for k in ("zod", "zig"):
            self.assertTrue(self.lex.short_english(k, "ko"), k)
            self.assertFalse(self.lex.short_english(k, "en"), k)

    def test_three_key_reading_with_only_consonants_is_restored(self):
        # css=ㅊㄴㄴ, aws=ㅁㅈㄴ: 채팅 약어(2키 ㅅㄱ)와 달리 3키부터 영어 단어로 봄
        self.assertEqual(CONSONANT_ONLY_MIN_LEN, 3)
        for keys in ("css", "aws", "tsx"):
            with self.subTest(keys=keys):
                self.assertTrue(self.lex.english_only(keys, "ko"))
        self.assertFalse(self.lex.english_only("cd", "ko"))  # 2키 ㅊㅇ은 채팅 모양이라 계속 막음
        # 채팅 자모와 같은 자모 반복은 3키여도 막음
        lex = Lexicon.build(["ddd", "ewq"], ["ㅇㅇㅇ", "ㅊㅇㄷ", "ㅋㅋ"])
        self.assertFalse(lex.english_only("ddd", "ko"))  # ㅇㅇㅇ: 반복
        lex2 = Lexicon.build(["ewq"], ["ㄷㅈㅂ"])
        self.assertFalse(lex2.english_only("ewq", "ko"))  # ㄷㅈㅂ: 채팅 목록에 있음

    def test_stray_consonant_plus_syllable_reading_is_restored(self):
        for keys in ("sql", "gcp", "tcp", "sdk", "ssl", "cdk"):
            with self.subTest(keys=keys):
                self.assertTrue(self.lex.english_only(keys, "ko"))

    def test_lowercase_whole_syllable_abbreviation_is_restored_unless_it_is_a_common_korean_word(self):
        for keys in ("xml", "rpc", "vpc"):  # 틔 겣 펯: 한국어 단어가 아님
            with self.subTest(keys=keys):
                self.assertTrue(self.lex.short_english(keys, "ko"), keys)
        for keys in ("dns", "tls", "sns", "go"):  # 운(180), 신(296), 눈(918), 해(13,611): 실제 한국어 단어이면 한국어를 우선함
            with self.subTest(keys=keys):
                self.assertFalse(self.lex.short_english(keys, "ko"), keys)

    def test_all_caps_abbreviation_is_restored_even_when_the_reading_collides(self):
        for keys in ("SQL", "AWS", "DNS", "SNS", "TLS", "RPC", "EKS", "CSS"):
            with self.subTest(keys=keys):
                self.assertTrue(self.lex.short_english(keys, "ko"), keys)
                self.assertFalse(self.lex.short_english(keys, "en"), keys)

    def test_not_an_abbreviation_is_left_alone(self):
        for keys in ("DH", "AB", "Xyz", "SQLX", "sq1", "S"):
            with self.subTest(keys=keys):
                self.assertFalse(self.lex.short_english(keys, "ko"), keys)

    def test_old_models_without_dev_abbr(self):
        old = self.lex.to_dict()
        del old["dev_abbr"]
        self.assertFalse(Lexicon.from_dict(old).short_english("SNS", "ko"))
        self.assertEqual(Lexicon.from_dict(self.lex.to_dict()).dev_abbr, self.lex.dev_abbr)

    def test_no_counts_means_only_the_all_caps_rule(self):
        lex = Lexicon.build(ENGLISH, KOREAN)
        self.assertFalse(lex.short_english("xml", "ko"))
        self.assertTrue(lex.short_english("XML", "ko"))


if __name__ == "__main__":
    unittest.main()
