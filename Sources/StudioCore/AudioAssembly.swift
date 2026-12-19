import Foundation

public enum SoundEffectTag: String, Codable, CaseIterable, Sendable {
    case transition, productIntro, claim, closing
}

public struct SoundEffectCue: Codable, Equatable, Sendable {
    public let assetDigest: String
    public let startSample: Int
    public let gain: Double
    public let tag: SoundEffectTag

    public init(assetDigest: String, startSample: Int, gain: Double, tag: SoundEffectTag) {
        self.assetDigest = assetDigest
        self.startSample = startSample
        self.gain = gain
        self.tag = tag
    }
}

public struct EpisodeAudio: Codable, Equatable, Sendable {
    public static let maxCues = 32
    public static let cutSampleCount = Episode.durationSeconds * AudioSampleRange.sampleRate

    public let scoreAssetDigest: String?
    public let musicAssetDigest: String?
    public let soundEffectsEnabled: Bool
    public let effectCues: [SoundEffectCue]

    public init(scoreAssetDigest: String? = nil, musicAssetDigest: String? = nil,
                soundEffectsEnabled: Bool = false, effectCues: [SoundEffectCue] = []) {
        self.scoreAssetDigest = scoreAssetDigest
        self.musicAssetDigest = musicAssetDigest
        self.soundEffectsEnabled = soundEffectsEnabled
        self.effectCues = effectCues
    }
}

extension EpisodeAudio {
    func validate(assets: [String: Asset], path: String) throws(CutPlanViolation) {
        let hasScore = scoreAssetDigest != nil
        let hasMusic = musicAssetDigest != nil
        guard hasScore == hasMusic else {
            if hasScore {
                throw .init(.invalidMusic, path + ".musicAssetDigest", "score and music digests must be present together")
            }
            throw .init(.invalidScore, path + ".scoreAssetDigest", "score and music digests must be present together")
        }
        if let scoreDigest = scoreAssetDigest, let musicDigest = musicAssetDigest {
            guard let score = assets[scoreDigest], score.digest == scoreDigest, score.kind == .score,
                  score.format == .mid, score.isExportable, Self.isAllowedScoreOrigin(score.provenance.origin) else {
                throw .init(.invalidScore, path + ".scoreAssetDigest", "expected an exportable canonical MIDI score")
            }
            guard let music = assets[musicDigest], music.digest == musicDigest, music.kind == .music,
                  music.format == .wav, music.isExportable, Self.isAllowedMusicOrigin(music.provenance.origin) else {
                throw .init(.invalidMusic, path + ".musicAssetDigest", "expected an exportable rendered music asset")
            }
        }
        if soundEffectsEnabled {
            guard !effectCues.isEmpty, effectCues.count <= Self.maxCues else {
                throw .init(.invalidEffects, path + ".effectCues", "enabled effects require 1–32 cue entries")
            }
        } else {
            guard effectCues.isEmpty else {
                throw .init(.invalidEffects, path + ".effectCues", "disabled effects must have no cue entries")
            }
        }
        var previous: (start: Int, tag: Int)?
        var digestByTag: [SoundEffectTag: String] = [:]
        let tagOrder = Dictionary(uniqueKeysWithValues: SoundEffectTag.allCases.enumerated().map { ($1, $0) })
        for (index, cue) in effectCues.enumerated() {
            let cuePath = "\(path).effectCues[\(index)]"
            guard let asset = assets[cue.assetDigest], asset.digest == cue.assetDigest, asset.kind == .effect,
                  asset.format == .wav || asset.format == .aiff, asset.isExportable else {
                throw .init(.invalidEffects, cuePath + ".assetDigest", "expected an exportable cleared effect asset")
            }
            guard cue.startSample >= 0, cue.startSample < Self.cutSampleCount else {
                throw .init(.invalidEffects, cuePath + ".startSample", "start sample must be inside the 30 s cut")
            }
            guard cue.gain.isFinite, (0...1).contains(cue.gain) else {
                throw .init(.invalidEffects, cuePath + ".gain", "gain must be finite in 0...1")
            }
            if let digest = digestByTag[cue.tag] {
                guard digest == cue.assetDigest else {
                    throw .init(.invalidEffects, cuePath + ".tag", "each tag maps to one asset digest in v1")
                }
            } else {
                digestByTag[cue.tag] = cue.assetDigest
            }
            let order = tagOrder[cue.tag] ?? 0
            if let previous, cue.startSample < previous.start || (cue.startSample == previous.start && order < previous.tag) {
                throw .init(.invalidEffects, cuePath, "cues must be in canonical start/tag order")
            }
            previous = (cue.startSample, order)
        }
    }

    private static func isAllowedScoreOrigin(_ origin: Asset.Provenance.Origin) -> Bool {
        switch origin {
        case .rendered, .generated: true
        default: false
        }
    }

    private static func isAllowedMusicOrigin(_ origin: Asset.Provenance.Origin) -> Bool {
        switch origin {
        case .rendered, .pack: true
        default: false
        }
    }
}
