import CoreGraphics
import CoreImage
import CryptoKit
import Foundation
import StudioCore
@testable import StudioMedia
import Testing

// Quality guard for specs/002-scene-dsl/evidence/perf-audit.md items 1, 6, 7:
// the four reference scenes and the grain effect must keep their recorded pixel bytes.
@Suite("Scene render byte stability (perf audit guard)")
struct SceneRenderByteStabilityTests {
    @Test("every reference scene keeps its recorded pixel bytes",
          arguments: SceneReferenceFixtures.styles)
    func referenceSceneBytesUnchanged(style: String) throws {
        let reference = try SceneReferenceFixtures.scene(style)
        let text = try SceneReferenceFixtures.slotTextInput()
        let input = SceneText.Input(productName: text.productName, lines: text.lines, facts: text.facts)
        let image = try SceneRenderer.render(reference, input: input, language: .en, time: 75.0 / 149.0)
        #expect(try pixelHex(image) == Self.sceneHashes[style])
    }

    @Test("grain effect keeps its recorded pixel bytes, repeats identically and matches software")
    func grainBytesUnchanged() throws {
        let baseScene = SceneV1(style: .flat, nodes: [
            .init(id: "bg", kind: .gradient, x: 0, y: 0, w: 1, h: 1, top: "#101010", bottom: "#F0F0F0"),
        ])
        let effect = SceneEffect(kind: .grain, amount: 0.5)
        let scene = SceneV1(style: .flat, nodes: baseScene.nodes, effects: [effect])
        let first = try SceneRenderer.render(scene)
        let hex = try pixelHex(first)
        #expect(hex == Self.grainHash)
        #expect(try pixelHex(SceneRenderer.render(scene)) == hex)
        let base = try SceneRenderer.render(baseScene)
        let gpu = try SceneEffects.apply([effect], to: base, context: CIContext())
        let software = try SceneEffects.apply([effect], to: base,
                                              context: CIContext(options: [.useSoftwareRenderer: true]))
        #expect(try pixelHex(gpu) == pixelHex(software))
    }

    private static let sceneHashes: [String: String] = [
        "pixel": "f57c0a71013217763588546168cf11880ad0aa4f3ba44a4b42ab6f7bf59a059d",
        "flat": "60b40a23c427cecd22111a94c9253f5d8d315f183cd61f0bca5eb94e318d291f",
        "motion": "bcc20fba7a1837b7728308c9fb06baca5646d47f8e3a1a1129e2a8170886efd5",
        "review": "f5374172175906bf1b61e49035e3e5de18a419dc052f01fbb37a3c697e452b46",
    ]
    private static let grainHash = "e9bc5438a2ab73a58db688ded75d9e78e6abf447b37e3433fd1ba072aa441b80"

    private func pixelHex(_ image: CGImage) throws -> String {
        let data = try #require(image.dataProvider?.data as Data?)
        try #require(image.bitsPerPixel == 32 && image.alphaInfo == .premultipliedLast)
        try #require(image.colorSpace?.name == CGColorSpace.sRGB)
        let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return hex
    }
}
