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
    private func runTrialSummary(evidence: URL, output: URL) throws -> (Int32, String) {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = [root.appending(path: "scripts/scene-trial-summary.sh").path,
                             evidence.path, output.path]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            + String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return (process.terminationStatus, text)
    }

    private func writeTrialEvidence(style: StyleRelease.Style, route: String,
                                    firstTryValid: Int, withinCapValid: Int,
                                    to url: URL) throws {
        let entries: [[String: Any]] = (0..<20).map { index in
            ["index": index + 1, "prompt": "prompt \(index + 1)", "attempted": true,
             "firstTryValid": index < firstTryValid, "withinCapValid": index < withinCapValid,
             "callsUsed": 1, "durationsMs": [1], "refusalReasons": []]
        }
        let evidence: [String: Any] = ["style": style.rawValue, "route": route, "prompts": 20,
                                       "perPrompt": entries]
        try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys]).write(to: url)
    }

    @Test func trialSummaryWritesShippedStyleReleaseRecordAtGateBoundaries() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SceneStyleRelease-\(UUID())",
                                                                    directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let keys: Set<String> = ["style", "route", "prompts", "firstTryValid", "afterFollowUpsValid",
                                 "promptSetDigest", "released"]
        let cases: [(style: StyleRelease.Style, route: String, first: Int, final: Int, released: Bool, label: String)] = [
            (.pixel, "claude", 16, 19, true, "16/20 first try and 19/20 within cap pass"),
            (.flat, "codex", 19, 20, true, "19/20 first try and 20/20 within cap pass"),
            (.pixel, "claude", 15, 19, false, "15/20 first try fails"),
            (.motion, "codex", 16, 18, false, "18/20 within cap fails"),
        ]
        for (index, item) in cases.enumerated() {
            let evidence = root.appending(path: "evidence-\(index).json")
            let output = root.appending(path: "record-\(index).json")
            try writeTrialEvidence(style: item.style, route: item.route,
                                   firstTryValid: item.first, withinCapValid: item.final, to: evidence)
            let (status, log) = try runTrialSummary(evidence: evidence, output: output)
            #expect(status == 0, "\(item.label): \(log)")
            let data = try Data(contentsOf: output)
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(Set(object.keys) == keys, "\(item.label)")
            #expect(object["style"] as? String == item.style.rawValue)
            #expect(object["route"] as? String == item.route)
            #expect(object["prompts"] as? Int == 20)
            #expect(object["firstTryValid"] as? Int == item.first)
            #expect(object["afterFollowUpsValid"] as? Int == item.final)
            #expect(object["promptSetDigest"] as? String == item.style.committedPromptDigest)
            #expect(object["released"] as? Bool == item.released, "\(item.label): \(log)")
            let decoded = try #require(StyleRelease.decode(data).first)
            #expect(decoded.released == item.released, "\(item.label)")
            #expect(decoded.style == item.style && decoded.route == item.route)
        }
    }

    @Test func trialSummaryRefusesReleaseWhileAnyPromptIsUnattempted() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SceneStyleRelease-\(UUID())",
                                                                    directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let evidence = root.appending(path: "evidence.json")
        let output = root.appending(path: "record.json")
        let entries: [[String: Any]] = (0..<20).map { index in
            ["index": index + 1, "prompt": "prompt \(index + 1)", "attempted": index != 19,
             "firstTryValid": index < 19, "withinCapValid": index < 19,
             "callsUsed": 1, "durationsMs": [1], "refusalReasons": []]
        }
        let payload: [String: Any] = ["style": StyleRelease.Style.pixel.rawValue, "route": "claude",
                                      "prompts": 20, "perPrompt": entries]
        try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]).write(to: evidence)
        let (status, log) = try runTrialSummary(evidence: evidence, output: output)
        #expect(status == 0, "\(log)")
        let data = try Data(contentsOf: output)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["firstTryValid"] as? Int == 19)
        #expect(object["afterFollowUpsValid"] as? Int == 19)
        #expect(object["released"] as? Bool == false, "\(log)")
        #expect(StyleRelease.decode(data).first?.released == false)
    }

    @Test func shippedBundleContainsTheCheckedStyleCatalog() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/CamStudio/Resources/StyleReleases.json")
        let bundled = try #require(Bundle.module.url(forResource: "StyleReleases", withExtension: "json"))
        #expect(try Data(contentsOf: bundled) == Data(contentsOf: source))
    }

    @Test func bundledPassingPixelRecordOffersTheStyle() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "SceneStyleRelease-\(UUID()).bundle")
        let resources = root.appending(path: "Contents/Resources")
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try PropertyListSerialization.data(fromPropertyList: ["CFBundlePackageType": "BNDL"], format: .xml, options: 0)
            .write(to: root.appending(path: "Contents/Info.plist"))
        try JSONEncoder().encode([release()]).write(to: resources.appending(path: "StyleReleases.json"))
        let bundle = try #require(Bundle(url: root))
        #expect(StyleRelease.offeredStyles(from: StyleRelease.load(from: bundle)) == [.pixel])
    }
}
