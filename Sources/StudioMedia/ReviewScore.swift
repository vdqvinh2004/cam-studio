import AVFAudio
import Foundation
import StudioCore

/// Deliberately limited MIDI: one tempo, at most four melodic GM instruments, notes only.
public struct ReviewScore: Sendable {
    public static let ticksPerBeat = 480
    static let maximumMIDIBytes = 8192
    public enum Issue: Error, Equatable, Sendable { case invalidScore, samplerFailed }

    public struct Note: Sendable {
        public let startTick: Int
        public let endTick: Int
        public let pitch: Int
        public let velocity: Int

        public init(startTick: Int, endTick: Int, pitch: Int, velocity: Int) {
            self.startTick = startTick; self.endTick = endTick; self.pitch = pitch; self.velocity = velocity
        }
    }

    public struct Track: Sendable {
        public let program: Int
        public let notes: [Note]

        public init(program: Int, notes: [Note]) { self.program = program; self.notes = notes }
    }

    public let tempo: Int
    public let tracks: [Track]

    public init(tempo: Int, tracks: [Track]) { self.tempo = tempo; self.tracks = tracks }

    private struct Event {
        let tick: Int
        let channel: Int
        let pitch: UInt8
        let velocity: UInt8
    }

    private var beatMicroseconds: Int { (60_000_000 + tempo / 2) / tempo }

    private func events() throws -> [Event] {
        guard (40...240).contains(tempo), (1...4).contains(tracks.count),
              tracks.allSatisfy({ (0...127).contains($0.program) && (1...255).contains($0.notes.count) }),
              tracks.reduce(0, { $0 + $1.notes.count * 2 + 1 }) <= 512 else { throw Issue.invalidScore }
        let maxTick = 30_000_000 * Self.ticksPerBeat / beatMicroseconds
        var result: [Event] = []
        for (channel, track) in tracks.enumerated() {
            for note in track.notes {
                guard note.startTick >= 0, note.endTick > note.startTick, note.endTick <= maxTick,
                      (0...127).contains(note.pitch), (1...127).contains(note.velocity) else { throw Issue.invalidScore }
                result.append(.init(tick: note.startTick, channel: channel, pitch: UInt8(note.pitch), velocity: UInt8(note.velocity)))
                result.append(.init(tick: note.endTick, channel: channel, pitch: UInt8(note.pitch), velocity: 0))
            }
        }
        result.sort { a, b in
            (a.tick, a.velocity != 0 ? 1 : 0, a.channel, a.pitch) < (b.tick, b.velocity != 0 ? 1 : 0, b.channel, b.pitch)
        }
        var active: Set<Int> = []
        for event in result {
            let key = event.channel * 128 + Int(event.pitch)
            if event.velocity == 0 {
                guard active.remove(key) != nil else { throw Issue.invalidScore }
            } else {
                guard active.insert(key).inserted, active.count <= 16 else { throw Issue.invalidScore }
            }
        }
        return result
    }

    public func midi() throws -> MediaAdmission.Admitted {
        let bytes = try midiBytes()
        let asset = Asset(digest: Asset.sha256(of: bytes), kind: .score, format: .mid,
                          provenance: .init(origin: .rendered(engine: "CamStudio MIDI", revision: "1"),
                                            source: "Bounded GM score", rights: "Original note arrangement"), exportUse: .cleared)
        return try MediaAdmission.admit(asset, bytes: bytes)
    }

    private func midiBytes() throws -> Data {
        let events = try events()
        var bytes = Data([0x4d, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 1, 0, UInt8(tracks.count + 1), 1, 224])
        func addTrack(_ contents: [UInt8]) {
            bytes.append(contentsOf: [0x4d, 0x54, 0x72, 0x6b, 0, 0, UInt8((contents.count + 4) >> 8), UInt8(truncatingIfNeeded: contents.count + 4)])
            bytes.append(contentsOf: contents)
            bytes.append(contentsOf: [0, 0xff, 0x2f, 0])
        }
        addTrack([0, 0xff, 0x51, 3, UInt8(beatMicroseconds >> 16), UInt8(truncatingIfNeeded: beatMicroseconds >> 8),
                  UInt8(truncatingIfNeeded: beatMicroseconds)])
        for (channel, track) in tracks.enumerated() {
            var body = [0, 0xc0 | UInt8(channel), UInt8(track.program)]
            var previous = 0
            for e in events where e.channel == channel {
                var delta = e.tick - previous
                var variable = [UInt8(delta & 127)]
                delta >>= 7
                while delta > 0 {
                    variable.append(UInt8(delta & 127) | 128)
                    delta >>= 7
                }
                body.append(contentsOf: variable.reversed())
                body.append(contentsOf: [(e.velocity == 0 ? 0x80 : 0x90) | UInt8(channel), e.pitch, e.velocity])
                previous = e.tick
            }
            addTrack(body)
        }
        return bytes
    }

