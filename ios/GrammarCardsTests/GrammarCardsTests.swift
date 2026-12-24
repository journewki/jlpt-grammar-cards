import XCTest
@testable import GrammarCards

final class ContentTests: XCTestCase {
    /// 번들에 들어간 급수별 JSON 이 모두 읽히는지
    func testAllDecksDecode() throws {
        var seen = Set<Int>()
        for level in JLPTLevel.allCases {
            let deck = try LevelDeck.loadBundled(level)
            XCTAssertEqual(deck.level, level)
            XCTAssertFalse(deck.grammar.isEmpty, "\(level) 카드가 비어 있음")
            for g in deck.grammar {
                XCTAssertTrue(seen.insert(g.no).inserted, "#\(g.no) 번호 중복")
            }
        }
    }
}

final class RubyTests: XCTestCase {
    func testPlainText() {
        XCTAssertEqual(Ruby.plainText("{駅|えき}の{前|まえ}に"), "駅の前に")
    }

    func testSpokenTextUsesReadings() {
        XCTAssertEqual(Ruby.spokenText("{一言|ひとこと}{言|い}った"), "ひとこといった")
    }

    func testSegmentsAndHighlights() {
        let segs = Ruby.segments("{駅|えき}の{前|まえ}に{銀行|ぎんこう}があります。", highlights: ["に", "があります"])
        XCTAssertEqual(segs.first, RubySegment(base: "駅", ruby: "えき", highlighted: false))
        XCTAssertEqual(segs.first { $0.base == "銀行" }?.ruby, "ぎんこう")
        let marked = segs.filter(\.highlighted).map(\.base).joined()
        XCTAssertEqual(marked, "にがあります")
    }

    func testHighlightInsideRubyMarksWholeWord() {
        let segs = Ruby.segments("{見合|みあ}わせて", highlights: ["合わせて"])
        XCTAssertTrue(segs[0].highlighted)
    }
}

final class RelativeTimeTests: XCTestCase {
    func testKoreanRelativeTime() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(RelativeTime.korean(since: now.addingTimeInterval(-30), now: now), "방금 전")
        XCTAssertEqual(RelativeTime.korean(since: now.addingTimeInterval(-5 * 60), now: now), "5분 전")
        XCTAssertEqual(RelativeTime.korean(since: now.addingTimeInterval(-3 * 3600), now: now), "3시간 전")
        XCTAssertEqual(RelativeTime.korean(since: now.addingTimeInterval(-2 * 86400), now: now), "2일 전")
    }
}

final class FreeTrialTests: XCTestCase {
    func testResumeAndFinish() {
        let defaults = UserDefaults(suiteName: "FreeTrialTests")!
        defaults.removePersistentDomain(forName: "FreeTrialTests")
        var trial = FreeTrial(level: .n4, cardNos: [1, 2, 3])
        trial.save(defaults)
        trial.knownNos = [1]
        trial.save(defaults)
        XCTAssertEqual(FreeTrial.load(defaults)?.knownNos, [1])
        XCTAssertFalse(trial.isFinished)
        trial.unknownNos = [2, 3]
        XCTAssertTrue(trial.isFinished)
        FreeTrial.clear(defaults)
        XCTAssertNil(FreeTrial.load(defaults))
    }

    func testSessionResumesAtSavedIndex() {
        let cards = (1...3).map {
            Grammar(no: $0, expression: "", reading: nil, category: "", meaningKo: "", connection: "",
                    example: Example(sentenceJa: "", translationKo: "", highlights: []))
        }
        let s = StudySession(level: .n5, cards: cards, knownNos: [1], unknownNos: [2])
        XCTAssertEqual(s.current?.no, 3)
    }
}

final class SessionBuilderTests: XCTestCase {
    private func card(_ no: Int) -> Grammar {
        Grammar(no: no, expression: "〜\(no)", reading: nil, category: "테스트", meaningKo: "뜻",
                connection: "접속", example: Example(sentenceJa: "例", translationKo: "예", highlights: []))
    }

