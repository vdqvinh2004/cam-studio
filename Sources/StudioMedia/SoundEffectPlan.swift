import Foundation
import StudioCore

/// Verified owner-approved cleared SFX catalog (004 FR-008). Manifest and every clip are checked
/// against exact bytes/SHA-256 before any entry can become an admitted `.effect` asset.
public struct SoundEffectCatalog: Sendable {
    public static let maximumClipFrames = 3 * ReviewAudio.sampleRate

    public enum Issue: Error, Equatable, Sendable {
        case missingManifest, invalidManifest, tampered, invalidClip
    }

    public struct Entry: Sendable {
        public let id: String
        public let tag: SoundEffectTag
        public let asset: MediaAdmission.Admitted
        public let frames: Int
        public let licence: String
        public let source: String
        public let provenance: String
    }

    public let entries: [Entry]
    private let entriesByTag: [SoundEffectTag: Entry]

    public var assets: [MediaAdmission.Admitted] { entries.map(\.asset) }

    public func entry(for tag: SoundEffectTag) -> Entry? { entriesByTag[tag] }
    public func asset(for tag: SoundEffectTag) -> MediaAdmission.Admitted? { entriesByTag[tag]?.asset }

    public init(directory: URL) throws {
        guard directory.isFileURL else { throw Issue.invalidManifest }
        let manifestURL = directory.appending(path: "manifest.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { throw Issue.missingManifest }
        let data: Data
        do {
            data = try MediaAdmission.readRegularFile(manifestURL, byteLimit: 64 * 1024)
        } catch {
            throw Issue.invalidManifest
        }
        let manifest: Manifest
        do {
            manifest = try JSONDecoder().decode(Manifest.self, from: data)
        } catch {
            throw Issue.invalidManifest
        }
        guard manifest.version == 1, manifest.entries.count == SoundEffectTag.allCases.count else {
            throw Issue.invalidManifest
        }
        var ids: Set<String> = [], files: Set<String> = [], tags: [SoundEffectTag: RawEntry] = [:]
        for entry in manifest.entries {
            guard entry.isValid, ids.insert(entry.id).inserted, files.insert(entry.file).inserted,
                  let tag = SoundEffectTag(rawValue: entry.tag), tags.updateValue(entry, forKey: tag) == nil else {
                throw Issue.invalidManifest
            }
        }
        guard Set(tags.keys) == Set(SoundEffectTag.allCases) else { throw Issue.invalidManifest }

        let contents: Set<String>
        do {
            contents = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path))
        } catch {
            throw Issue.invalidManifest
        }
        let expected = files.union(["manifest.json", "PROVENANCE.md"])
        guard contents == expected else { throw Issue.tampered }

        var verified: [Entry] = []
        verified.reserveCapacity(SoundEffectTag.allCases.count)
        for tag in SoundEffectTag.allCases {
            let raw = tags[tag]!
            let url = directory.appending(path: raw.file)
            let bytes: Data
            do {
                bytes = try MediaAdmission.readRegularFile(url, byteLimit: raw.bytes)
            } catch {
                throw Issue.tampered
            }
            guard bytes.count == raw.bytes, Asset.sha256(of: bytes) == raw.sha256 else { throw Issue.tampered }
            let provenance = Asset.Provenance(
                origin: .rendered(engine: "CamStudio SFX Catalog", revision: "1"),
                source: raw.source, rights: raw.licence, attribution: raw.provenance)
            let admitted: MediaAdmission.Admitted
            do {
                admitted = try MediaAdmission.importFile(url, kind: .effect, provenance: provenance,
                                                         exportUse: .cleared, byteLimit: raw.bytes)
            } catch {
                throw Issue.invalidClip
            }
            guard admitted.bytes == bytes, admitted.asset.digest == raw.sha256, admitted.asset.isExportable else {
                throw Issue.tampered
            }
            let decoded: [Float]
            do {
                decoded = try ReviewAudio.decode(admitted)
            } catch {
                throw Issue.invalidClip
            }
            let frames = decoded.count / 2
            guard decoded.count.isMultiple(of: 2), frames > 0, frames <= Self.maximumClipFrames,
                  decoded.allSatisfy(\.isFinite) else { throw Issue.invalidClip }
            verified.append(Entry(id: raw.id, tag: tag, asset: admitted, frames: frames,
                                  licence: raw.licence, source: raw.source, provenance: raw.provenance))
        }
        entries = verified
        entriesByTag = Dictionary(uniqueKeysWithValues: verified.map { ($0.tag, $0) })
    }
}

private struct AnyCodingKey: CodingKey {
    var stringValue: String
    var intValue: Int?
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) {
        self.intValue = intValue
        self.stringValue = String(intValue)
    }
}

private struct Manifest: Decodable {
    let version: Int
    let fixtureOnly: Bool?
    let entries: [RawEntry]

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        let keys = Set(container.allKeys.map(\.stringValue))
        guard keys.isSubset(of: ["version", "entries", "fixtureOnly"]),
              keys.contains("version"), keys.contains("entries") else {
            throw SoundEffectCatalog.Issue.invalidManifest
        }
        version = try container.decode(Int.self, forKey: AnyCodingKey(stringValue: "version"))
        fixtureOnly = try container.decodeIfPresent(Bool.self, forKey: AnyCodingKey(stringValue: "fixtureOnly"))
        entries = try container.decode([RawEntry].self, forKey: AnyCodingKey(stringValue: "entries"))
    }
}

