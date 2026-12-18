import Foundation
import StudioCore
import Testing
@testable import CamStudio

@Suite struct SceneStyleReleaseTests {
    private func release(_ style: StyleRelease.Style = .pixel, route: String = "claude", prompts: Int = 20,
                         first: Int = 16, final: Int = 19, digest: String? = nil, released: Bool = true) -> StyleRelease {
        StyleRelease(style: style, route: route, prompts: prompts, firstTryValid: first, afterFollowUpsValid: final,
                     promptSetDigest: digest ?? style.committedPromptDigest, released: released)
    }

    @Test func releasedStylesNeedExactlyTwentyPromptsAndBothThresholds() {
        #expect(StyleRelease.offeredStyles(from: [release()]) == [.pixel])
        for record in [release(prompts: 10, first: 10, final: 10), release(prompts: 21, first: 21, final: 21),
                       release(prompts: Int.max, first: Int.max, final: Int.max), release(first: 15),
                       release(final: 18), release(first: 20, final: 19)] {
            #expect(!record.released)
        }
    }

    @Test func readerRequiresExplicitReleaseAndMatchingEvidenceForAnEligibleRoute() throws {
        let valid = release()
        let encoded = try JSONEncoder().encode(valid)
        let original = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        #expect(StyleRelease.decode(encoded) == [valid])
        #expect(StyleRelease.decode(try JSONEncoder().encode([valid])) == [valid])
        for key in ["released", "promptSetDigest"] {
            var missing = original
            missing.removeValue(forKey: key)
            #expect(StyleRelease.decode(try JSONSerialization.data(withJSONObject: missing)).isEmpty)
        }
        for (key, value) in [("released", false as Any), ("firstTryValid", 15), ("promptSetDigest", ""),
                             ("promptSetDigest", StyleRelease.Style.flat.committedPromptDigest), ("route", "opencode"), ("route", "unknown")] {
            var changed = original
            changed[key] = value
            let records = StyleRelease.decode(try JSONSerialization.data(withJSONObject: changed))
            #expect(records.count == 1 && StyleRelease.offeredStyles(from: records).isEmpty)
        }
        #expect(StyleRelease.decode(Data("not json".utf8)).isEmpty)
        #expect(StyleRelease.load(from: URL(fileURLWithPath: "/nonexistent/StyleReleases.json")).isEmpty)
    }

    @Test(arguments: StyleRelease.Style.allCases) func pinnedDigestMatchesCommittedPromptBytes(style: StyleRelease.Style) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "scripts/scene-trial/prompts/\(style.rawValue).txt")
        let bytes = try Data(contentsOf: file)
        #expect(Asset.sha256(of: bytes) == style.committedPromptDigest)
    }

    @Test func onlyPassingReleasedStylesAreOfferedForTheRoute() {
        let releases = [release(), release(.flat, first: 15), release(.motion, route: "codex")]
        #expect(StyleRelease.offeredStyles(from: releases) == [.pixel, .motion])
        #expect(StyleRelease.offeredStyles(from: releases, on: "claude") == [.pixel])
        #expect(StyleRelease.offeredStyles(from: releases, on: "codex") == [.motion])
        #expect(!StyleRelease.isOffered(.flat, releases: releases))
        #expect(!StyleRelease.isOffered(.pixel, on: "codex", releases: releases))
    }

    @Test func testOnlyOverrideHidesTheShippedCatalog() {
        #expect(!StyleRelease.isOffered(.pixel, releases: []))
        StyleRelease.$override.withValue([.pixel: true, .flat: false]) {
            #expect(StyleRelease.offeredStyles() == [.pixel])
            #expect(StyleRelease.isOffered(.pixel))
            #expect(!StyleRelease.isOffered(.flat))
            #expect(!StyleRelease.isOffered(.motion))
        }
        #expect(!StyleRelease.isOffered(.pixel, releases: []))
    }

    @Test func shippedBundleLookupFindsStyleReleasesResource() throws {
        let url = try #require(StyleRelease.bundledURL())
        #expect(url.lastPathComponent == "StyleReleases.json")
        #expect(StyleRelease.load(from: .module) == StyleRelease.decode(try Data(contentsOf: url)))
        #expect(StyleRelease.load(from: .module).isEmpty)
    }
}
