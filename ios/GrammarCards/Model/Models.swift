import Foundation
import SwiftData

// MARK: - 급수

enum JLPTLevel: String, Codable, CaseIterable, Identifiable {
    case n5 = "N5", n4 = "N4", n3 = "N3", n2 = "N2", n1 = "N1"
    /// 일상표현 덱 (급수 없음, 별도 탭)
    case daily = "DAILY"

    /// 문법 탭에 나오는 급수
    static let grammarLevels: [JLPTLevel] = [.n5, .n4, .n3, .n2, .n1]

    var id: String { rawValue }
    /// 화면 표시용 이름
    var displayName: String { self == .daily ? "일상표현" : rawValue }
    /// 번들 데이터 파일 이름 (n5.json …)
    var fileName: String { rawValue.lowercased() }
}

// MARK: - 콘텐츠 (급수별 번들 JSON, 읽기 전용)

struct LevelDeck: Decodable {
    let version: Int
    let level: JLPTLevel
    let grammar: [Grammar]

    static func loadBundled(_ level: JLPTLevel, bundle: Bundle = .main) throws -> LevelDeck {
        guard let url = bundle.url(forResource: level.fileName, withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(LevelDeck.self, from: Data(contentsOf: url))
    }
}

struct Grammar: Decodable, Identifiable, Hashable {
    /// 책의 문법 번호. 급수와 상관없이 책 전체에서 고유하며 학습 기록의 키로 쓴다.
    let no: Int
    let expression: String
    let reading: String?
    /// 같은 모양의 표현을 구분하는 분류: 명사 / な형용사 / 동사 て형 …
    let category: String
    let meaningKo: String
    let connection: String
    let example: Example

    var id: Int { no }
}

struct Example: Decodable, Hashable {
    /// 루비 마크업: {漢字|かんじ}
    let sentenceJa: String
    let translationKo: String
    /// 강조할 문법 부분. 루비를 뺀 문장에서 앞에서부터 차례로 찾는다 (〜に〜がある → ["に", "があります"])
    let highlights: [String]
}

// MARK: - 사용자 학습 기록 (SwiftData, iCloud 동기화 가능)

enum CardStatus: String, Codable {
    case new, unknown, known
}

@Model
final class CardProgress {
    // CloudKit 동기화는 .unique 제약을 지원하지 않으므로 중복 방지는 코드에서 처리
    var grammarNo: Int = 0
    var levelRaw: String = JLPTLevel.n5.rawValue
    var statusRaw: String = CardStatus.new.rawValue
    var unknownCount: Int = 0
    var lastReviewedAt: Date?
    var isBookmarked: Bool = false
    /// 연속으로 "알고 있음"을 누른 횟수. 다음 복습 간격을 정한다 (ReviewSchedule)
    var streak: Int = 0
    /// 다음 복습 날짜. 이 날짜가 지나면 사이클에 복습 카드로 다시 나온다.
    var dueAt: Date?

    var status: CardStatus {
        get { CardStatus(rawValue: statusRaw) ?? .new }
        set { statusRaw = newValue.rawValue }
    }

    var level: JLPTLevel {
        get { JLPTLevel(rawValue: levelRaw) ?? .n5 }
        set { levelRaw = newValue.rawValue }
    }

    init(grammarNo: Int, level: JLPTLevel) {
        self.grammarNo = grammarNo
        self.levelRaw = level.rawValue
    }

    var snapshot: ProgressSnapshot {
        ProgressSnapshot(status: status, unknownCount: unknownCount, lastReviewedAt: lastReviewedAt,
                         streak: streak, dueAt: ReviewSchedule.effectiveDue(status: status, streak: streak,
                                                                            dueAt: dueAt, lastReviewedAt: lastReviewedAt))
    }

    /// "알고 있음" / "모름" 버튼 처리 (간격 반복).
    /// 모름 → 연속 기록이 끊기고 다음 사이클에 바로 다시 나옴.
    /// 알고 있음 → 누를 때마다 다음 복습 간격이 1일 → 3일 → 7일 … 로 늘어남.
    func record(known: Bool, at date: Date = .now) {
        // 간격 반복 도입 전에 알고 있음으로 표시한 카드는 1회 맞힌 것으로 본다
        let current = (status == .known && streak == 0) ? 1 : streak
        streak = ReviewSchedule.nextStreak(current: current, wasNew: status == .new, known: known)
        dueAt = ReviewSchedule.dueDate(streak: streak, from: date)
        lastReviewedAt = date
        if known {
            status = .known
        } else {
            status = .unknown
            unknownCount += 1
        }
    }
}

@Model
final class ReviewLog {
    var grammarNo: Int = 0
    var wasKnown: Bool = false
    var reviewedAt: Date = Date.now

    init(grammarNo: Int, wasKnown: Bool, reviewedAt: Date = .now) {
        self.grammarNo = grammarNo
        self.wasKnown = wasKnown
        self.reviewedAt = reviewedAt
    }
}
