import Foundation
import StudioProviders

/// One shipped style-trial record (OD-3, data-model `StyleRelease`).
/// A style is offered for new generation only when a recorded run passes both gates.
struct StyleRelease: Codable, Equatable, Sendable {
    enum Style: String, CaseIterable, Codable, Sendable {
        case pixel, flat, motion, review

        // SHA-256 of the committed scripts/scene-trial/prompts/<style>.txt bytes.
        var committedPromptDigest: String {
            switch self {
            case .pixel: "e843a432b1140630b1cea5e2bc652d61d6421a741aa232f51b4eb218747db7f9"
            case .flat: "a74e1c9d0d8f0377aadc6e01fd9e654a348f40a8f69176f28f9a73f6db5b7677"
            case .motion: "85a36853d22e3e54ca2e24e733858ed7483d5c053774e1d7a6c9993d565024dc"
            case .review: "aff37be590c93693cf7f60b8bec7e2e94e6e4ccb44eb49f7adc604998ae4420c"
            }
        }
    }

    let style: Style
    let route: String
    let prompts: Int
    let firstTryValid: Int
    let afterFollowUpsValid: Int
    let promptSetDigest: String
    let released: Bool

    init(style: Style, route: String, prompts: Int, firstTryValid: Int, afterFollowUpsValid: Int,
         promptSetDigest: String, released: Bool) {
        self.style = style
        self.route = route
        self.prompts = prompts
        self.firstTryValid = firstTryValid
        self.afterFollowUpsValid = afterFollowUpsValid
        self.promptSetDigest = promptSetDigest
        self.released = released && Self.eligibleRoute(route) && promptSetDigest == style.committedPromptDigest
            && Self.passesGate(prompts: prompts, firstTryValid: firstTryValid, afterFollowUpsValid: afterFollowUpsValid)
    }

    static func passesGate(prompts: Int, firstTryValid: Int, afterFollowUpsValid: Int) -> Bool {
        prompts == 20 && (16...20).contains(firstTryValid)
            && (19...20).contains(afterFollowUpsValid) && firstTryValid <= afterFollowUpsValid
    }

    private static func eligibleRoute(_ route: String) -> Bool {
        guard let vendor = ProviderVendor(rawValue: route) else { return false }
        return ProviderRoute(provider: vendor, capability: .scene) != nil
    }

    private enum CodingKeys: String, CodingKey {
        case style, route, prompts, firstTryValid, afterFollowUpsValid, promptSetDigest, released
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let style = try container.decode(Style.self, forKey: .style)
        let route = try container.decode(String.self, forKey: .route)
        let prompts = try container.decode(Int.self, forKey: .prompts)
        let firstTryValid = try container.decode(Int.self, forKey: .firstTryValid)
        let afterFollowUpsValid = try container.decode(Int.self, forKey: .afterFollowUpsValid)
        let digest = try container.decode(String.self, forKey: .promptSetDigest)
        let claimed = try container.decode(Bool.self, forKey: .released)
        self.init(style: style, route: route, prompts: prompts, firstTryValid: firstTryValid,
                  afterFollowUpsValid: afterFollowUpsValid, promptSetDigest: digest, released: claimed)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(style, forKey: .style)
        try container.encode(route, forKey: .route)
        try container.encode(prompts, forKey: .prompts)
        try container.encode(firstTryValid, forKey: .firstTryValid)
        try container.encode(afterFollowUpsValid, forKey: .afterFollowUpsValid)
        try container.encode(promptSetDigest, forKey: .promptSetDigest)
        try container.encode(released, forKey: .released)
    }
}

/// Reads shipped `StyleReleases.json` records (array or one object). Missing, malformed or
/// non-passing records hide the style; nothing fails open.
extension StyleRelease {
    private static let resourceName = "StyleReleases"

    /// Tests scope the offered styles to their own task; shipping code never sets this.
    @TaskLocal static var override: [Style: Bool]? = nil

    static func decode(_ data: Data) -> [StyleRelease] {
        let decoder = JSONDecoder()
        if let records = try? decoder.decode([StyleRelease].self, from: data) { return records }
        if let record = try? decoder.decode(StyleRelease.self, from: data) { return [record] }
        return []
    }

    static func load(from url: URL) -> [StyleRelease] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return decode(data)
    }

    static func bundledURL(in bundle: Bundle = .module) -> URL? {
        bundle.url(forResource: resourceName, withExtension: "json")
    }

    static func load(from bundle: Bundle = .module) -> [StyleRelease] {
        guard let url = bundledURL(in: bundle) else { return [] }
        return load(from: url)
    }

    static func offeredStyles(from releases: [StyleRelease], on route: String? = nil) -> [Style] {
        let passing = releases.filter { record in
            record.released && (route == nil || record.route == route)
        }
        let names = Set(passing.map(\.style))
        return Style.allCases.filter(names.contains)
    }

    static func isOffered(_ style: Style, on route: String? = nil, releases: [StyleRelease]? = nil) -> Bool {
        if let override { return override[style] == true }
        return offeredStyles(from: releases ?? load(), on: route).contains(style)
    }

    static func offeredStyles(on route: String? = nil) -> [Style] {
        if let override { return Style.allCases.filter { override[$0] == true } }
        return offeredStyles(from: load(), on: route)
    }
}
