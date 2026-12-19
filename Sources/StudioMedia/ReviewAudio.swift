import AudioToolbox
import AVFAudio
import Darwin
import Foundation
import StudioCore
import StudioLoudness

public enum ReviewAudio {
    public static let sampleRate = AudioSampleRange.sampleRate
    public static let sampleCount = Episode.durationSeconds * sampleRate
    private static let channels = 2
    private static let targetLUFS = -23.0
    private static let workingCeiling = -2.0

    public enum Issue: Error, Equatable, Sendable {
        case missingNarration, wrongAsset, timingConflict, invalidAudio, loudnessOutOfRange
    }

    public struct EffectCue: Sendable {
        public let asset: MediaAdmission.Admitted
        public let startSample: Int
        public let gain: Float

        public init(asset: MediaAdmission.Admitted, startSample: Int, gain: Float) {
            self.asset = asset
            self.startSample = startSample
            self.gain = gain
        }
    }

    public struct Loudness: Equatable, Sendable {
        public let integratedLUFS: Double
        public let truePeakDBTP: Double

        public var meetsDeliveryTarget: Bool {
            abs(integratedLUFS - targetLUFS) <= 0.5 && truePeakDBTP <= -1
        }
    }

    public struct Mix: Sendable {
        public let asset: MediaAdmission.Admitted
        public let captions: [CaptionCue]
        public let loudness: Loudness
    }

    public static func captions(for script: [ScriptLine], measuredRanges: [UUID: AudioSampleRange]) throws -> [CaptionCue] {
        guard script.count == measuredRanges.count else { throw Issue.timingConflict }
        let cues = try script.map { line in
            guard let range = measuredRanges[line.id] else { throw Issue.timingConflict }
            return CaptionCue(lineID: line.id, text: line.text, range: range)
        }
        try validateCaptions(cues, script: script)
        return cues
    }

    static func validateCaptions(_ cues: [CaptionCue], script: [ScriptLine]) throws {
        guard (1...64).contains(script.count), Set(script.map(\.id)).count == script.count,
              cues.count == script.count else { throw Issue.timingConflict }
        var previousEnd = 0
        for (cue, line) in zip(cues, script) {
            guard cue.lineID == line.id, cue.text.utf8.elementsEqual(line.text.utf8),
                  !cue.text.isEmpty, cue.text.utf8.count <= 1024, !cue.text.contains(where: \.isNewline),
                  !cue.text.utf8.contains(0), cue.range.start >= previousEnd, cue.range.end <= sampleCount,
                  cue.range.endMilliseconds > cue.range.startMilliseconds else { throw Issue.timingConflict }
            previousEnd = cue.range.end
        }
    }

    static func requireVoice(_ asset: MediaAdmission.Admitted, for edition: CutEdition) throws {
        guard let voice = edition.voice else { throw Issue.missingNarration }
        try asset.requireExportRights()
        guard asset.asset.kind == .narration, voice.assetDigest == asset.asset.digest else { throw Issue.wrongAsset }
        switch voice {
        case .recording:
            guard asset.asset.provenance.origin == .userImport else { throw Issue.wrongAsset }
        case let .preset(preset, _):
            guard asset.asset.provenance.origin == .preset(engine: preset.engine, modelRevision: preset.modelRevision,
                                                           preset: preset.preset) else { throw Issue.wrongAsset }
        }
    }

