import XCTest
@testable import AutolangCore

final class LexiconTests: XCTestCase {
    /// 작은 사전: 영어 단어 몇 개, 채팅 자모, 조사/어미 키 (rk=가, fh=로, fmf=를, dmfh=으로, goTdj=했어, Rkwl=까지, gownj=해줘)
    static let lexicon = Lexicon(
        english: ["low", "api", "pi", "work", "react", "git", "go", "bb", "tr", "tlv", "ui", "push"],
        chat: ["ㅋㅋ", "ㅠㅠ", "ㄱㅅ"],
        tailKeys: ["rk", "fh", "fmf", "dmfh", "goTdj", "dms", "Rkwl", "gownj"],
        shortKo: ["dh", "dl", "soRj", "sork", "zz"],
        shortEn: ["ci", "the", "and"],
        contextWords: ["도", "로", "또"]
    )

    /// 트리 대신 쓰는 고정 판정: tlv는 한국어 키처럼 보임 (P(KO) 0.97), 나머지 영어 앞부분은 영어 (0)
    static func predict(_ keys: String, _ mode: InputMode) -> Prediction {
        let pKo = keys == "tlv" ? 0.97 : (mode == .ko ? 0.9 : 0.0)
        return Prediction(keys: keys, mode: mode, hangul: Dubeolsik.toHangul(keys), pKo: pKo,
                          intended: pKo >= 0.8 ? .ko : mode == .ko ? .ko : .en)
    }

    func split(_ keys: String, _ mode: InputMode) -> Lexicon.Split? {
        Self.lexicon.split(keys, mode: mode, predict: Self.predict)
    }

    func testSplitInEnglishMode() {
        XCTAssertEqual(split("lowrk", .en), Lexicon.Split(stem: "low", tail: "rk"))
        XCTAssertEqual(split("lowrk", .en)?.text, "low가")
    }

    func testSplitInKoreanMode() {
        // 한글 모드로 친 low로는 화면에 ㅣㅐㅈ로. 앞부분은 한글로 읽으면 낱모음이 남아서 영어로 봄
        XCTAssertEqual(split("lowfh", .ko)?.text, "low로")
    }

    func testParticlesAndEndings() {
        XCTAssertEqual(split("apifmf", .en)?.text, "api를")
        XCTAssertEqual(split("reactdmfh", .en)?.text, "react으로")
        XCTAssertEqual(split("gitgoTdj", .en)?.text, "git했어")
    }

    func testTwoTailsChained() {
        // push까지해줘를 한글 모드로 치면 ㅔㅕ노까지해줘: 까지 + 해줘를 이어 붙인 꼬리도 하나로 봄
        for mode in [InputMode.en, .ko] {
            XCTAssertEqual(split("pushRkwlgownj", mode), Lexicon.Split(stem: "push", tail: "Rkwlgownj"))
            XCTAssertEqual(split("pushRkwlgownj", mode)?.text, "push까지해줘")
        }
        // 한쪽이 꼬리가 아니면 나누지 않음
        XCTAssertNil(split("pushRkwlxx", .en))
        XCTAssertNil(split("pushxxgownj", .ko))
        XCTAssertEqual(split("pushgownj", .ko)?.text, "push해줘")
    }

    func testUppercaseStemKeepsCase() {
        XCTAssertEqual(split("Reactrk", .en)?.text, "React가")
        XCTAssertEqual(split("APIfmf", .ko)?.text, "API를")
    }

    func testShortStemNeedsWhitelist() {
        XCTAssertEqual(split("uifmf", .en)?.text, "ui를")
        XCTAssertNil(split("gorkrk", .en))  // go는 두 글자 앞부분으로 쓰지 않음
    }

    func testWholeEnglishWordIsNotSplit() {
        XCTAssertNil(split("work", .en))
        XCTAssertNil(split("work", .ko))
    }

    func testStemMustLookEnglish() {
        // 영문 모드로 친 한국어(싶은=tlvdms)가 사전의 잡음 단어 tlv로 갈라지지 않음
        XCTAssertNil(split("tlvdms", .en))
    }

    func testEnglishOnlyInKoreanMode() {
        for word in ["pi", "low", "api", "ui", "react"] {
            XCTAssertTrue(Self.lexicon.englishOnly(word, mode: .ko), word)
        }
        XCTAssertFalse(Self.lexicon.englishOnly("low", mode: .en))
    }

    func testChatJamoAndRepeatsStayKorean() {
        XCTAssertFalse(Self.lexicon.englishOnly("bb", mode: .ko))  // ㅠㅠ
        XCTAssertFalse(Self.lexicon.englishOnly("tr", mode: .ko))  // ㅅㄱ: 낱자음만 두 글자
        XCTAssertFalse(Self.lexicon.englishOnly("go", mode: .ko))  // 해: 온전한 한글은 트리에 맡김
    }
}

