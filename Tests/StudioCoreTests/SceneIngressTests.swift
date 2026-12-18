import Foundation
import StudioCore
import Testing

private struct StoredScene: Codable {
    let scene: SceneV1
}

private func decodeScene(_ bytes: Data, stored: Bool) throws -> SceneV1 {
    guard stored else { return try SceneV1.decode(bytes) }
    let wrapper = ["scene": String(decoding: bytes, as: UTF8.self)]
    return try JSONDecoder().decode(StoredScene.self, from: JSONEncoder().encode(wrapper)).scene
}

private func sceneJSON(_ node: String, version: String = "1") -> Data {
    Data("{\"version\":\(version),\"style\":\"flat\",\"nodes\":[\(node)]}".utf8)
}

private let rect = ##"{"id":"one","kind":"rect","x":0,"y":0,"w":1,"h":1,"fill":"#FFFFFF"}"##

@Test(arguments: [false, true]) func sceneIngressBoundsRawBytesAndNesting(stored: Bool) throws {
    let valid = sceneJSON(rect)
    let limit = SceneLimits.maxInputBytes
    let padded = valid + Data(repeating: 32, count: limit - valid.count)
    #expect(try decodeScene(padded, stored: stored).nodes.count == 1)
    #expect(throws: SceneDecodeError(reason: .sceneTooLarge, path: "nodes")) {
        try decodeScene(padded + Data([32]), stored: stored)
    }
    let depth = SceneLimits.maxJSONDepth + 1
    let nested = String(repeating: "[", count: depth) + "0" + String(repeating: "]", count: depth)
    let failure = #expect(throws: SceneDecodeError.self) { try decodeScene(Data(nested.utf8), stored: stored) }
    #expect(failure?.reason == .sceneTooLarge)
}

@Test(arguments: [false, true]) func sceneIngressRejectsAmbiguousKeysAndMalformedNumbers(stored: Bool) throws {
    let duplicate = rect.replacingOccurrences(of: #""x":0"#, with: #""x":0,"\u0078":1"#)
    #expect(throws: SceneDecodeError(reason: .unknownKey, path: "nodes[0].x", detail: "duplicate object member")) {
        try decodeScene(sceneJSON(duplicate), stored: stored)
    }
    for number in ["01", "-01", "0.", "0e+", "+0"] {
        let malformed = rect.replacingOccurrences(of: #""x":0"#, with: "\"x\":\(number)")
        let failure = #expect(throws: SceneDecodeError.self) { try decodeScene(sceneJSON(malformed), stored: stored) }
        #expect(failure?.reason == .badNumber && failure?.path == "nodes[0].x")
    }
    let legal = rect.replacingOccurrences(of: #""x":0"#, with: #""x":-0.125E+1"#)
    #expect(try decodeScene(sceneJSON(legal), stored: stored).nodes.first?.x == -1.25)
}

@Test(arguments: [false, true]) func sceneIngressClosesParticlePresetsAndPreservesExactSeeds(stored: Bool) throws {
    func particles(_ preset: String, _ seed: String) -> Data {
        sceneJSON(##"{"id":"p","kind":"particles","x":0,"y":0,"w":1,"h":1,"count":1,"size":0.01,"color":"#FFFFFF","preset":"\##(preset)","seed":\##(seed)}"##)
    }
    let exact = try decodeScene(particles("scatter", "9007199254740993"), stored: stored)
    #expect(exact.nodes.first?.preset == .scatter)
    #expect(exact.nodes.first?.seed == 9_007_199_254_740_993)
    #expect(exact.canonicalBytes != (try decodeScene(particles("scatter", "9007199254740992"), stored: stored)).canonicalBytes)
    let max = try decodeScene(particles("scatter", String(Int.max)), stored: stored)
    #expect(try SceneV1.decode(max.canonicalBytes).nodes.first?.seed == Int.max)
    #expect(throws: SceneDecodeError(reason: .unknownKind, path: "nodes[0].preset")) {
        try decodeScene(particles("unshipped", "42"), stored: stored)
    }
    for seed in ["9223372036854775808", "1.00000000000000001"] {
        #expect(throws: SceneDecodeError(reason: .badNumber, path: "nodes[0].seed", detail: "expected an exact integer seed")) {
            try decodeScene(particles("scatter", seed), stored: stored)
        }
    }
}

@Test func sceneCanonicalBytesNormalizeGridGlyphsAndRoundTripThroughStorage() throws {
    func grid(_ glyph: String) throws -> SceneV1 {
        try SceneV1.decode(sceneJSON(##"{"id":"g","kind":"pixelGrid","x":0,"y":0,"w":1,"rows":["\##(glyph)"],"colors":{"\##(glyph)":"#AA0000","a":"#000000"}}"##))
    }
    let nfc = try grid("é"), nfd = try grid("e\u{0301}")
    #expect(nfc.canonicalBytes == nfd.canonicalBytes)
    #expect(String(decoding: nfd.canonicalBytes, as: UTF8.self).contains(##""colors":{"a":"#000000","é":"#AA0000"}"##))
    let stored = try JSONEncoder().encode(StoredScene(scene: nfd))
    #expect(try JSONDecoder().decode(StoredScene.self, from: stored).scene.canonicalBytes == nfc.canonicalBytes)
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(SceneV1.self, from: nfc.canonicalBytes) }
}
