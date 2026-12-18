import Foundation
import StudioCore
import Testing
@testable import StudioMedia

// T022 (002-scene-dsl): motion tests for FR-008 (`Scene.camera`, `Node.anim`, `Node.depth`).
// T028 implements easing, node tracks, camera and depth parallax at sampled shot-relative times in
// `Sources/StudioMedia/SceneMotion.swift`; the fixture sanity and behaviour tests both run.

@Suite("Scene motion fixture sanity (T022)")
struct SceneMotionFixtureTests {
    @Test("motion reference scene carries a decodable camera track and node animation keys")
    func motionReferenceSceneDecodes() throws {
        let scene = try SceneReferenceFixtures.scene("motion")
        #expect(scene.camera.count >= 2)
        let first = try #require(scene.camera.first)
        let last = try #require(scene.camera.last)
        #expect(first.t == 0)
        #expect(last.t == 1)
        #expect(scene.camera.allSatisfy { $0.t >= 0 && $0.t <= 1 })
        #expect(scene.camera.count == scene.camera.map(\.t).sorted().count)

        let animated = scene.nodes.filter { !$0.anim.isEmpty }
        #expect(!animated.isEmpty)
        for node in animated {
            for track in node.anim {
                #expect(track.keys.count >= SceneLimits.minAnimKeys)
                #expect(track.keys.count <= SceneLimits.maxAnimKeys)
                #expect(track.keys.allSatisfy { $0.t >= 0 && $0.t <= 1 })
            }
        }

        let keyframes = scene.cameraKeyframes(frameCount: 300)
        #expect(keyframes.count == scene.camera.count)
        #expect(keyframes.first?.frame == 0)
        #expect(keyframes.last?.frame == 299)
    }
}

// Seam implemented in T028 (`Sources/StudioMedia/SceneMotion.swift`):
// - `SceneMotion.ease(_ ease: SceneEase, _ progress: Double) -> Double`
// - `SceneMotion.value(for track: SceneAnimationTrack, at time: Double) -> SceneAnimationValue?`
// - `SceneMotion.values(for node: SceneNode, at time: Double) -> [String: SceneAnimationValue]`
// - `SceneMotion.camera(in scene: SceneV1, at time: Double, depth: Double = 1) -> SceneMotion.Camera`
//   with `Camera { scale, x, y }`; depth (Node.depth, 0...1) scales the camera x/y shift only;
//   scale applies to every depth. Times are shot-relative t in [0,1], clamped at the ends; the ease
//   of a keyframe segment is applied to the segment progress.

private func close(_ a: Double, _ b: Double, tolerance: Double = 1e-9) -> Bool {
    abs(a - b) <= tolerance
}

