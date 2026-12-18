import Foundation

/// Fixed label words a scene text node may show in either language edition (FR-010).
public enum SceneLabel: String, Codable, CaseIterable, Sendable {
    case productReview
    case price
    case pros
    case cons
    case rating
    case verdict
    case feature
    case specs

    case step
    case tip
    case summary
    case before
    case after
    case new

    case hello
    case thanks

    case start
    case pressStart
    case level
    case score
    case highScore
    case gameOver

    public var text: LocalizedText {
        switch self {
        case .productReview: LocalizedText(en: "Product Review", vi: "Đánh giá sản phẩm")
        case .price: LocalizedText(en: "Price", vi: "Giá")
        case .pros: LocalizedText(en: "Pros", vi: "Ưu điểm")
        case .cons: LocalizedText(en: "Cons", vi: "Nhược điểm")
        case .rating: LocalizedText(en: "Rating", vi: "Đánh giá")
        case .verdict: LocalizedText(en: "Verdict", vi: "Kết luận")
        case .feature: LocalizedText(en: "Feature", vi: "Tính năng")
        case .specs: LocalizedText(en: "Specs", vi: "Thông số")
        case .step: LocalizedText(en: "Step", vi: "Bước")
        case .tip: LocalizedText(en: "Tip", vi: "Mẹo")
        case .summary: LocalizedText(en: "Summary", vi: "Tóm tắt")
        case .before: LocalizedText(en: "Before", vi: "Trước")
        case .after: LocalizedText(en: "After", vi: "Sau")
        case .new: LocalizedText(en: "New", vi: "Mới")
        case .hello: LocalizedText(en: "Hello", vi: "Xin chào")
        case .thanks: LocalizedText(en: "Thanks", vi: "Cảm ơn")
        case .start: LocalizedText(en: "Start", vi: "Bắt đầu")
        case .pressStart: LocalizedText(en: "Press Start", vi: "Nhấn để bắt đầu")
        case .level: LocalizedText(en: "Level", vi: "Màn chơi")
        case .score: LocalizedText(en: "Score", vi: "Điểm")
        case .highScore: LocalizedText(en: "High Score", vi: "Điểm cao")
        case .gameOver: LocalizedText(en: "Game Over", vi: "Trò chơi kết thúc")
        }
    }

    public func text(_ language: EditionLanguage) -> String { text[language] }
}

/// Lookup of the fixed bilingual label list by the `label(name)` value used in scenes.
public enum SceneLabels {
    public static let all: [SceneLabel] = SceneLabel.allCases

    public static func text(for name: String) -> LocalizedText? {
        SceneLabel(rawValue: name)?.text
    }

    public static func text(for name: String, language: EditionLanguage) -> String? {
        SceneLabel(rawValue: name)?.text(language)
    }
}
