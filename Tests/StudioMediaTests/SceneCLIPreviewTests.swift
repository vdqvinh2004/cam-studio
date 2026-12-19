import CoreGraphics
import Foundation
import StudioCore
@testable import StudioMedia
import Testing

private actor PreviewGate {
    private var entered = false
    private var enteredWaiter: CheckedContinuation<Void, Never>?
    private var released = false
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func wait() async {
        if let waiter = enteredWaiter {
            enteredWaiter = nil
            waiter.resume()
        } else {
            entered = true
        }
        if !released { await withCheckedContinuation { releaseWaiter = $0 } }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { enteredWaiter = $0 }
    }

    func release() {
        released = true
        if let waiter = releaseWaiter {
            releaseWaiter = nil
            waiter.resume()
        }
    }
}

@Suite("Scene CLI preview entry point (T009)", .serialized)
struct SceneCLIPreviewTests {
    private func prepared(_ shot: Shot, language: EditionLanguage = .en,
                          lines: [String: LocalizedText] = [:],
                          facts: [String: LocalizedText] = [:]) throws -> ShotRenderer.Prepared {
        try ShotRenderer.prepare(shot, productName: "Fixture", assets: [], mode: .photoAndNative,
                                 language: language, lines: lines, facts: facts)
    }

    private func sceneShot(_ scene: SceneV1, range: FrameRange = .init(start: 10, end: 20),
                           grade: ShotGrade = .neutral) -> Shot {
        Shot(id: UUID(), range: range,
             visual: .init(template: .scene, palette: .warm, layers: [.scene(scene)], grade: grade))
    }

    private static func motionScene() -> SceneV1 {
        SceneV1(style: .motion, palette: ["#112233"], nodes: [
            SceneNode(id: "box", kind: .rect, anim: [SceneAnimationTrack(prop: "x", keys: [
                SceneAnimationKey(t: 0, value: .number(0.1)),
                SceneAnimationKey(t: 1, value: .number(0.6)),
            ], ease: .linear)], x: 0.1, y: 0.4, w: 0.2, h: 0.2, fill: "#FF0000"),
        ])
    }

