import AVFAudio
import CryptoKit
import Darwin
import Foundation
import StudioCore

/// Private playback only. This type has no file, buffer, or admitted-asset output.
@MainActor public final class SystemVoicePreview {
    private let synthesizer = AVSpeechSynthesizer()

    public init() {}

    public func play(_ text: String, language: EditionLanguage) throws {
        guard !text.isEmpty, text.utf8.count <= 8_192 else { throw VoicePack.Issue.invalidRequest }
        let preferred = AVSpeechSynthesisVoice(language: language == .en ? "en-US" : "vi-VN")
        let voice = [preferred].compactMap { $0 }.first(where: { !$0.voiceTraits.contains(.isPersonalVoice) })
            ?? AVSpeechSynthesisVoice.speechVoices().first { candidate in
                candidate.language.hasPrefix(language.rawValue + "-") && !candidate.voiceTraits.contains(.isPersonalVoice)
            }
        guard let voice else { throw VoicePack.Issue.systemVoiceUnavailable }
        stop()
        let phrase = AVSpeechUtterance(string: text)
        phrase.voice = voice
        synthesizer.speak(phrase)
    }

    public func stop() { synthesizer.stopSpeaking(at: .immediate) }
}

public enum VoicePack {
    public static let engine = "VieNeu-TTS v3 Turbo"
    // Qualification requires a separate signed arm64 run, exact preset rights and both listener reviews.
    public static let runtimeQualified = false

    public enum Issue: Error, Equatable, Sendable {
        case invalidRequest, systemVoiceUnavailable, runtimeUnqualified, missingPack, unverifiedPack
        case consentConsumed, alreadyInstalled, activationFailed, helperFailed, timedOut
    }

    public struct FilePin: Sendable {
        public let path: String
        public let source: URL
        public let bytes: Int
        public let sha256: String
    }

    public struct Offer: Sendable {
        public let revision: String
        public let presets: [String]
        public let files: [FilePin]
        public var totalBytes: Int { files.reduce(0) { $0 + $1.bytes } }
        public var terms: [URL] { files.filter { $0.path.hasSuffix("LICENSE") || $0.path.hasSuffix("MODEL-CARD.md") }.map(\.source) }
    }

    public struct Installed: Sendable {
        fileprivate let offer: Offer
        fileprivate let folder: URL
    }

    public actor Approval {
        private let offer: Offer
        private let folder: URL
        private var used = false

        init(offer: Offer, folder: URL) { self.offer = offer; self.folder = folder }

        /// Only verified allowlisted data enters the installation. The download owner cleans its own scratch.
        public func activate(stagedDirectory: URL) throws -> Installed {
            guard !used else { throw Issue.consentConsumed }
            used = true
            try Task.checkCancellation()
            let candidate = folder.appending(path: ".\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: candidate, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: candidate) }
            for pin in offer.files {
                let dest = candidate.appending(path: pin.path)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try verify(pin, in: stagedDirectory, copyTo: dest)
            }
            try Task.checkCancellation()
            let final = folder.appending(path: offer.revision, directoryHint: .isDirectory)
            try publishExclusively(candidate, as: final, conflict: Issue.alreadyInstalled, failure: Issue.activationFailed)
            return Installed(offer: offer, folder: final)
        }
    }

    /// Call after showing the exact pack source, byte count, and terms and receiving an affirmative choice.
    public static func approveInstall(in ownedVoiceFolder: URL) throws -> Approval {
        guard runtimeQualified else { throw Issue.runtimeUnqualified }
        return Approval(offer: offer, folder: ownedVoiceFolder)
    }

    public static func installed(in ownedVoiceFolder: URL) throws -> Installed {
        guard runtimeQualified else { throw Issue.runtimeUnqualified }
        let folder = ownedVoiceFolder.appending(path: offer.revision, directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: folder.path) else { throw Issue.missingPack }
        for pin in offer.files { try verify(pin, in: folder) }
        return Installed(offer: offer, folder: folder)
    }

    private static func verify(_ pin: FilePin, in root: URL, copyTo dest: URL? = nil) throws {
        guard root.isFileURL else { throw Issue.unverifiedPack }
        let dir = root.withUnsafeFileSystemRepresentation { path in
            path.map { Darwin.open($0, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC) } ?? -1
        }
        guard dir >= 0 else { throw Issue.unverifiedPack }
        var parent = dir
        defer { close(parent) }
        let components = pin.path.split(separator: "/").map(String.init)
        guard let leaf = components.last, components.allSatisfy({ $0 != "." && $0 != ".." }) else { throw Issue.unverifiedPack }
        for component in components.dropLast() {
            let next = openat(parent, component, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
            guard next >= 0 else { throw Issue.unverifiedPack }
            close(parent)
            parent = next
        }
        let fd = openat(parent, leaf, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw Issue.unverifiedPack }
        let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? input.close() }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG, metadata.st_size == pin.bytes else {
            throw Issue.unverifiedPack
        }
        let output: FileHandle?
        if let dest {
            let out = dest.withUnsafeFileSystemRepresentation { path in
                path.map { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600) } ?? -1
            }
            guard out >= 0 else { throw Issue.activationFailed }
            output = FileHandle(fileDescriptor: out, closeOnDealloc: true)
        } else { output = nil }
        defer { try? output?.close() }
        var pending = pin.bytes
        var hash = SHA256()
        while pending > 0 {
            try Task.checkCancellation()
            guard let bytes = try input.read(upToCount: min(pending, 1_048_576)), !bytes.isEmpty else { throw Issue.unverifiedPack }
            pending -= bytes.count
            hash.update(data: bytes)
            try output?.write(contentsOf: bytes)
        }
        guard (try input.read(upToCount: 1))?.isEmpty != false,
              hash.finalize().map({ String(format: "%02x", $0) }).joined() == pin.sha256 else { throw Issue.unverifiedPack }
        try output?.synchronize()
    }