/// 개발 약어 (css=ㅊㄴㄴ, sql=ㄴ비, dns=운, SQL=ㄴ삐). autolang/lexicon.py의 DEV_ABBR 규칙과 같은 계산
final class DevAbbrTests: XCTestCase {
    // 모델 파일이 정하는 값 그대로 둔 작은 사전: 낱자음 읽기 3키부터 풂(consonantOnlyMinLen 3), xml은 short_en에 있고 dns(운)와 sns(눈)는 한국어 단어와 겹쳐서 없음
    static let lexicon = Lexicon(
        english: ["css", "sql", "dns", "sns", "cd", "tr", "xml"],
        chat: ["ㅋㅋ", "ㅅㄱ", "ㅇㅇㅇ"],
        tailKeys: ["rk"],
        shortEn: ["xml"],
        consonantOnlyMinLen: 3,
        devAbbr: ["dns", "sns", "sql", "css", "xml"]
    )

    func testThreeKeyReadingsWithStrayConsonantsAreRestored() {
        for keys in ["css", "sql", "CSS", "SQL"] {  // ㅊㄴㄴ, ㄴ비, ㅊㄴㄴ, ㄴ삐
            XCTAssertTrue(Self.lexicon.englishOnly(keys, mode: .ko), keys)
            XCTAssertFalse(Self.lexicon.englishOnly(keys, mode: .en), keys)
        }
    }

    func testTwoKeyConsonantReadingsStayKorean() {
        XCTAssertFalse(Self.lexicon.englishOnly("cd", mode: .ko))  // ㅊㅇ
        XCTAssertFalse(Self.lexicon.englishOnly("tr", mode: .ko))  // ㅅㄱ
    }

    func testLowercaseWholeSyllableAbbreviationNeedsToBeListed() {
        XCTAssertTrue(Self.lexicon.shortEnglish("xml", mode: .ko))  // 틔
        XCTAssertFalse(Self.lexicon.shortEnglish("dns", mode: .ko))  // 운: 한국어 단어이면 한국어를 우선함
        XCTAssertFalse(Self.lexicon.shortEnglish("sns", mode: .ko))  // 눈
    }

    func testAllCapsAbbreviationIsRestoredEvenWhenTheReadingCollides() {
        for keys in ["SNS", "DNS", "XML", "SQL", "CSS"] {
            XCTAssertTrue(Self.lexicon.shortEnglish(keys, mode: .ko), keys)
            XCTAssertFalse(Self.lexicon.shortEnglish(keys, mode: .en), keys)
        }
        for keys in ["Sns", "sNS", "SNSX", "SN2", "S", "TR"] {  // 일부만 대문자 / 목록에 없음 / 숫자 / 한 글자
            XCTAssertFalse(Self.lexicon.shortEnglish(keys, mode: .ko), keys)
        }
    }

    func testOldModelWithoutDevAbbrOrAllCapsList() {
        let old = Lexicon(english: ["sns"], chat: [], tailKeys: [])
        XCTAssertFalse(old.shortEnglish("SNS", mode: .ko))
    }

    func testSessionRestoresAllCapsAbbreviationAndFollowsIntoEnglishMode() {
        let s = Session(mode: .ko, lexicon: Self.lexicon, decide: LexiconTests.predict)
        var f = FakeField()
        f.type(s, "SNS ")
        XCTAssertEqual(f.text, "SNS ")
        XCTAssertEqual(s.mode, .en)
        XCTAssertEqual(s.lastLexicon?.stem, 3)
    }
}

/// 영어 단어 + 띄어쓰기 없이 붙은 한국어 (ci다돌면): 조사 목록에 없는 꼬리. autolang/lexicon.py의 free_split과 같은 계산
final class FreeTailTests: XCTestCase {
    // 키: 다돌면=ekehfaus, 올리고=dhfflrh, 믿습니다=ale+tmqslek, 책임을=cor+dladmf, 재밌어요=woalTdjdy, 다돌=ekehf
    static let lexicon = Lexicon(
        english: ["ci", "pr", "api", "ale", "cor", "zzz", "work"],
        chat: ["ㅋㅋ", "ㅋㅋㅋ"],
        tailKeys: ["rk", "dmf", "fmf"],  // 가, 을, 를
        shortStems: ["ci", "pr"],
        acronymMaxKeys: 6,
        freeStems: ["ci"]  // ale=믿, cor=책은 한국어 어절의 시작으로 흔해서 없음
    )
    static let koreanKeys: Set<String> = ["ekehfaus", "dhfflrh", "tmqslek", "dladmf", "woalTdjdy", "ekehf"]