    /// Admit the exact MIDI subset emitted above, without sysex, external references or opaque events.
    static func decodeMIDI(_ bytes: Data) throws -> ReviewScore {
        guard (14...maximumMIDIBytes).contains(bytes.count) else { throw Issue.invalidScore }
        var stream = Reader(bytes)
        guard try stream.take(11).elementsEqual([0x4d, 0x54, 0x68, 0x64, 0, 0, 0, 6, 0, 1, 0]) else { throw Issue.invalidScore }
        let count = Int(try stream.byte())
        guard (2...5).contains(count), try stream.take(2).elementsEqual([1, 224]) else { throw Issue.invalidScore }
        var tempoTrack = try stream.track()
        guard try tempoTrack.take(4).elementsEqual([0, 0xff, 0x51, 3]) else { throw Issue.invalidScore }
        let microseconds = try tempoTrack.take(3).reduce(0) { $0 * 256 + Int($1) }
        guard (250_000...1_500_000).contains(microseconds) else { throw Issue.invalidScore }
        let tempo = Int((60_000_000.0 / Double(microseconds)).rounded())
        var tracks: [Track] = []
        for channel in 0..<(count - 1) {
            var track = try stream.track()
            guard try track.byte() == 0, try track.byte() == 0xc0 | UInt8(channel) else { throw Issue.invalidScore }
            let program = Int(try track.byte())
            var active: [UInt8: (start: Int, velocity: Int)] = [:]
            var notes: [Note] = []
            var tick = 0
            var events = 0
            while true {
                let delta = try track.delta()
                let status = try track.byte()
                if status == 0xff { break }
                events += 1
                guard events <= 512 else { throw Issue.invalidScore }
                tick += delta
                let pitch = try track.byte(), velocity = try track.byte()
                guard pitch < 128 else { throw Issue.invalidScore }
                if status == 0x90 | UInt8(channel), (1...127).contains(velocity), active[pitch] == nil {
                    active[pitch] = (tick, Int(velocity))
                } else if status == 0x80 | UInt8(channel), velocity == 0, let start = active.removeValue(forKey: pitch) {
                    notes.append(.init(startTick: start.start, endTick: tick, pitch: Int(pitch), velocity: start.velocity))
                } else { throw Issue.invalidScore }
            }
            guard active.isEmpty else { throw Issue.invalidScore }
            tracks.append(.init(program: program, notes: notes))
        }
        let score = ReviewScore(tempo: tempo, tracks: tracks)
        guard try score.midiBytes() == bytes else { throw Issue.invalidScore }
        return score
    }

    private struct Reader {
        let data: Data
        var offset: Data.Index

        init(_ data: Data) { self.data = data; offset = data.startIndex }

        mutating func take(_ size: Int) throws -> Data {
            guard size <= data.endIndex - offset else { throw Issue.invalidScore }
            defer { offset += size }
            return data[offset..<(offset + size)]
        }

        mutating func byte() throws -> UInt8 {
            guard offset < data.endIndex else { throw Issue.invalidScore }
            defer { offset += 1 }
            return data[offset]
        }

        mutating func track() throws -> Reader {
            guard try take(4).elementsEqual([0x4d, 0x54, 0x72, 0x6b]) else { throw Issue.invalidScore }
            let size = try take(4).reduce(0) { $0 * 256 + Int($1) }
            return try Reader(take(size))
        }

        mutating func delta() throws -> Int {
            let high = try byte()
            guard high > 127 else { return Int(high) }
            let low = try byte()
            guard low < 128 else {
                let last = try byte()
                guard last < 128 else { throw Issue.invalidScore }
                return Int(high & 127) * 16_384 + Int(low & 127) * 128 + Int(last)
            }
            return Int(high & 127) * 128 + Int(low)
        }
    }

    public static func render(_ midi: MediaAdmission.Admitted, bank: MusicPack.Installed) throws -> MediaAdmission.Admitted {
        try midi.requireExportRights()
        guard midi.asset.kind == .score else { throw Issue.invalidScore }
        let score = try decodeMIDI(midi.bytes)
        return try bank.withVerifiedFile(programs: score.tracks.map(\.program)) { url in
            try ReviewAudio.encode(score.renderPCM(soundBank: url), kind: .music, source: "FluidR3 GM 3.1 / \(bank.digest)")
        }
    }

    func renderPCM(soundBank: URL) throws -> [Float] {
        let events = try events()
        let engine = AVAudioEngine()
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(ReviewAudio.sampleRate), channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096) else { throw Issue.samplerFailed }
        let samplers = try tracks.map { track in
            try Task.checkCancellation()
            let sampler = AVAudioUnitSampler()
            engine.attach(sampler)
            try engine.connectNode(sampler, to: engine.mainMixerNode, format: format)
            try sampler.loadSoundBankInstrument(at: soundBank, program: UInt8(track.program),
                                                bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB),
                                                bankLSB: UInt8(kAUSampler_DefaultBankLSB))
            return sampler
        }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()
        defer { engine.stop() }
        func sample(_ event: Event) -> Int {
            event.tick * beatMicroseconds * ReviewAudio.sampleRate / (1_000_000 * Self.ticksPerBeat)
        }
        var pcm: [Float] = []
        pcm.reserveCapacity(ReviewAudio.sampleCount * 2)
        var cursor = 0
        var blocked = 0
        while pcm.count / 2 < ReviewAudio.sampleCount {
            try Task.checkCancellation()
            let current = pcm.count / 2
            while cursor < events.count && sample(events[cursor]) <= current {
                let e = events[cursor]
                if e.velocity == 0 { samplers[e.channel].stopNote(e.pitch, onChannel: 0) }
                else { samplers[e.channel].startNote(e.pitch, withVelocity: e.velocity, onChannel: 0) }
                cursor += 1
            }
            let until = cursor < events.count ? sample(events[cursor]) : ReviewAudio.sampleCount
            let frames = min(4096, until - current, ReviewAudio.sampleCount - current)
            if try engine.renderOffline(AVAudioFrameCount(frames), to: buffer) != .success {
                blocked += 1
                guard blocked < 4 else { throw Issue.samplerFailed }
                continue
            }
            blocked = 0
            guard let data = buffer.floatChannelData, buffer.frameLength == frames else { throw Issue.samplerFailed }
            for i in 0..<frames { pcm.append(data[0][i]); pcm.append(data[1][i]) }
        }
        guard pcm.contains(where: { abs($0) > 0.00001 }) else { throw Issue.samplerFailed }
        return pcm
    }
}
