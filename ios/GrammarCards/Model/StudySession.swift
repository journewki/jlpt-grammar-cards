import Foundation

// MARK: - 학습 설정

struct StudySettings: Codable, Equatable {
    /// 한 사이클에 볼 카드 수
    var cardsPerSession: Int = 20
    /// 사이클 중 복습 카드(모름 + 복습 날짜가 된 카드)가 차지하는 비율 (0.0 ~ 1.0). 나머지는 새 카드.
    var reviewRatio: Double = 0.4
    /// 새 카드를 번호 순 대신 무작위로 뽑을지 (일상표현 덱)
    var randomNewOrder = false

    static let sessionSizeOptions = [10, 20, 30, 50]
}

// MARK: - 간격 반복

/// 복습 간격 규칙.
/// - 처음 본 카드를 바로 알고 있음 → 3일 뒤
/// - 알고 있음을 이어서 누를 때마다 1일 → 3일 → 7일 → 14일 → 30일 → 60일 → 120일
/// - 모름 → 연속 기록 0, 다음 사이클에 바로 다시 나옴
enum ReviewSchedule {
    /// 연속 "알고 있음" 횟수(1, 2, 3 …)별 다음 복습까지 일수
    static let steps = [1, 3, 7, 14, 30, 60, 120]

    static func nextStreak(current: Int, wasNew: Bool, known: Bool) -> Int {
        guard known else { return 0 }
        // 처음 보자마자 알고 있으면 이미 아는 것으로 보고 두 번째 간격(3일)부터
        return wasNew ? 2 : current + 1
    }

    static func intervalDays(streak: Int) -> Int {
        guard streak > 0 else { return 0 }
        return steps[min(streak, steps.count) - 1]
    }

    /// 다음 복습 날짜. 날짜 단위로 센다 (1일 뒤 = 다음 날 0시부터).
    static func dueDate(streak: Int, from date: Date, calendar: Calendar = .current) -> Date {
        let days = intervalDays(streak: streak)
        guard days > 0 else { return date }
        let day = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: days, to: day) ?? date
    }

    /// 간격 반복 도입 전 기록(dueAt 없음)의 복습 날짜: 모름은 바로, 알고 있음은 마지막으로 본 날 + 1일
    static func effectiveDue(status: CardStatus, streak: Int, dueAt: Date?, lastReviewedAt: Date?) -> Date? {
        if let dueAt { return dueAt }
        switch status {
        case .new: return nil
        case .unknown: return lastReviewedAt ?? .distantPast
        case .known: return dueDate(streak: max(streak, 1), from: lastReviewedAt ?? .distantPast)
        }
    }
}

// MARK: - 사이클 구성

/// 카드 선택에 필요한 최소 정보. SwiftData 모델과 분리해서 순수 로직으로 테스트할 수 있게 한다.
struct ProgressSnapshot {
    let status: CardStatus
    let unknownCount: Int
    let lastReviewedAt: Date?
    var streak = 0
    /// 다음 복습 날짜 (새 카드는 nil)
    var dueAt: Date? = nil

    /// 복습할 때가 됐는지 (모름 카드는 항상)
    func isDue(at now: Date = .now) -> Bool {
        switch status {
        case .new: return false
        case .unknown: return true
        case .known: return (dueAt ?? .distantPast) <= now
        }
    }
}

enum SessionBuilder {
    /// 한 급수 안에서 이번 사이클에 나올 카드를 고른다.
    ///
    /// 1. 복습 카드(모름 카드 + 복습 날짜가 된 알고 있음 카드): 모름 먼저, 그다음 복습 날짜가 오래된 순으로 `size * reviewRatio`장
    /// 2. 새 카드: 책 번호 순(randomNewOrder 면 무작위)으로 남은 자리 채움
    /// 3. 새 카드가 모자라면 남은 복습 카드로, 그래도 모자라면 복습 날짜가 가까운 카드로 채움 (미리 복습)
    /// 4. 복습 카드와 새 카드가 섞이도록 셔플
    static func build<R: RandomNumberGenerator>(
        grammar: [Grammar],
        progress: [Int: ProgressSnapshot],
        settings: StudySettings,
        now: Date = .now,
        using rng: inout R
    ) -> [Grammar] {
        let size = max(0, settings.cardsPerSession)
        let ratio = min(max(settings.reviewRatio, 0), 1)

        func status(_ g: Grammar) -> CardStatus { progress[g.no]?.status ?? .new }
        func isDue(_ g: Grammar) -> Bool { progress[g.no]?.isDue(at: now) ?? false }
        let reviewOrder: (Grammar, Grammar) -> Bool = { a, b in
            let pa = progress[a.no], pb = progress[b.no]
            let ua = pa?.status == .unknown, ub = pb?.status == .unknown
            if ua != ub { return ua }
            let da = pa?.dueAt ?? .distantPast, db = pb?.dueAt ?? .distantPast
            if da != db { return da < db }
            let la = pa?.lastReviewedAt ?? .distantPast, lb = pb?.lastReviewedAt ?? .distantPast
            if la != lb { return la < lb }
            let ca = pa?.unknownCount ?? 0, cb = pb?.unknownCount ?? 0
            if ca != cb { return ca > cb }
            return a.no < b.no
        }

        var due = grammar.filter(isDue).sorted(by: reviewOrder)
        var fresh = grammar.filter { status($0) == .new }.sorted { $0.no < $1.no }
        if settings.randomNewOrder { fresh.shuffle(using: &rng) }
        var ahead = grammar.filter { status($0) != .new && !isDue($0) }.sorted(by: reviewOrder)

        var picked: [Grammar] = []
        func take(_ pool: inout [Grammar], _ n: Int) {
            let k = min(max(n, 0), pool.count)
            picked += pool.prefix(k)
            pool.removeFirst(k)
        }

        take(&due, Int((Double(size) * ratio).rounded()))
        take(&fresh, size - picked.count)
        take(&due, size - picked.count)
        take(&ahead, size - picked.count)

        picked.shuffle(using: &rng)
        return picked
    }

    static func build(grammar: [Grammar], progress: [Int: ProgressSnapshot], settings: StudySettings) -> [Grammar] {
        var rng = SystemRandomNumberGenerator()
        return build(grammar: grammar, progress: progress, settings: settings, using: &rng)
    }
}

// MARK: - 진행 중인 사이클

/// 한 사이클의 진행 상태. 카드마다 한 번 답하면 끝나고,
/// 모름 카드는 다음 사이클에, 알고 있음 카드는 복습 날짜가 되면 다시 나온다.
struct StudySession {
    let level: JLPTLevel
    let cards: [Grammar]
    private(set) var index = 0
    private(set) var knownNos: [Int] = []
    private(set) var unknownNos: [Int] = []

    init(level: JLPTLevel, cards: [Grammar], knownNos: [Int] = [], unknownNos: [Int] = []) {
        self.level = level
        self.cards = cards
        self.knownNos = knownNos
        self.unknownNos = unknownNos
        self.index = min(knownNos.count + unknownNos.count, cards.count)
    }

    var current: Grammar? { cards.indices.contains(index) ? cards[index] : nil }
    var isFinished: Bool { index >= cards.count }
    var progressText: String { "\(min(index + 1, cards.count)) / \(cards.count)" }

    mutating func answer(known: Bool) {
        guard let card = current else { return }
        if known { knownNos.append(card.no) } else { unknownNos.append(card.no) }
        index += 1
    }
}
