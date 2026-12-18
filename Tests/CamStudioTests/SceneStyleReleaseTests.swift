import Foundation
import Testing
@testable import CamStudio

@Suite struct SceneStyleReleaseTests {
    @Test func sixteenOfTwentyFirstTryAndNineteenAfterFollowUpsPass() {
        let release = StyleRelease(style: .pixel, route: "claude", prompts: 20, firstTryValid: 16,
                                   afterFollowUpsValid: 19, promptSetDigest: "abc")
        #expect(release.released)
        #expect(StyleRelease.offeredStyles(from: [release]) == [.pixel])
    }

    @Test func fifteenOfTwentyFirstTryFailsTheGate() {
        let release = StyleRelease(style: .pixel, route: "claude", prompts: 20, firstTryValid: 15,
                                   afterFollowUpsValid: 20)
        #expect(!release.released)
        #expect(StyleRelease.offeredStyles(from: [release]).isEmpty)
    }

    @Test func eighteenOfTwentyAfterFollowUpsFailsTheGate() {
        let release = StyleRelease(style: .flat, route: "codex", prompts: 20, firstTryValid: 20,
                                   afterFollowUpsValid: 18)
        #expect(!release.released)
        #expect(StyleRelease.offeredStyles(from: [release]).isEmpty)
    }

    @Test func tenOfTenPassesButFewerThanTenPromptsDoesNot() {
        let ten = StyleRelease(style: .motion, route: "claude", prompts: 10, firstTryValid: 8, afterFollowUpsValid: 10)
        let five = StyleRelease(style: .review, route: "claude", prompts: 5, firstTryValid: 5, afterFollowUpsValid: 5)
        #expect(ten.released)
        #expect(!five.released)
    }

    @Test func shippedClaimCannotOverrideFailingCounts() throws {
        let json = """
        [{"style":"pixel","route":"claude","prompts":20,"firstTryValid":15,"afterFollowUpsValid":19,
          "promptSetDigest":"abc","released":true}]
        """
        let records = StyleRelease.decode(Data(json.utf8))
        #expect(records.count == 1)
        #expect(records[0].released == false)
        #expect(StyleRelease.offeredStyles(from: records).isEmpty)
    }

    @Test func readerLoadsArrayAndSingleRecordAndHidesMissingOrMalformedData() throws {
        let record = StyleRelease(style: .review, route: "claude", prompts: 20, firstTryValid: 16,
                                  afterFollowUpsValid: 19, promptSetDigest: "abc")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let array = try encoder.encode([record])
        let single = try encoder.encode(record)
        #expect(StyleRelease.decode(array) == [record])
        #expect(StyleRelease.decode(single) == [record])
        #expect(StyleRelease.decode(Data("not json".utf8)).isEmpty)
        #expect(StyleRelease.load(from: URL(fileURLWithPath: "/nonexistent/StyleReleases.json")).isEmpty)

        let directory = FileManager.default.temporaryDirectory.appending(path: "StyleReleaseTests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "StyleReleases.json")
        try array.write(to: url)
        #expect(StyleRelease.load(from: url) == [record])
    }

    @Test func onlyPassingReleasedStylesAreOfferedForTheRoute() {
        let pixel = StyleRelease(style: .pixel, route: "claude", prompts: 20, firstTryValid: 16, afterFollowUpsValid: 19)
        let flatHeld = StyleRelease(style: .flat, route: "claude", prompts: 20, firstTryValid: 15, afterFollowUpsValid: 20)
        let motionCodex = StyleRelease(style: .motion, route: "codex", prompts: 20, firstTryValid: 16, afterFollowUpsValid: 19)
        let releases = [pixel, flatHeld, motionCodex]
        #expect(StyleRelease.offeredStyles(from: releases) == [.pixel, .motion])
        #expect(StyleRelease.offeredStyles(from: releases, on: "claude") == [.pixel])
        #expect(StyleRelease.offeredStyles(from: releases, on: "codex") == [.motion])
        #expect(StyleRelease.isOffered(.flat, releases: releases) == false)
        #expect(StyleRelease.isOffered(.pixel, on: "codex", releases: releases) == false)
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
}