    private static func grayScene() -> SceneV1 {
        SceneV1(style: .flat, nodes: [
            SceneNode(id: "panel", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#808080"),
        ])
    }

    private static func textScene(factID: UUID) -> SceneV1 {
        SceneV1(style: .review, nodes: [
            SceneNode(id: "backdrop", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#203040"),
            SceneNode(id: "title", kind: .text, x: 0.5, y: 0.5, slot: .fact(factID.uuidString),
                      size: 0.08, color: "#FFFFFF", align: .center, weight: .bold),
        ])
    }

    private static func overBudgetScene() -> SceneV1 {
        SceneV1(style: .motion, palette: ["#112233"], nodes: [
            SceneNode(id: "dust", kind: .particles, x: 0, y: 0, w: 1, h: 1,
                      size: 0.08, color: "#FFFFFF", seed: 1, count: 2_000),
        ])
    }

    @Test("normalized shot time maps to the nearest actual frame, ties toward later")
    func timeToNearestFrame() async throws {
        let scene = Self.motionScene()
        let shot = sceneShot(scene)
        let renderer = try prepared(shot)

        let start = try await renderer.previewFrame(time: 0)
        #expect(start.frame == 0)
        #expect(start.time == 0)
        #expect(start.image.width == ShotRenderer.width)
        #expect(start.image.height == ShotRenderer.height)
        let startPixels = try pixels(start.image)
        #expect(startPixels.data == (try pixels(renderer.frame(at: shot.range.start)).data))

        let end = try await renderer.previewFrame(time: 1)
        #expect(end.frame == 9)
        let endPixels = try pixels(end.image)
        #expect(endPixels.data == (try pixels(renderer.frame(at: shot.range.end - 1)).data))
        #expect(startPixels.data != endPixels.data)

        // Default 0.5: 0.5 * 9 = 4.5 samples the later frame 5.
        let midpoint = try await renderer.previewFrame()
        #expect(midpoint.frame == 5)
        #expect(midpoint.time == 0.5)
        let midpointPixels = try pixels(midpoint.image)
        #expect(midpointPixels.data == (try pixels(renderer.frame(at: shot.range.start + 5)).data))

        let quarter = try await renderer.previewFrame(time: 0.25)
        #expect(quarter.frame == 2)
        let threeQuarters = try await renderer.previewFrame(time: 0.75)
        #expect(threeQuarters.frame == 7)

        // Four frames: midpoint 0.5 * 3 = 1.5 ties toward later frame 2.
        let fourFrameShot = sceneShot(scene, range: .init(start: 0, end: 4))
        let fourFrames = try prepared(fourFrameShot)
        let tied = try await fourFrames.previewFrame(time: 0.5)
        #expect(tied.frame == 2)
        let tiedPixels = try pixels(tied.image)
        #expect(tiedPixels.data == (try pixels(fourFrames.frame(at: 2)).data))
    }

    @Test("single-frame shot always samples frame 0 and invalid times are refused")
    func singleFrameAndInvalidTimes() async throws {
        let scene = Self.motionScene()
        let single = try prepared(sceneShot(scene, range: .init(start: 5, end: 6)))
        for time in [0.0, 0.5, 1.0] {
            let frame = try await single.previewFrame(time: time)
            #expect(frame.frame == 0)
            #expect(frame.time == time)
            let framePixels = try pixels(frame.image)
            #expect(framePixels.data == (try pixels(single.frame(at: 5)).data))
        }

        let renderer = try prepared(sceneShot(scene))
        for time in [-0.001, 1.001, .nan, .infinity, -.infinity] {
            await #expect(throws: ShotRenderer.Issue.invalidTime) {
                _ = try await renderer.previewFrame(time: time)
            }
        }
    }

    @Test("preview applies the production grade for neutral, darker and brighter shots")
    func gradePath() async throws {
        let scene = Self.grayScene()
        func sample(grade: ShotGrade) async throws -> (image: CGImage, production: CGImage) {
            let shot = sceneShot(scene, range: .init(start: 0, end: 2), grade: grade)
            let renderer = try prepared(shot)
            let preview = try await renderer.previewFrame(time: 0)
            #expect(preview.frame == 0)
            let image = try pixels(preview.image)
            #expect(image.width == ShotRenderer.width && image.height == ShotRenderer.height)
            return (preview.image, try renderer.frame(at: 0))
        }
        let neutral = try await sample(grade: .neutral)
        let darker = try await sample(grade: .darker)
        let brighter = try await sample(grade: .brighter)
        for pair in [(neutral.image, neutral.production), (darker.image, darker.production),
                     (brighter.image, brighter.production)] {
            let previewPixels = try pixels(pair.0)
            let productionPixels = try pixels(pair.1)
            #expect(previewPixels.data == productionPixels.data)
        }
        let neutralGray = try pixels(neutral.image).red(ShotRenderer.width / 2, ShotRenderer.height / 2)
        let darkerGray = try pixels(darker.image).red(ShotRenderer.width / 2, ShotRenderer.height / 2)
        let brighterGray = try pixels(brighter.image).red(ShotRenderer.width / 2, ShotRenderer.height / 2)
        #expect(darkerGray < neutralGray)
        #expect(brighterGray > neutralGray)
    }

    @Test("preview uses the requested edition text for EN and VI")
    func editionSelection() async throws {
        let factID = UUID()
        let scene = Self.textScene(factID: factID)
        let facts = [factID.uuidString: LocalizedText(en: "English title", vi: "Tiêu đề tiếng Việt")]
        let shot = sceneShot(scene, range: .init(start: 0, end: 2))
        let english = try prepared(shot, language: .en, facts: facts)
        let vietnamese = try prepared(shot, language: .vi, facts: facts)
        let enFrame = try await english.previewFrame(time: 0.5)
        let viFrame = try await vietnamese.previewFrame(time: 0.5)
        let enPixels = try pixels(enFrame.image)
        let viPixels = try pixels(viFrame.image)
        #expect(enPixels.data == (try pixels(english.frame(at: 0)).data))
        #expect(viPixels.data == (try pixels(vietnamese.frame(at: 0)).data))
        #expect(enPixels.data != viPixels.data)
    }

    @Test("over-budget scene is refused by the pre-draw cost gate")
    func costGate() async throws {
        let scene = Self.overBudgetScene()
        #expect(SceneCost.estimate(scene).isOverBudget)
        let renderer = try prepared(sceneShot(scene))
        await #expect(throws: SceneDeadline.Issue.costOverBudget) {
            _ = try await renderer.previewFrame(time: 0.5)
        }
    }

    @Test("cancellation and an expired production shot clock refuse before drawing")
    func cancellationAndExpiredClock() async throws {
        let scene = Self.motionScene()
        let renderer = try prepared(sceneShot(scene))

        let expired = SceneDeadline.ShotClock(start: ContinuousClock.now.advanced(by: .seconds(-91)),
                                              limit: .seconds(90))
        #expect(expired.isExpired)
        await #expect(throws: SceneDeadline.Issue.deadlineExceeded(node: "shot")) {
            _ = try await renderer.previewFrame(time: 0.5, shotClock: expired)
        }

        let gate = PreviewGate()
        let task = Task {
            await gate.wait()
            return try await renderer.previewFrame(time: 0.5)
        }
        await gate.waitUntilEntered()
        task.cancel()
        await gate.release()
        await #expect(throws: CancellationError.self) {
            _ = try await task.value
        }
    }

    private struct Pixels {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let data: Data

        init(_ image: CGImage) throws {
            width = image.width
            height = image.height
            bytesPerRow = image.bytesPerRow
            data = try #require(image.dataProvider?.data as Data?)
        }

        func red(_ x: Int, _ y: Int) -> Int {
            Int(data[y * bytesPerRow + x * 4])
        }
    }

    private func pixels(_ image: CGImage) throws -> Pixels {
        try Pixels(image)
    }
}