@Suite("Scene motion behaviour (T022)")
struct SceneMotionBehaviourTests {
    @Test("easing interpolates 0 to 1, stays monotone and keeps the expected curve shape")
    func easingCurves() {
        let samples = stride(from: 0.0, through: 1.0, by: 0.05).map { $0 }
        for ease in SceneEase.allCases {
            #expect(close(SceneMotion.ease(ease, 0), 0))
            #expect(close(SceneMotion.ease(ease, 1), 1))
            let values = samples.map { SceneMotion.ease(ease, $0) }
            for value in values {
                #expect((0...1).contains(value), "\(ease) left 0...1")
            }
            for index in 1..<values.count {
                #expect(values[index] >= values[index - 1] - 1e-12, "\(ease) not monotone")
            }
        }
        for progress in samples {
            #expect(close(SceneMotion.ease(.linear, progress), progress))
        }
        for progress in [0.1, 0.25, 0.4, 0.75, 0.9] {
            #expect(SceneMotion.ease(.easeIn, progress) < progress)
            #expect(SceneMotion.ease(.out, progress) > progress)
        }
        #expect(close(SceneMotion.ease(.inOut, 0.5), 0.5))
        for progress in [0.1, 0.25, 0.4, 0.5, 0.6, 0.75, 0.9] {
            #expect(close(SceneMotion.ease(.out, progress),
                          1 - SceneMotion.ease(.easeIn, 1 - progress), tolerance: 1e-6))
            #expect(close(SceneMotion.ease(.inOut, progress),
                          1 - SceneMotion.ease(.inOut, 1 - progress), tolerance: 1e-6))
        }
    }

    @Test("node tracks interpolate keys, ease each segment, clamp at the ends and handle colour")
    func nodeTracksAtSampledTimes() throws {
        let opacity = SceneAnimationTrack(
            prop: "opacity",
            keys: [.init(t: 0, value: .number(0)), .init(t: 0.4, value: .number(1))],
            ease: .out)
        #expect(SceneMotion.value(for: opacity, at: -0.5) == .number(0))
        #expect(SceneMotion.value(for: opacity, at: 0) == .number(0))
        let halfway = try #require(SceneMotion.value(for: opacity, at: 0.2))
        guard case let .number(opacityValue) = halfway else {
            Issue.record("opacity track did not return a number")
            return
        }
        #expect(close(opacityValue, SceneMotion.ease(.out, 0.5)))
        #expect(opacityValue > 0.5 && opacityValue < 1)
        #expect(SceneMotion.value(for: opacity, at: 0.4) == .number(1))
        #expect(SceneMotion.value(for: opacity, at: 1.5) == .number(1))

        let linear = SceneAnimationTrack(
            prop: "y",
            keys: [.init(t: 0, value: .number(0.2)), .init(t: 1, value: .number(0.8))],
            ease: .linear)
        let y = try #require(SceneMotion.value(for: linear, at: 0.25))
        guard case let .number(yValue) = y else {
            Issue.record("y track did not return a number")
            return
        }
        #expect(close(yValue, 0.35))

        let multi = SceneAnimationTrack(
            prop: "size",
            keys: [.init(t: 0, value: .number(0)),
                   .init(t: 0.5, value: .number(1)),
                   .init(t: 1, value: .number(0.5))],
            ease: .linear)
        let firstHalf = try #require(SceneMotion.value(for: multi, at: 0.25))
        let secondHalf = try #require(SceneMotion.value(for: multi, at: 0.75))
        #expect(firstHalf == .number(0.5))
        #expect(secondHalf == .number(0.75))

        let color = SceneAnimationTrack(
            prop: "fill",
            keys: [.init(t: 0, value: .color("#000000")), .init(t: 1, value: .color("#FFFFFF"))],
            ease: .linear)
        #expect(SceneMotion.value(for: color, at: 0) == .color("#000000"))
        #expect(SceneMotion.value(for: color, at: 1) == .color("#FFFFFF"))
        let midColor = try #require(SceneMotion.value(for: color, at: 0.5))
        guard case let .color(hex) = midColor else {
            Issue.record("fill track did not return a colour")
            return
        }
        let channels = try #require(editableHexChannels(hex))
        #expect(channels.allSatisfy { (125...130).contains($0) }, "midpoint colour \(hex)")

        let node = SceneNode(id: "title", kind: .text, anim: [opacity, multi],
                             x: 0.5, y: 0.5, slot: .productName, size: 0.08, color: "#FFFFFF")
        let values = SceneMotion.values(for: node, at: 0.2)
        #expect(values["opacity"] == halfway)
        #expect(values["size"] == .number(0.4))
    }

    @Test("mixed RGB/RGBA and palette colour tracks blend alpha instead of snapping opaque")
    func mixedLengthColorFade() throws {
        let fade = SceneAnimationTrack(
            prop: "fill",
            keys: [.init(t: 0, value: .color("#FF000000")), .init(t: 1, value: .color("#FF0000"))],
            ease: .linear)
        #expect(SceneMotion.value(for: fade, at: 0) == .color("#FF000000"))
        var previousAlpha = 0
        for time in [0.1, 0.25, 0.5, 0.75, 0.9] {
            let value = try #require(SceneMotion.value(for: fade, at: time))
            guard case let .color(hex) = value else {
                Issue.record("fill track did not return a colour at \(time)")
                return
            }
            let channels = try #require(editableHexChannels(hex))
            #expect(channels == [255, 0, 0], "RGB changed at \(time): \(hex)")
            let alpha = try #require(editableHexAlpha(hex))
            #expect(alpha > 0 && alpha < 255, "alpha is not fading at \(time): \(hex)")
            #expect(alpha > previousAlpha, "alpha not increasing at \(time)")
            previousAlpha = alpha
        }
        #expect(SceneMotion.value(for: fade, at: 0.5) == .color("#FF000080"))

        let paletteFade = SceneAnimationTrack(
            prop: "fill",
            keys: [.init(t: 0, value: .color("p0")), .init(t: 1, value: .color("p1"))],
            ease: .linear)
        let palette = ["#FF000000", "#0000FF"]
        #expect(SceneMotion.value(for: paletteFade, at: 0.25, palette: palette) == .color("#BF004040"))
        #expect(SceneMotion.value(for: paletteFade, at: 0.5, palette: palette) == .color("#80008080"))
        let node = SceneNode(id: "card", kind: .rect, anim: [paletteFade],
                             x: 0, y: 0, w: 1, h: 1, fill: "p0")
        let values = SceneMotion.values(for: node, at: 0.5, palette: palette)
        #expect(values["fill"] == SceneAnimationValue.color("#80008080"))
    }

    @Test("camera interpolates keyframes at sampled shot-relative times and clamps at the ends")
    func cameraAtSampledTimes() throws {
        let node = SceneNode(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#000000")
        let scene = SceneV1(style: .motion, nodes: [node], camera: [
            SceneCameraKeyframe(t: 0, scale: 1, x: 0, y: 0, ease: .linear),
            SceneCameraKeyframe(t: 0.5, scale: 1.2, x: 0.1, y: -0.1, ease: .linear),
            SceneCameraKeyframe(t: 1, scale: 1.05, x: 0.02, y: -0.02, ease: .linear),
        ])

        func expectCamera(at time: Double, scale: Double, x: Double, y: Double,
                          sourceLocation: SourceLocation = #_sourceLocation) {
            let camera = SceneMotion.camera(in: scene, at: time)
            #expect(close(camera.scale, scale), "scale at \(time)",
                    sourceLocation: sourceLocation)
            #expect(close(camera.x, x), "x at \(time)", sourceLocation: sourceLocation)
            #expect(close(camera.y, y), "y at \(time)", sourceLocation: sourceLocation)
        }
        expectCamera(at: -1, scale: 1, x: 0, y: 0)
        expectCamera(at: 0, scale: 1, x: 0, y: 0)
        expectCamera(at: 0.25, scale: 1.1, x: 0.05, y: -0.05)
        expectCamera(at: 0.5, scale: 1.2, x: 0.1, y: -0.1)
        expectCamera(at: 0.75, scale: 1.125, x: 0.06, y: -0.06)
        expectCamera(at: 1, scale: 1.05, x: 0.02, y: -0.02)
        expectCamera(at: 2, scale: 1.05, x: 0.02, y: -0.02)

        let noCamera = SceneV1(style: .flat, nodes: [node])
        let identity = SceneMotion.camera(in: noCamera, at: 0.4)
        #expect(close(identity.scale, 1))
        #expect(close(identity.x, 0))
        #expect(close(identity.y, 0))

        let offset = SceneV1(style: .flat, nodes: [node], camera: [
            SceneCameraKeyframe(t: 0.2, scale: 1.5, x: 0.3, y: 0.1, ease: .linear),
            SceneCameraKeyframe(t: 0.8, scale: 2.0, x: 0.4, y: 0.2, ease: .linear),
        ])
        let before = SceneMotion.camera(in: offset, at: 0)
        #expect(close(before.scale, 1.5) && close(before.x, 0.3) && close(before.y, 0.1))
        let after = SceneMotion.camera(in: offset, at: 1)
        #expect(close(after.scale, 2.0) && close(after.x, 0.4) && close(after.y, 0.2))

        let eased = SceneV1(style: .motion, nodes: [node], camera: [
            SceneCameraKeyframe(t: 0, scale: 1, x: 0, y: 0, ease: .inOut),
            SceneCameraKeyframe(t: 1, scale: 1.2, x: 0.2, y: -0.2, ease: .inOut),
        ])
        let quarter = SceneMotion.camera(in: eased, at: 0.25)
        let progress = SceneMotion.ease(.inOut, 0.25)
        #expect(close(quarter.scale, 1 + 0.2 * progress))
        #expect(close(quarter.x, 0.2 * progress))
        #expect(close(quarter.y, -0.2 * progress))
    }

    @Test("depth scales camera shift per node for parallax while zoom stays shared")
    func depthParallax() throws {
        let node = SceneNode(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#000000")
        let scene = SceneV1(style: .motion, nodes: [node], camera: [
            SceneCameraKeyframe(t: 0, scale: 1, x: 0, y: 0, ease: .linear),
            SceneCameraKeyframe(t: 0.5, scale: 1.2, x: 0.1, y: -0.1, ease: .linear),
            SceneCameraKeyframe(t: 1, scale: 1.05, x: 0.02, y: -0.02, ease: .linear),
        ])
        let full = SceneMotion.camera(in: scene, at: 0.25)
        let near = SceneMotion.camera(in: scene, at: 0.25, depth: 0)
        let half = SceneMotion.camera(in: scene, at: 0.25, depth: 0.5)

        #expect(close(near.x, 0))
        #expect(close(near.y, 0))
        #expect(close(near.scale, full.scale), "zoom applies at every depth")
        #expect(close(half.x, full.x * 0.5))
        #expect(close(half.y, full.y * 0.5))
        #expect(close(half.scale, full.scale))

        let foreground = SceneNode(id: "fg", kind: .rect, depth: 0.25, x: 0, y: 0, w: 1, h: 1, fill: "#000000")
        let byNodeDepth = SceneMotion.camera(in: scene, at: 0.25, depth: foreground.depth)
        #expect(close(byNodeDepth.x, full.x * 0.25))
        #expect(close(byNodeDepth.y, full.y * 0.25))
        #expect(close(byNodeDepth.scale, full.scale))

        let noCamera = SceneV1(style: .flat, nodes: [node])
        for depth in [0.0, 0.25, 0.5, 1.0] {
            let camera = SceneMotion.camera(in: noCamera, at: 0.3, depth: depth)
            #expect(close(camera.scale, 1) && close(camera.x, 0) && close(camera.y, 0))
        }
    }

    @Test("reference motion scene samples camera and node opacity track at expected times")
    func referenceMotionSceneAtSampledTimes() throws {
        let scene = try SceneReferenceFixtures.scene("motion")
        #expect(scene.camera.count == 2)
        let start = SceneMotion.camera(in: scene, at: 0)
        #expect(close(start.scale, 1) && close(start.x, 0) && close(start.y, 0))
        let mid = SceneMotion.camera(in: scene, at: 0.5)
        let midProgress = SceneMotion.ease(.inOut, 0.5)
        #expect(close(mid.scale, 1 + 0.06 * midProgress))
        #expect(close(mid.x, 0.01 * midProgress))
        #expect(close(mid.y, -0.01 * midProgress))
        let end = SceneMotion.camera(in: scene, at: 1)
        #expect(close(end.scale, 1.06) && close(end.x, 0.01) && close(end.y, -0.01))

        let animated = try #require(scene.nodes.first { $0.id == "n005" })
        let atStart = try #require(SceneMotion.values(for: animated, at: 0)["opacity"])
        let atPeak = try #require(SceneMotion.values(for: animated, at: 0.4)["opacity"])
        let atEnd = try #require(SceneMotion.values(for: animated, at: 1)["opacity"])
        #expect(atStart == .number(0))
        #expect(atPeak == .number(1))
        #expect(atEnd == .number(1))
        let atFifth = try #require(SceneMotion.values(for: animated, at: 0.2)["opacity"])
        guard case let .number(opacity) = atFifth else {
            Issue.record("opacity track did not return a number")
            return
        }
        #expect(close(opacity, SceneMotion.ease(.out, 0.5)))
        #expect(opacity > 0.5)
    }
}

private func editableHexChannels(_ text: String) -> [Int]? {
    let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
    guard hex.count == 6 || hex.count == 8, let value = Int(hex.prefix(6), radix: 16) else { return nil }
    return [(value >> 16) & 255, (value >> 8) & 255, value & 255]
}

private func editableHexAlpha(_ text: String) -> Int? {
    let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
    guard hex.count == 8, let value = Int(hex.suffix(2), radix: 16) else { return nil }
    return value
}