private struct RawEntry: Decodable {
    let id: String
    let tag: String
    let file: String
    let bytes: Int
    let sha256: String
    let licence: String
    let source: String
    let provenance: String

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyCodingKey.self)
        let keys = Set(container.allKeys.map(\.stringValue))
        let allowed: Set<String> = ["id", "tag", "file", "bytes", "sha256", "licence", "source", "provenance"]
        guard keys == allowed else { throw SoundEffectCatalog.Issue.invalidManifest }
        func string(_ key: String) throws -> String {
            try container.decode(String.self, forKey: AnyCodingKey(stringValue: key))
        }
        id = try string("id")
        tag = try string("tag")
        file = try string("file")
        bytes = try container.decode(Int.self, forKey: AnyCodingKey(stringValue: "bytes"))
        sha256 = try string("sha256")
        licence = try string("licence")
        source = try string("source")
        provenance = try string("provenance")
    }

    var isValid: Bool {
        func nonEmpty(_ value: String) -> Bool {
            !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let plainFile = nonEmpty(file) && file != "." && file != ".." && file != "manifest.json" && file != "PROVENANCE.md"
            && !file.contains("/") && !file.contains("\\") && !file.utf8.contains(0)
        let digest = sha256.utf8.count == 64 && sha256.utf8.allSatisfy {
            (48...57).contains($0) || (97...102).contains($0)
        }
        return nonEmpty(id) && nonEmpty(tag) && plainFile && nonEmpty(sha256) && digest
            && nonEmpty(licence) && nonEmpty(source) && nonEmpty(provenance)
            && bytes > 0 && bytes <= MediaAdmission.maximumBytes
    }
}

/// Deterministic local SFX planner: no provider call, no randomness, time or seed dependence.
public enum SoundEffectPlanner {
    public static let maxCues = EpisodeAudio.maxCues
    public static let samplesPerFrame = ReviewAudio.sampleRate / 30

    public enum Issue: Error, Equatable, Sendable {
        case invalidCaptions
    }

    public static func gain(for tag: SoundEffectTag) -> Double {
        switch tag {
        case .transition: 0.25
        case .productIntro: 0.20
        case .claim: 0.15
        case .closing: 0.20
        }
    }

    public static func plan(episode: Episode, language: EditionLanguage, catalog: SoundEffectCatalog,
                            enabled: Bool = true) throws -> [SoundEffectCue] {
        guard let edition = episode.editions.first(where: { $0.language == language }) else {
            if !enabled { return [] }
            throw Issue.invalidCaptions
        }
        return try plan(shots: episode.shots, edition: edition, catalog: catalog, enabled: enabled)
    }

    public static func plan(shots: [Shot], edition: CutEdition, catalog: SoundEffectCatalog,
                            enabled: Bool = true) throws -> [SoundEffectCue] {
        guard enabled else { return [] }
        do {
            try ReviewAudio.validateCaptions(edition.captions, script: edition.script)
        } catch {
            throw Issue.invalidCaptions
        }
        let captionByLine = Dictionary(uniqueKeysWithValues: zip(edition.captions.map(\.lineID), edition.captions))
        guard edition.captions.count >= 2 else {
            // A single caption still plans productIntro plus closing; only the empty case is invalid.
            if edition.captions.isEmpty { throw Issue.invalidCaptions }
            return try emit(shots: shots, edition: edition, catalog: catalog, captionByLine: captionByLine)
        }
        return try emit(shots: shots, edition: edition, catalog: catalog, captionByLine: captionByLine)
    }

    private struct Candidate {
        let tag: SoundEffectTag
        let startSample: Int
        let sequence: Int
    }

    private static func emit(shots: [Shot], edition: CutEdition, catalog: SoundEffectCatalog,
                             captionByLine: [UUID: CaptionCue]) throws -> [SoundEffectCue] {
        let tagOrder = Dictionary(uniqueKeysWithValues: SoundEffectTag.allCases.enumerated().map { ($1, $0) })
        var candidates: [Candidate] = []
        var sequence = 0
        func append(_ tag: SoundEffectTag, _ start: Int) {
            candidates.append(Candidate(tag: tag, startSample: start, sequence: sequence))
            sequence += 1
        }
        for shot in shots.dropFirst() {
            append(.transition, shot.range.start * samplesPerFrame)
        }
        if let first = edition.captions.first {
            append(.productIntro, first.range.start)
        }
        for line in edition.script where line.factID != nil {
            guard let cue = captionByLine[line.id] else { throw Issue.invalidCaptions }
            append(.claim, cue.range.start)
        }
        if let last = edition.captions.last {
            append(.closing, last.range.end)
        }
        candidates.sort { lhs, rhs in
            let left = (lhs.startSample, tagOrder[lhs.tag] ?? 0, lhs.sequence)
            let right = (rhs.startSample, tagOrder[rhs.tag] ?? 0, rhs.sequence)
            return left < right
        }
        var cues: [SoundEffectCue] = []
        cues.reserveCapacity(min(candidates.count, maxCues))
        for candidate in candidates {
            guard cues.count < maxCues, let entry = catalog.entry(for: candidate.tag) else { break }
            let start = candidate.startSample
            guard start >= 0, start < EpisodeAudio.cutSampleCount,
                  entry.frames > 0, start + entry.frames <= EpisodeAudio.cutSampleCount else { continue }
            cues.append(SoundEffectCue(assetDigest: entry.asset.asset.digest, startSample: start,
                                       gain: gain(for: candidate.tag), tag: candidate.tag))
        }
        return cues
    }
}
