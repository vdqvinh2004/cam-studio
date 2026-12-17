import Foundation

// A test-owned sinusoidal PCM sample, one SoundFont 2.01 preset, and no third-party sample data.
func syntheticSoundFont() -> Data {
    func le<T: FixedWidthInteger>(_ n: T) -> Data {
        var value = n.littleEndian
        return withUnsafeBytes(of: &value) { Data($0) }
    }
    func name(_ name: String) -> Data {
        let bytes = Data(name.utf8)
        return bytes + Data(repeating: 0, count: 20 - bytes.count)
    }
    func chunk(_ tag: String, _ body: Data) -> Data {
        Data(tag.utf8) + le(UInt32(body.count)) + body + Data(repeating: 0, count: body.count % 2)
    }
    func preset(_ label: String, _ bag: UInt16) -> Data {
        name(label) + le(UInt16(0)) + le(UInt16(0)) + le(bag) + Data(repeating: 0, count: 12)
    }
    let info = Data("INFO".utf8) + chunk("ifil", le(UInt16(2)) + le(UInt16(1)))
        + chunk("isng", Data("EMU8000\0".utf8)) + chunk("INAM", Data("Synthetic sine\0".utf8))
    let sampleFrames = 12_000
    var samples = Data()
    for i in 0..<sampleFrames {
        let envelope = min(1, Double(i) / 128, Double(sampleFrames - i) / 128)
        samples.append(le(Int16(12_000 * envelope * sin(2 * .pi * 261.6256 * Double(i) / 22_050))))
    }
    samples.append(Data(repeating: 0, count: 92))
    let sampleData = Data("sdta".utf8) + chunk("smpl", samples)
    var header = name("Fixture tone") + le(UInt32(0)) + le(UInt32(sampleFrames))
    header += le(UInt32(32)) + le(UInt32(sampleFrames - 32)) + le(UInt32(22_050))
    header += Data([60, 0]) + le(UInt16(0)) + le(UInt16(1))
    let modulator = Data(repeating: 0, count: 10)
    let bags = Data([0, 0, 0, 0, 1, 0, 0, 0])
    var hydra = Data("pdta".utf8)
    hydra += chunk("phdr", preset("Sine", 0) + preset("EOP", 1))
    hydra += chunk("pbag", bags) + chunk("pmod", modulator) + chunk("pgen", Data([41, 0, 0, 0, 0, 0, 0, 0]))
    hydra += chunk("inst", name("Fixture instrument") + le(UInt16(0)) + name("EOI") + le(UInt16(1)))
    hydra += chunk("ibag", bags) + chunk("imod", modulator) + chunk("igen", Data([53, 0, 0, 0, 0, 0, 0, 0]))
    hydra += chunk("shdr", header + name("EOS") + Data(repeating: 0, count: 26))
    return chunk("RIFF", Data("sfbk".utf8) + chunk("LIST", info) + chunk("LIST", sampleData) + chunk("LIST", hydra))
}
