import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import StudioCore
@testable import StudioMedia
import Testing
import UniformTypeIdentifiers

enum SceneFinalFrames {
    private struct Placement: Decodable {
        let ref: String
        let pose: String
        let expression: String
        let x: Double
        let y: Double
        let size: Double
    }

    private struct CharacterFixture: Decodable {
        let definition: CharacterDefinition
        let placements: [String: Placement]
    }

    static func approvedHashes() throws -> [String: String] {
        let file = SceneReferenceFixtures.mediaFixtureDirectory.appending(path: "approved-png-sha256.json")
        return try JSONDecoder().decode([String: String].self, from: Data(contentsOf: file))
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func render() throws -> [(name: String, png: Data)] {
        let text = try SceneReferenceFixtures.slotTextInput()
        let fixture = try JSONDecoder().decode(CharacterFixture.self, from: Data(contentsOf:
            SceneReferenceFixtures.mediaFixtureDirectory.appending(path: "character-styles.json")))
        let characters = [fixture.definition.name: fixture.definition]
        var frames: [(name: String, png: Data)] = []

        for style in SceneReferenceFixtures.styles {
            let reference = try SceneReferenceFixtures.scene(style)
            let placement = try #require(fixture.placements[style])
            // Pixel reference keeps its native pixel knight; the host is removed there.
            let nodes: [SceneNode]
            if style == "pixel" {
                nodes = reference.nodes
            } else {
                let motion = style == "motion"
                    ? [SceneAnimationTrack(prop: "x", keys: [
                        .init(t: 0, value: .number(placement.x)),
                        .init(t: 1, value: .number(0.62)),
                    ], ease: .linear)]
                    : []
                let hero = SceneNode(id: "hero", kind: .character, anim: motion, x: placement.x, y: placement.y,
                                     size: placement.size, ref: placement.ref, pose: placement.pose,
                                     expression: placement.expression)
                nodes = reference.nodes + [hero]
            }
            let scene = SceneV1(style: reference.style, palette: reference.palette,
                                background: reference.background, lowres: reference.lowres,
                                nodes: nodes, camera: reference.camera,
                                effects: reference.effects)
            let shot = Shot(id: UUID(), range: .init(start: 0, end: 101),
                            visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)]))
            let languages: [EditionLanguage] = style == "review" ? [.en, .vi] : [.en]
            for language in languages {
                let prepared = try ShotRenderer.prepare(shot, productName: text.productName.en, assets: [],
                                                        mode: .photoAndNative, language: language,
                                                        lines: text.lines, facts: text.facts,
                                                        characters: characters,
                                                        localizedProductName: text.productName)
                let suffix = style == "review" ? "-\(language.rawValue)" : ""
                let frame = style == "motion" ? try prepared.frame(at: 50) : try prepared.frame(at: 0)
                frames.append(("\(style)\(suffix)", try encodePNG(frame)))
                if style == "motion" {
                    let strip = try strip(prepared, frames: [0, 33, 66, 100])
                    frames.append(("motion-strip", try encodePNG(strip)))
                }
            }
        }
        return frames
    }

    private static func strip(_ prepared: ShotRenderer.Prepared, frames: [Int]) throws -> CGImage {
        let panelWidth = 540, panelHeight = 960
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(data: nil, width: panelWidth * frames.count,
                                             height: panelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: panelWidth * frames.count, height: panelHeight))
        for (column, frameIndex) in frames.enumerated() {
            let image = try prepared.frame(at: frameIndex)
            context.draw(image, in: CGRect(x: column * panelWidth, y: 0,
                                           width: panelWidth, height: panelHeight))
        }
        return try #require(context.makeImage())
    }

    private static func encodePNG(_ image: CGImage) throws -> Data {
        let bytes = NSMutableData()
        let encoder = try #require(CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(encoder, image, nil)
        try #require(CGImageDestinationFinalize(encoder))
        return bytes as Data
    }
}

// Renders the T021 final reference pictures through ShotRenderer and pins the owner-approved bytes.
@Suite("T021 final reference evidence")
struct SceneFinalEvidenceTests {
    @Test("write final reference PNGs through ShotRenderer for owner review")
    func writeFinalReferenceFrames() throws {
        guard let directory = ProcessInfo.processInfo.environment["CAMSTUDIO_T021_FINAL_DIR"] else { return }
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for frame in try SceneFinalFrames.render() {
            try frame.png.write(to: root.appending(path: "\(frame.name).png"), options: .atomic)
        }
    }

    @Test("all six final reference PNGs match owner-approved SHA-256 hashes")
    func finalReferenceGoldenHashes() throws {
        let approved = try SceneFinalFrames.approvedHashes()
        let frames = try SceneFinalFrames.render()
        #expect(Set(frames.map(\.name)) == Set(approved.keys))
        for frame in frames {
            let expected = try #require(approved[frame.name], "missing approved hash for \(frame.name).png")
            let actual = SceneFinalFrames.sha256Hex(frame.png)
            #expect(actual == expected,
                    "Reference \(frame.name).png: rendered SHA-256 \(actual) does not match owner-approved \(expected)")
        }
    }
}