    private struct FixedRNG: RandomNumberGenerator {
        var state: UInt64 = 42
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    func testMixesUnknownWithNewCards() {
        let cards = (1...30).map(card)
        var progress: [Int: ProgressSnapshot] = [:]
        for no in 1...10 { progress[no] = ProgressSnapshot(status: .unknown, unknownCount: 1, lastReviewedAt: .now) }
        var rng = FixedRNG()
        let picked = SessionBuilder.build(grammar: cards, progress: progress,
                                          settings: StudySettings(cardsPerSession: 10, reviewRatio: 0.4), using: &rng)
        XCTAssertEqual(picked.count, 10)
        XCTAssertEqual(picked.filter { $0.no <= 10 }.count, 4, "모름 카드 40%")
        XCTAssertEqual(Set(picked.filter { $0.no > 10 }.map(\.no)), Set(11...16), "새 카드는 책 번호 순")
    }

    func testFillsWithUnknownWhenNoNewCardsLeft() {
        let cards = (1...5).map(card)
        var progress: [Int: ProgressSnapshot] = [:]
        for no in 1...5 { progress[no] = ProgressSnapshot(status: .unknown, unknownCount: 1, lastReviewedAt: .now) }
        var rng = FixedRNG()
        let picked = SessionBuilder.build(grammar: cards, progress: progress,
                                          settings: StudySettings(cardsPerSession: 10, reviewRatio: 0.4), using: &rng)
        XCTAssertEqual(picked.count, 5)
    }

    func testKnownCardReturnsOnlyWhenDue() {
        let cards = (1...30).map(card)
        let now = Date()
        var progress: [Int: ProgressSnapshot] = [:]
        // 1~3: 복습 날짜 지남, 4~10: 아직 안 됨
        for no in 1...3 { progress[no] = ProgressSnapshot(status: .known, unknownCount: 0, lastReviewedAt: now, streak: 1, dueAt: now.addingTimeInterval(-60)) }
        for no in 4...10 { progress[no] = ProgressSnapshot(status: .known, unknownCount: 0, lastReviewedAt: now, streak: 1, dueAt: now.addingTimeInterval(86400)) }
        var rng = FixedRNG()
        let picked = SessionBuilder.build(grammar: cards, progress: progress,
                                          settings: StudySettings(cardsPerSession: 10, reviewRatio: 0.4), now: now, using: &rng)
        XCTAssertEqual(Set(picked.filter { $0.no <= 10 }.map(\.no)), Set(1...3), "복습 날짜가 된 카드만 다시 나옴")
        XCTAssertEqual(picked.count, 10)
    }

    func testStudiesAheadWhenNothingElseLeft() {
        let cards = (1...5).map(card)
        let now = Date()
        var progress: [Int: ProgressSnapshot] = [:]
        for no in 1...5 { progress[no] = ProgressSnapshot(status: .known, unknownCount: 0, lastReviewedAt: now, streak: 3, dueAt: now.addingTimeInterval(86400 * Double(no))) }
        var rng = FixedRNG()
        let picked = SessionBuilder.build(grammar: cards, progress: progress,
                                          settings: StudySettings(cardsPerSession: 10, reviewRatio: 0.4), now: now, using: &rng)
        XCTAssertEqual(picked.count, 5, "새 카드가 없으면 복습 날짜가 가까운 카드로 채움")
    }

    func testReviewIntervalsGrow() {
        XCTAssertEqual(ReviewSchedule.nextStreak(current: 0, wasNew: true, known: true), 2, "처음 보고 알고 있음 → 3일")
        XCTAssertEqual(ReviewSchedule.nextStreak(current: 4, wasNew: false, known: false), 0, "모름 → 처음부터")
        let days = (1...9).map { ReviewSchedule.intervalDays(streak: $0) }
        XCTAssertEqual(days, [1, 3, 7, 14, 30, 60, 120, 120, 120])
        XCTAssertEqual(ReviewSchedule.intervalDays(streak: 0), 0)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let evening = cal.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 23))!
        let due = ReviewSchedule.dueDate(streak: 1, from: evening, calendar: cal)
        XCTAssertEqual(due, cal.date(from: DateComponents(year: 2026, month: 1, day: 11)), "1일 뒤 = 다음 날 0시")
    }

    func testLegacyKnownCardBecomesDueNextDay() {
        let seen = Date().addingTimeInterval(-86400 * 3)
        let due = ReviewSchedule.effectiveDue(status: .known, streak: 0, dueAt: nil, lastReviewedAt: seen)
        XCTAssertNotNil(due)
        XCTAssertLessThan(due!, Date())
    }
}