    /// 트리 대신 쓰는 고정 판정: 한국어로 정한 꼬리는 P(KO) 0.99, 나머지는 영어 앞부분처럼 낮음
    static func predict(_ keys: String, _ mode: InputMode) -> Prediction {
        let pKo = koreanKeys.contains(keys) ? 0.99 : (mode == .ko ? 0.2 : 0.0)
        return Prediction(keys: keys, mode: mode, hangul: Dubeolsik.toHangul(keys), pKo: pKo, intended: pKo >= 0.8 ? .ko : mode)
    }

    func split(_ keys: String, _ mode: InputMode) -> Lexicon.Split? {
        Self.lexicon.split(keys, mode: mode, predict: Self.predict)
    }

    func testSyllableStemThatRarelyStartsKoreanWords() {
        for mode in [InputMode.en, .ko] {
            XCTAssertEqual(split("ciekehfaus", mode), Lexicon.Split(stem: "ci", tail: "ekehfaus"))
            XCTAssertEqual(split("ciekehfaus", mode)?.text, "ci다돌면")
        }
        XCTAssertEqual(split("CIekehfaus", .ko)?.text, "CI다돌면")
    }

    func testStemWithStrayJamo() {
        for mode in [InputMode.en, .ko] {
            XCTAssertEqual(split("prdhfflrh", mode)?.text, "pr올리고")
        }
        XCTAssertEqual(split("PRdhfflrh", .ko)?.text, "PR올리고")
        XCTAssertEqual(split("apidhfflrh", .en)?.text, "api올리고")
    }

    func testStemThatCommonlyStartsKoreanWordsIsNotSplit() {
        for keys in ["aletmqslek", "cordladmf"] {  // 믿습니다, 책임을
            XCTAssertNil(split(keys, .en), keys)
            XCTAssertNil(split(keys, .ko), keys)
        }
    }

    /// 한글 모드로 친 믿을=ale+을, 책을=cor+을은 안 나눔. autolang/lexicon.py의 korean_start와 같은 계산
    func testJosaSplitSkipsCommonKoreanStartInKoreanMode() {
        XCTAssertNil(split("aledmf", .ko))
        XCTAssertNil(split("cordmf", .ko))
        XCTAssertEqual(split("aledmf", .en), Lexicon.Split(stem: "ale", tail: "dmf"))  // 영문 모드는 그대로
        XCTAssertEqual(split("cifmf", .ko)?.text, "ci를")
        XCTAssertEqual(split("TCfmf", .ko)?.text, "TC를")
        XCTAssertEqual(split("apifmf", .ko)?.text, "api를")
        let old = Lexicon(english: ["ale"], chat: [], tailKeys: ["dmf"])
        XCTAssertEqual(old.split("aledmf", mode: .ko, predict: Self.predict), Lexicon.Split(stem: "ale", tail: "dmf"))
    }

    func testChatJamoStemShortTailAndWholeEnglishWordAreNotSplit() {
        XCTAssertNil(split("zzzwoalTdjdy", .ko))  // ㅋㅋㅋ + 재밌어요
        XCTAssertNil(split("ciekehf", .ko))  // 꼬리 5키는 짧음
        XCTAssertNil(split("work", .ko))
    }

    func testTailThatTheTreeDoesNotTrustIsNotSplit() {
        XCTAssertNil(split("ciabcdefg", .ko))
    }

    func testOldModelWithoutFreeStemsDoesNothing() {
        let old = Lexicon(english: ["ci", "pr"], chat: [], tailKeys: ["rk"], shortStems: ["ci", "pr"])
        XCTAssertNil(old.split("ciekehfaus", mode: .en, predict: Self.predict))
        XCTAssertNil(old.split("prdhfflrh", mode: .ko, predict: Self.predict))
    }

    func testSessionFixesGluedKoreanAndFollowsIntoKoreanMode() {
        for start in [InputMode.ko, .en] {
            let s = Session(mode: start, lexicon: Self.lexicon, decide: Self.predict)
            var f = FakeField()
            f.type(s, "ciekehfaus ")
            XCTAssertEqual(f.text, "ci다돌면 ", "\(start)")
            XCTAssertEqual(s.mode, .ko)
            // 진단 기록용으로 키 개수만 남김 (ci = 2키, 다돌면 = 8키)
            XCTAssertEqual(s.lastLexicon?.stem, 2)
            XCTAssertEqual(s.lastLexicon?.tail, 8)
        }
    }
}

final class LexiconSessionTests: XCTestCase {
    func session(_ mode: InputMode) -> Session {
        Session(mode: mode, lexicon: LexiconTests.lexicon, decide: LexiconTests.predict)
    }