    /// The app supplies its own bundled helper directory, never a selected or downloaded executable.
    public static func synthesize(_ script: [ScriptLine], preset: String, installed: Installed,
                                  bundledRuntime: URL) async throws -> (asset: MediaAdmission.Admitted, captions: [CaptionCue]) {
        guard runtimeQualified else { throw Issue.runtimeUnqualified }
        guard (1...16).contains(script.count), installed.offer.presets.contains(preset),
              Set(script.map(\.id)).count == script.count,
              script.allSatisfy({ !$0.text.isEmpty && $0.text.utf8.count <= 256 && !$0.text.contains(where: \.isNewline) }) else {
            throw Issue.invalidRequest
        }
        for pin in installed.offer.files { try verify(pin, in: installed.folder) }
        let fm = FileManager.default
        let scratch = fm.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }
        let request = scratch.appending(path: "request.json")
        try JSONEncoder().encode(Request(preset: preset, lines: script.map(\.text))).write(to: request, options: .withoutOverwriting)
        let stdin = try FileHandle(forReadingFrom: request)
        defer { try? stdin.close() }
        let process = Process()
        process.executableURL = bundledRuntime.appending(path: "python/bin/python3.12")
        process.arguments = ["-I", "-B", bundledRuntime.appending(path: "render.py").path, installed.folder.path]
        process.environment = ["HOME": scratch.path, "TMPDIR": scratch.path, "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1",
                               "LANG": "en_US.UTF-8", "OPENBLAS_NUM_THREADS": "1", "OMP_NUM_THREADS": "1"]
        process.currentDirectoryURL = scratch
        process.standardInput = stdin
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try Task.checkCancellation()
        try process.run()
        let deadline = ContinuousClock.now + .seconds(90)
        while process.isRunning, !Task.isCancelled, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(25))
        }
        if process.isRunning {
            // The one owned child runs directly; no shell, children, or shared service.
            process.terminate()
            process.waitUntilExit()
            try Task.checkCancellation()
            throw Issue.timedOut
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw Issue.helperFailed }
        let measured = try MediaAdmission.readRegularFile(scratch.appending(path: "timing.json"), byteLimit: 2048)
        let ranges = try JSONDecoder().decode([AudioSampleRange].self, from: measured)
        guard ranges.count == script.count else { throw Issue.helperFailed }
        let captions = try ReviewAudio.captions(for: script, measuredRanges: Dictionary(uniqueKeysWithValues: zip(script.map(\.id), ranges)))
        let asset = try MediaAdmission.importFile(scratch.appending(path: "narration.wav"), kind: .narration,
            provenance: .init(origin: .preset(engine: engine, modelRevision: installed.offer.revision, preset: preset),
                              source: "Verified VieNeu preset pack", rights: "Apache-2.0 preset output"),
            exportUse: .cleared, byteLimit: 6_000_000)
        let audio = try ReviewAudio.decode(asset)
        guard captions.last.map({ $0.range.end <= audio.count / 2 }) == true else { throw Issue.helperFailed }
        return (asset, captions)
    }

    private struct Request: Encodable { let preset: String; let lines: [String] }
}