    /// Resolve canonical Core cues through the verified catalog, validating closed tags, fixed gains,
    /// canonical order, cut bounds and clip fit before any mixing.
    public static func effectCues(_ cues: [SoundEffectCue], catalog: SoundEffectCatalog) throws -> [EffectCue] {
        guard cues.count <= EpisodeAudio.maxCues else { throw Issue.timingConflict }
        let order = Dictionary(uniqueKeysWithValues: SoundEffectTag.allCases.enumerated().map { ($1, $0) })
        var previous: (start: Int, rank: Int)?
        var digestByTag: [SoundEffectTag: String] = [:]
        var resolved: [EffectCue] = []
        resolved.reserveCapacity(cues.count)
        for cue in cues {
            guard let entry = catalog.entry(for: cue.tag), cue.assetDigest == entry.asset.asset.digest else {
                throw Issue.wrongAsset
            }
            guard cue.gain.isFinite, abs(cue.gain - SoundEffectPlanner.gain(for: cue.tag)) <= 1e-9,
                  cue.startSample >= 0, cue.startSample < sampleCount,
                  entry.frames > 0, cue.startSample + entry.frames <= sampleCount else {
                throw Issue.timingConflict
            }
            let rank = order[cue.tag] ?? 0
            if let previous, cue.startSample < previous.start
                || (cue.startSample == previous.start && rank < previous.rank) {
                throw Issue.timingConflict
            }
            previous = (cue.startSample, rank)
            if let existing = digestByTag[cue.tag], existing != cue.assetDigest { throw Issue.wrongAsset }
            digestByTag[cue.tag] = cue.assetDigest
            resolved.append(EffectCue(asset: entry.asset, startSample: cue.startSample, gain: Float(cue.gain)))
        }
        return resolved
    }

    public static func mix(edition: CutEdition, narration: MediaAdmission.Admitted,
                           music: MediaAdmission.Admitted?, effects: [SoundEffectCue],
                           catalog: SoundEffectCatalog) throws -> Mix {
        try mix(edition: edition, narration: narration, music: music,
                effects: try effectCues(effects, catalog: catalog))
    }

    public static func mix(edition: CutEdition, narration: MediaAdmission.Admitted,
                           music: MediaAdmission.Admitted?, effects: [EffectCue] = []) throws -> Mix {
        try requireVoice(narration, for: edition)
        try validateCaptions(edition.captions, script: edition.script)
        guard effects.count <= 32 else { throw Issue.timingConflict }
        let voice = try decode(narration)
        guard let last = edition.captions.last, last.range.end <= voice.count / channels else { throw Issue.timingConflict }
        let bed: [Float]
        if let music {
            guard music.asset.kind == .music else { throw Issue.wrongAsset }
            bed = try decode(music)
        } else {
            bed = []
        }
        var combined = [Float](repeating: 0, count: sampleCount * channels)
        var cueIndex = 0
        var attenuation: Float = 1
        for frame in 0..<sampleCount {
            if frame.isMultiple(of: 4096) { try Task.checkCancellation() }
            while cueIndex < edition.captions.count && frame >= edition.captions[cueIndex].range.end { cueIndex += 1 }
            let speech = cueIndex < edition.captions.count && frame >= edition.captions[cueIndex].range.start - 960
            let desired: Float = speech ? 0.18 : 1
            attenuation += (desired - attenuation) * (speech ? 0.004 : 0.00025)
            let i = frame * channels
            for channel in 0..<channels {
                let j = i + channel
                combined[j] = (j < voice.count ? voice[j] : 0) + (j < bed.count ? bed[j] * 0.34 * attenuation : 0)
            }
        }
        for cue in effects {
            try Task.checkCancellation()
            guard cue.asset.asset.kind == .effect else { throw Issue.wrongAsset }
            guard (0...1).contains(cue.gain), (0..<sampleCount).contains(cue.startSample) else { throw Issue.timingConflict }
            let hit = try decode(cue.asset)
            guard hit.count <= (sampleCount - cue.startSample) * channels else { throw Issue.timingConflict }
            let offset = cue.startSample * channels
            for i in hit.indices { combined[offset + i] += hit[i] * cue.gain }
        }
        let initial = try measure(combined)
        let gain = Float(pow(10, (targetLUFS - initial.integratedLUFS) / 20))
        let ceiling = Float(pow(10, workingCeiling / 20))
        guard gain.isFinite, initial.integratedLUFS.isFinite else { throw Issue.loudnessOutOfRange }
        if initial.truePeakDBTP + 20 * log10(Double(gain)) <= workingCeiling {
            for i in combined.indices { combined[i] *= gain }
        } else {
            // Shared gain preserves stereo balance; release avoids pumping on successive peaks.
            var limiter: Float = 1
            for frame in 0..<sampleCount {
                let i = frame * channels
                let peak = max(abs(combined[i]), abs(combined[i + 1])) * gain
                limiter = min(1, limiter + 0.0005, peak > ceiling ? ceiling / peak : 1)
                combined[i] *= gain * limiter
                combined[i + 1] *= gain * limiter
            }
        }
        var final = try measure(combined)
        let trim = min(targetLUFS - final.integratedLUFS, workingCeiling - final.truePeakDBTP)
        if abs(trim) > 0.02 && trim.isFinite {
            let scalar = Float(pow(10, trim / 20))
            for i in combined.indices { combined[i] *= scalar }
            final = try measure(combined)
        }
        guard final.meetsDeliveryTarget else { throw Issue.loudnessOutOfRange }
        let asset = try encode(combined, kind: .mix, source: "Cleared CamStudio review stems")
        return Mix(asset: asset, captions: edition.captions, loudness: final)
    }