    func testEnglishModeSplitsAtBoundary() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "lowrk ")
        XCTAssertEqual(f.text, "low가 ")
        XCTAssertEqual(s.mode, .ko)  // 한국어 꼬리로 끝났으니 이어서 한글로 침
        // 진단 기록용으로 키 개수만 남김 (low = 3키, rk = 2키). 입력한 글자는 담지 않음
        XCTAssertEqual(s.lastLexicon?.stem, 3)
        XCTAssertEqual(s.lastLexicon?.tail, 2)
    }

    func testChainedTailsInKoreanModeAtSentenceEnd() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "pushRkwlgownj.")
        XCTAssertEqual(f.text, "push까지해줘.")
        XCTAssertEqual(s.mode, .ko)
    }

    func testKoreanModeShowsGarbageUntilBoundaryThenFixes() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "lowfh")
        XCTAssertEqual(f.text, "ㅣㅐㅈ로")
        f.type(s, " ")
        XCTAssertEqual(f.text, "low로 ")
        XCTAssertEqual(s.mode, .ko)
    }

    func testKoreanModeEnglishWordBecomesEnglishAndModeFollows() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "pi ")
        XCTAssertEqual(f.text, "pi ")
        XCTAssertEqual(s.mode, .en)
    }

    func testAcronymInKoreanSentenceBecomesEnglishAndKoreanModeStays() {
        let s = Session(mode: .ko, lexicon: Self.acronymLexicon, decide: LexiconTests.predict)
        var f = FakeField()
        f.type(s, "TC ")
        XCTAssertEqual(f.text, "TC ")
        XCTAssertEqual(s.mode, .ko)  // 한국어 문장 안의 약어라서 이어서 한글로 침
        f.type(s, "TCfmf ")
        XCTAssertEqual(f.text, "TC TC를 ")
        XCTAssertEqual(s.mode, .ko)
        f.type(s, "DB.")
        XCTAssertEqual(f.text, "TC TC를 DB.")
        XCTAssertEqual(s.lastLexicon?.stem, 2)
        // 한/영 키로 되돌리면 그 단어는 친 그대로 두고 기억함
        let edit = s.fixLast()
        XCTAssertNotNil(edit)
    }

    func testPureEnglishWordIsLeftAlone() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "work ")
        XCTAssertEqual(f.text, "work ")
        XCTAssertEqual(s.mode, .en)
        XCTAssertNil(s.lastLexicon)
    }

    func testSplitWithPunctuationAsBoundary() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "lowrk,")
        XCTAssertEqual(f.text, "low가,")
    }

    func testFixLastRightAfterSplitUndoesAndRemembers() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "lowrk ")
        XCTAssertEqual(f.text, "low가 ")
        // 마지막 단어 고치기: 방금 바꾼 단어를 되돌리고 그 단어는 다음부터 나누지 않음
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "lowrk ")
        XCTAssertEqual(s.mode, .en)
        f.type(s, "lowrk ")
        XCTAssertEqual(f.text, "lowrk lowrk ")
    }

    func testLearnedWordsSkipTheLexicon() {
        let s = session(.en)
        s.convertWords[Session.keepKey("lowrk", .en)] = .en  // 사용자가 영어로 두라고 고친 단어
        var f = FakeField()
        f.type(s, "lowrk ")
        XCTAssertEqual(f.text, "lowrk ")
    }

    func testShortKoreanWordInEnglishModeBecomesKorean() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dh ")
        XCTAssertEqual(f.text, "오 ")
        XCTAssertEqual(s.mode, .ko)
        XCTAssertEqual(s.lastLexicon?.stem, 0)
        XCTAssertEqual(s.lastLexicon?.tail, 2)
    }

    func testChatJamoInEnglishModeBecomesKorean() {
        // zz=ㅋㅋ는 구어체 한국어에서 흔하고 영어에서 드물어서 짧은 한국어 목록에 들어감 (autolang/lexicon.py의 chat_korean_keys). dd=ㅇㅇ는 영어로도 써서 목록에 없음
        let s = session(.en)
        var f = FakeField()
        f.type(s, "low zz ")
        XCTAssertEqual(f.text, "low ㅋㅋ ")
        XCTAssertEqual(s.mode, .ko)
        f.type(s, "dh ")
        XCTAssertEqual(f.text, "low ㅋㅋ 오 ")
        let t = session(.en)
        var g = FakeField()
        g.type(t, "dd ZZ ")
        XCTAssertEqual(g.text, "dd ZZ ")
        XCTAssertEqual(t.mode, .en)
    }

    func testShortKoreanWordAtEndOfClause() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dh,")
        XCTAssertEqual(f.text, "오,")
    }

    func testFourKeyKoreanWordBecomesKoreanEvenWithShiftHeld() {
        // 내꺼=soRj. 쌍자음 R 뒤에 Shift가 눌린 채 치면 soRJ가 됨
        for keys in ["soRj ", "soRJ "] {
            let s = session(.en)
            var f = FakeField()
            f.type(s, keys)
            XCTAssertEqual(f.text, "내꺼 ", keys)
            XCTAssertEqual(s.mode, .ko, keys)
            XCTAssertEqual(s.lastLexicon?.tail, 4, keys)
        }
        XCTAssertTrue(LexiconTests.lexicon.shortKorean("soRJ", mode: .en))
        XCTAssertFalse(LexiconTests.lexicon.shortKorean("soRJ", mode: .ko))
        XCTAssertFalse(LexiconTests.lexicon.shortKorean("SORJ", mode: .en))  // 전부 대문자는 약어나 CapsLock
    }

    func testShortEnglishWordInKoreanModeIsRestoredAndModeFollows() {
        // ci=챠, the=솓은 온전한 한글이라 트리가 못 바꿈. 영어 문장이면 다음 단어부터 영어로 쳐져야 함
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "ci ")
        XCTAssertEqual(f.text, "ci ")
        XCTAssertEqual(s.mode, .en)
        XCTAssertEqual(s.lastLexicon?.stem, 2)
        XCTAssertEqual(s.lastLexicon?.tail, 0)
        let s2 = session(.ko)
        var f2 = FakeField()
        f2.type(s2, "the and ")
        XCTAssertEqual(f2.text, "the and ")
        XCTAssertEqual(s2.mode, .en)
    }

    func testShortEnglishNeedsTheListedReadingAndKoreanMode() {
        let lex = LexiconTests.lexicon
        XCTAssertTrue(lex.shortEnglish("CI", mode: .ko))
        XCTAssertFalse(lex.shortEnglish("The", mode: .ko))  // 쏟: 첫 글자만 대문자이고 읽기가 소문자(솓)와 다름
        XCTAssertTrue(lex.shortEnglish("tHe", mode: .ko))  // H는 읽기가 같음
        XCTAssertTrue(lex.shortEnglish("THE", mode: .ko))  // 모든 글자가 대문자이면 읽기가 달라도 영어로 봄
        XCTAssertFalse(lex.shortEnglish("THE", mode: .en))
        XCTAssertFalse(lex.shortEnglish("T", mode: .ko))  // 한 글자
        XCTAssertFalse(lex.shortEnglish("T2", mode: .ko))  // 숫자가 섞임
        XCTAssertFalse(lex.shortEnglish("ci", mode: .en))
        XCTAssertFalse(lex.shortEnglish("go", mode: .ko))  // 해
    }

    func testShortEnglishFixLastUndoesAndRemembers() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "ci ")
        XCTAssertEqual(f.text, "ci ")
        if let e = s.fixLast() { f.apply(e) }  // 마지막 단어 고치기: 방금 바꾼 단어를 되돌리고 그 단어는 다시 안 바꿈
        XCTAssertEqual(f.text, "챠 ")
        XCTAssertEqual(s.mode, .ko)
        f.type(s, "ci ")
        XCTAssertEqual(f.text, "챠 챠 ")
    }

    func testDetachedParticleAfterEnglishWordBecomesKorean() {
        // 영문 모드의 eh는 영어로 둠(단독 빈도는 영어가 압도적). 그러나 영어 단어 바로 뒤라면 조사 도로 봄
        let s = session(.en)
        var f = FakeField()
        f.type(s, "ci eh ")
        XCTAssertEqual(f.text, "ci 도 ")
        XCTAssertEqual(s.mode, .ko)
        XCTAssertEqual(s.lastLexicon?.stem, 0)
        XCTAssertEqual(s.lastLexicon?.tail, 2)
        let s2 = session(.en)
        var f2 = FakeField()
        f2.type(s2, "api fh ")
        XCTAssertEqual(f2.text, "api 로 ")
    }

    func testShiftVariantsAreMatchedByTheirHangulReading() {
        // Shift+E는 ㄸ이라 Eh=또(쌍자음 키는 읽기가 달라짐). 쌍자음이 아닌 키의 대문자(Fh)는 소문자와 같은 읽기=로
        for (typed, expected) in [("ci Eh ", "ci 또 "), ("ci EH ", "ci 또 "), ("ci Fh ", "ci 로 "), ("ci eH ", "ci 도 ")] {
            let s = session(.en)
            var f = FakeField()
            f.type(s, typed)
            XCTAssertEqual(f.text, expected, typed)
            XCTAssertEqual(s.mode, .ko, typed)
        }
        XCTAssertTrue(LexiconTests.lexicon.isContextWord("Eh", mode: .en))
        XCTAssertFalse(LexiconTests.lexicon.isContextWord("Eh", mode: .ko))
    }

    func testDetachedParticleAfterAnEnglishWordTypedInKoreanMode() {
        // 한글 모드로 ci를 쳐서 영어로 되돌아온 뒤(모드는 영문)에도 이어지는 eh를 조사로 봄. 보고된 실제 흐름
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "ci eh ")
        XCTAssertEqual(f.text, "ci 도 ")
        XCTAssertEqual(s.mode, .ko)
    }

    func testParticleKeyAloneOrWithoutEnglishBeforeItStaysEnglish() {
        for typed in ["eh ", "ci, eh ", "ci\neh "] {
            let s = session(.en)
            var f = FakeField()
            f.type(s, typed)
            XCTAssertTrue(f.text.hasSuffix("eh "), "\(typed.debugDescription) -> \(f.text)")
        }
        // 스페이스가 두 번이어도 바로 앞 단어는 여전히 영어라서 문맥이 같음
        let s0 = session(.en)
        var f0 = FakeField()
        f0.type(s0, "ci  eh ")
        XCTAssertEqual(f0.text, "ci  도 ")
        // 기호나 숫자 뒤(.other)에서는 앞 단어를 영어로 보지 않음
        let s = session(.en)
        var f = FakeField()
        f.type(s, "ci ")
        f.feed(s, .other)
        f.type(s, "eh ")
        XCTAssertEqual(f.text, "ci eh ")
    }

    func testOnlyListedParticlesAndNotBeforeNameJoiners() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "ci dp ")  // 에=dp는 DP와 겹쳐서 목록에 없음
        XCTAssertEqual(f.text, "ci dp ")
        let s2 = session(.en)
        var f2 = FakeField()
        f2.type(s2, "ci eh-fh ")  // 이름의 조각일 수 있음
        XCTAssertEqual(f2.text, "ci eh-fh ")
        let s3 = session(.en)
        var f3 = FakeField()
        f3.type(s3, "ci eh.")  // 문장 끝 마침표는 허용
        XCTAssertEqual(f3.text, "ci 도.")
    }

    func testDetachedParticleToggleUndoesAndRemembers() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "ci eh ")
        XCTAssertEqual(f.text, "ci 도 ")
        if let e = s.toggle() { f.apply(e) }  // 한/영 키: 방금 바꾼 단어를 되돌리고 그 단어는 다시 안 바꿈
        XCTAssertEqual(f.text, "ci eh ")
        f.type(s, "eh ")
        XCTAssertEqual(f.text, "ci eh eh ")
    }

    func testToggleBetweenWordsDropsTheEnglishContext() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "ci ")
        _ = s.toggle()  // 사용자가 직접 한/영 키를 눌렀으니 모드를 정한 것
        _ = s.toggle()
        f.type(s, "eh ")
        XCTAssertEqual(f.text, "ci eh ")
    }

    func testEnglishWithDigitsTypedInKoreanModeIsRestored() {
        // e2e=ㄷ2ㄷ, k8s=ㅏ8ㄴ: 숫자가 단어를 끊어서 첫 조각이 판정 없이 버려지던 것을 한 단어로 판정함
        for keys in ["e2e", "k8s", "i18n", "a11y", "E2E", "web3", "mp3", "h264"] {
            let s = session(.ko)
            var f = FakeField()
            f.type(s, keys + " ")
            XCTAssertEqual(f.text, keys + " ", keys)
            XCTAssertEqual(s.mode, .en, keys)
            XCTAssertEqual(s.lastLexicon?.stem, keys.count, keys)
            XCTAssertEqual(s.lastLexicon?.tail, 0, keys)
        }
    }

    func testDigitTokensThatMayBeKoreanStayAsTyped() {
        for (typed, expected) in [("gks2 ", "한2 "), ("zz2 ", "ㅋㅋ2 "), ("abc123 ", "뮻123 "), ("gks2r ", "한2ㄱ ")] {
            let s = session(.ko)
            var f = FakeField()
            f.type(s, typed)
            XCTAssertEqual(f.text, expected, typed)
            XCTAssertEqual(s.mode, .ko, typed)
        }
    }

    func testDigitsKeepTheOldBehaviourOutsideThatRule() {
        // 첫머리 숫자는 판정 없이 단어를 끊고, 그 뒤 글자는 따로 판정함 (3rkso=3 + 가내)
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "2024 3rkso ")
        XCTAssertEqual(f.text, "2024 3가내 ")
        // 영문 모드의 숫자 든 단어는 그대로 둠
        for keys in ["e2e", "k8s", "dkssud123", "abc123"] {
            let s2 = session(.en)
            var f2 = FakeField()
            f2.type(s2, keys + " ")
            XCTAssertEqual(f2.text, keys + " ", keys)
            XCTAssertEqual(s2.mode, .en, keys)
        }
        // 마지막 숫자 뒤 조각은 예전처럼 따로 판정함 (여기서는 고정 판정이 한국어 모드의 조각을 유지)
        let s3 = session(.ko)
        var f3 = FakeField()
        f3.type(s3, "gks2rkrk ")
        XCTAssertEqual(f3.text, "한2가가 ")
    }

    func testEnglishDigitTokenFixLastUndoesAndRemembers() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "e2e ")
        XCTAssertEqual(f.text, "e2e ")
        if let e = s.fixLast() { f.apply(e) }  // 마지막 단어 고치기: 방금 바꾼 단어를 되돌리고 그 단어는 다시 안 바꿈
        XCTAssertEqual(f.text, "ㄷ2ㄷ ")
        XCTAssertEqual(s.mode, .ko)
        f.type(s, "e2e ")
        XCTAssertEqual(f.text, "ㄷ2ㄷ ㄷ2ㄷ ")
    }

    func testEnglishDigitTokenToggleUndoesAndToggleAgainRedoes() {
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "e2e ")
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "ㄷ2ㄷ ")
        XCTAssertEqual(s.mode, .ko)
        if let e = s.toggle() { f.apply(e) }
        XCTAssertEqual(f.text, "e2e ")
        XCTAssertEqual(s.mode, .en)
        XCTAssertEqual(s.learnedCount, 0)
    }

    func testEnglishDigitTokenFollowedByDetachedParticleAndJoiner() {
        // 영어 + 숫자도 영어 단어라서 바로 뒤에 떨어져 온 eh는 도로 봄 (ci eh와 같음)
        let s = session(.ko)
        var f = FakeField()
        f.type(s, "e2e eh ")
        XCTAssertEqual(f.text, "e2e 도 ")
        // k8s.io: 이음 기호 앞에서 영어로 되돌리고 io는 이어서 영문 모드로 침
        let s2 = session(.ko)
        var f2 = FakeField()
        f2.type(s2, "k8s.io ")
        XCTAssertEqual(f2.text, "k8s.io ")
    }

    func testShortKoreanWordIsNotConvertedBeforeJoiners() {
        // sk-proj-... 같은 이름의 조각은 바꾸지 않음
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dl-dl ")
        XCTAssertEqual(f.text, "dl-dl ")
        let s2 = session(.en)
        var f2 = FakeField()
        f2.type(s2, "dl.exe ")
        XCTAssertEqual(f2.text, "dl.exe ")
    }

    func testShortKoreanBeforeSentenceFinalPeriod() {
        // 마침표 뒤에 스페이스가 오면 문장 끝: zz. -> ㅋㅋ. / dh. -> 오.
        let s = session(.en)
        var f = FakeField()
        f.type(s, "low zz. ")
        XCTAssertEqual(f.text, "low ㅋㅋ. ")
        XCTAssertEqual(s.mode, .ko)
        f.type(s, "dh ")
        XCTAssertEqual(f.text, "low ㅋㅋ. 오 ")
        let t = session(.en)
        var g = FakeField()
        g.type(t, "dh.\n")
        XCTAssertEqual(g.text, "오.\n")
        // 마침표 뒤에 글자가 이어지거나(dl.exe), 조각이 둘 이상이거나(a-dl.), 마침표가 겹치거나(dl..), 목록에 없으면(go.) 그대로
        for typed in ["dl.exe ", "low-dl. ", "dl.. ", "go. ", "dd. "] {
            let u = session(.en)
            var h = FakeField()
            h.type(u, typed)
            XCTAssertEqual(h.text, typed)
            XCTAssertEqual(u.mode, .en, typed)
        }
    }

    func testUndoOfShortKoreanBeforePeriodIsRemembered() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "zz. ")
        XCTAssertEqual(f.text, "ㅋㅋ. ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "zz. ")
        XCTAssertEqual(s.mode, .en)
        f.type(s, "zz. zz ")
        XCTAssertEqual(f.text, "zz. zz. zz ")
    }

    func testWordsNotInTheShortListAreKept() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "rm go ")
        XCTAssertEqual(f.text, "rm go ")
        XCTAssertEqual(s.mode, .en)
    }

    func testUndoOfShortKoreanIsRemembered() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "dh ")
        XCTAssertEqual(f.text, "오 ")
        if let e = s.fixLast() { f.apply(e) }
        XCTAssertEqual(f.text, "dh ")
        f.type(s, "dh ")
        XCTAssertEqual(f.text, "dh dh ")
    }

    func testNoLexiconMeansNoChange() {
        let s = Session(mode: .en, decide: LexiconTests.predict)
        var f = FakeField()
        f.type(s, "lowrk ")
        XCTAssertEqual(f.text, "lowrk ")
    }

    func testCompoundsAreNotSplit() {
        let s = session(.en)
        var f = FakeField()
        f.type(s, "git.lowrk ")
        XCTAssertEqual(f.text, "git.lowrk ")
    }

    static let acronymLexicon = Lexicon(english: ["low", "inf"], chat: ["ㅋㅋ", "ㅁㅁㅇ"], tailKeys: ["fmf", "dms", "goTdj", "rk"],
                                        acronymMaxKeys: 6)

    func testAcronymsTypedInKoreanMode() {
        let lex = Self.acronymLexicon
        // TC=ㅆㅊ, QA=ㅃㅁ, SDK=ㄴ아, DB=유, DNS=운 (D, N, S는 Shift가 의미 없어서 읽기와 상관없음), TCP, PDF
        for keys in ["TC", "QA", "SDK", "DB", "DNS", "SLA", "TCP", "PDF", "OS", "WIP", "ABCDEF"] {
            XCTAssertTrue(lex.englishAcronym(keys, mode: .ko), keys)
            XCTAssertFalse(lex.englishAcronym(keys, mode: .en), keys)
        }
        // Shift를 눌러 친 한국어(RJ=꺼, TL=씨, RKRH=까꼬, TKF=쌀, TLS=씬), 모두 QWERTOP, 반복, 채팅 목록, 소문자, 길이
        for keys in ["RJ", "TL", "RKRH", "TKF", "TLS", "PR", "ERP", "PO", "TT", "ZZ", "DDD", "AAD", "tc", "Tc", "TCp1", "T", "ABCDEFG"] {
            XCTAssertFalse(lex.englishAcronym(keys, mode: .ko), keys)
        }
    }

    func testAcronymWithParticleIsSplit() {
        let lex = Self.acronymLexicon
        func split(_ keys: String, _ mode: InputMode) -> Lexicon.Split? { lex.split(keys, mode: mode, predict: LexiconTests.predict) }
        for mode: InputMode in [.ko, .en] {
            XCTAssertEqual(split("TCfmf", mode), Lexicon.Split(stem: "TC", tail: "fmf"))
            XCTAssertEqual(split("SDKdms", mode)?.text, "SDK은")
            XCTAssertEqual(split("TCgoTdj", mode)?.text, "TC했어")
        }
        XCTAssertNil(split("TCxx", .ko))
        XCTAssertNil(split("RJrk", .ko))
        // 약어 앞부분이 있어도 두 글자 영어 단어까지 넓히지 않음
        XCTAssertTrue(lex.stemWithPartialTail("TCf"))
        XCTAssertFalse(lex.stemWithPartialTail("inf"))
        // 사전에 상수가 없으면(예전 모델) 규칙을 쓰지 않음
        XCTAssertFalse(LexiconTests.lexicon.englishAcronym("TC", mode: .ko))
        XCTAssertNil(LexiconTests.lexicon.split("TCfmf", mode: .ko, predict: LexiconTests.predict))
    }

    func testEnglishShapeInKoreanMode() {
        let lex = Lexicon(english: [], chat: ["ㅋㅋ", "ㅡㅡㅋ"], tailKeys: [], shapePEnMin: 0.45)
        func unsure(_ keys: String, _ mode: InputMode) -> Prediction {
            Prediction(keys: keys, mode: mode, hangul: Dubeolsik.toHangul(keys), pKo: 0.5, intended: mode)
        }
        // libobjc=ㅣㅑㅠㅐㅠㅓㅊ, pjoin=ㅔㅓㅐㅑㅜ: ㅠㅜㅡ가 아닌 낱모음이 있고 반복이 없음
        for keys in ["libobjc", "pjoin", "atopgpud"] {
            XCTAssertTrue(lex.englishShape(keys, mode: .ko, predict: unsure), keys)
        }
        // 채팅 자모 모양: ㅠㅡㅠ, ㅂㅅ, ㅜㅜㅜ, ㅗㅗㅗ, ㅡㅡㅋ(목록)
        for keys in ["bmb", "qt", "nnn", "hhh", "mmz", "gksrmfdl", "lib2c", "pj"] {
            XCTAssertFalse(lex.englishShape(keys, mode: .ko, predict: unsure), keys)
        }
        XCTAssertFalse(lex.englishShape("libobjc", mode: .en, predict: unsure))
        // 사전에 상수가 없으면(예전 모델) 규칙을 쓰지 않음
        XCTAssertFalse(LexiconTests.lexicon.englishShape("libobjc", mode: .ko, predict: unsure))
    }
}