    public static func decode(_ audio: MediaAdmission.Admitted) throws -> [Float] {
        try audio.requireExportRights()
        guard [.narration, .music, .effect, .mix].contains(audio.asset.kind) else { throw Issue.wrongAsset }
        return try MediaAdmission.withStagedBytes(audio.bytes, format: audio.asset.format, perform: decodeFile)
    }

    /// Also used to independently measure the delivered AAC track, not just the pre-encode mix.
    static func decodeFile(_ url: URL) throws -> [Float] {
        var reader: ExtAudioFileRef?
        guard ExtAudioFileOpenURL(url as CFURL, &reader) == noErr, let reader else { throw Issue.invalidAudio }
        defer { ExtAudioFileDispose(reader) }
        var format = AudioStreamBasicDescription(mSampleRate: Double(sampleRate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1,
            mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        guard ExtAudioFileSetProperty(reader, kExtAudioFileProperty_ClientDataFormat,
                                      UInt32(MemoryLayout.size(ofValue: format)), &format) == noErr else { throw Issue.invalidAudio }
        var result: [Float] = []
        var chunk = [Float](repeating: 0, count: 8192)
        while true {
            try Task.checkCancellation()
            var frames: UInt32 = 4096
            let status = chunk.withUnsafeMutableBytes { bytes in
                var buffer = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress))
                return ExtAudioFileRead(reader, &frames, &buffer)
            }
            guard status == noErr, result.count + Int(frames) * channels <= (sampleCount + 1600) * channels else {
                throw Issue.invalidAudio
            }
            if frames == 0 { break }
            result.append(contentsOf: chunk.prefix(Int(frames) * channels))
        }
        guard !result.isEmpty, result.allSatisfy(\.isFinite) else { throw Issue.invalidAudio }
        return result
    }

    public static func measure(_ samples: [Float]) throws -> Loudness {
        var loudness = 0.0, peak = 0.0
        guard !samples.isEmpty, samples.count.isMultiple(of: channels), samples.count <= (sampleCount + 1600) * channels,
              samples.allSatisfy(\.isFinite), studio_loudness_stereo_48k(samples, samples.count / channels, &loudness, &peak) == 0 else {
            throw Issue.invalidAudio
        }
        return Loudness(integratedLUFS: loudness, truePeakDBTP: 20 * log10(peak))
    }

    static func encode(_ samples: [Float], kind: Asset.Kind, source: String) throws -> MediaAdmission.Admitted {
        // Feature 001 runs on little-endian arm64; WAV float PCM keeps measured samples unchanged.
        guard !samples.isEmpty, samples.count.isMultiple(of: channels), samples.count <= sampleCount * channels,
              samples.allSatisfy(\.isFinite) else { throw Issue.invalidAudio }
        let size = UInt32(samples.count * MemoryLayout<Float>.size)
        var bytes = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { bytes.append(contentsOf: $0) }
        }
        append(size + 36)
        bytes.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16)); append(UInt16(3)); append(UInt16(channels)); append(UInt32(sampleRate))
        append(UInt32(sampleRate * 8)); append(UInt16(8)); append(UInt16(32))
        bytes.append(contentsOf: "data".utf8)
        append(size)
        samples.withUnsafeBytes { bytes.append(contentsOf: $0) }
        let record = Asset(digest: Asset.sha256(of: bytes), kind: kind, format: .wav,
                           provenance: .init(origin: .rendered(engine: "CamStudio Audio", revision: "1"),
                                             source: source, rights: "Derived from cleared inputs"), exportUse: .cleared)
        return try MediaAdmission.admit(record, bytes: bytes)
    }
}
