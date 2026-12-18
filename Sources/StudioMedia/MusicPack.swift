import Darwin
import Foundation
import StudioCore

public enum MusicPack {
    public static let name = "FluidR3 GM 3.1"
    public static let source = URL(string: "https://sources.debian.org/data/main/f/fluid-soundfont/3.1-5.3/FluidR3_GM.sf2")!
    public static let terms = URL(string: "https://sources.debian.org/src/fluid-soundfont/3.1-5.3/COPYING/")!
    public static let bytes = 148_398_306
    public static let sha256 = "74594e8f4250680adf590507a306655a299935343583256f3b722c48a1bc1cb0"
    public static let fileName = "FluidR3_GM.sf2"
    // The bank inside the separate release archive, independent of its tar/gzip metadata.
    static let subsetBytes = 15_610_848
    static let subsetSHA256 = "f9b15ac2ca4acc50a418250db8ccb41aca13df4a54adb735f2bdab5444b9be4a"
    static let subsetPrograms: Set<Int> = [0, 32, 48, 73]

    public enum Issue: Error, Equatable, Sendable {
        case missing, unverified, consentConsumed, alreadyInstalled, activationFailed, unsupportedProgram
    }

    public actor Approval {
        private let folder: URL
        private var consumed = false

        fileprivate init(folder: URL) { self.folder = folder }

        /// The in-app download offer is for the full bank only.
        public func activate(stagedFile: URL) throws -> Installed {
            guard !consumed else { throw Issue.consentConsumed }
            consumed = true
            try Task.checkCancellation()
            let (data, digest) = try verifiedData(stagedFile)
            guard digest == sha256 else { throw Issue.unverified }
            let final = folder.appending(path: fileName)
            let stage = folder.appending(path: ".\(UUID().uuidString).sf2")
            defer { try? FileManager.default.removeItem(at: stage) }
            try data.write(to: stage, options: .withoutOverwriting)
            try Task.checkCancellation()
            try publishExclusively(stage, as: final, conflict: Issue.alreadyInstalled, failure: Issue.activationFailed)
            return Installed(file: final, digest: digest)
        }
    }

    /// Call only after showing `name`, `source`, `bytes` and `terms` and receiving an affirmative choice.
    public static func approveInstall(in ownedMusicFolder: URL) -> Approval { Approval(folder: ownedMusicFolder) }

    public static func installed(in ownedMusicFolder: URL) throws -> Installed {
        let file = ownedMusicFolder.appending(path: fileName)
        guard FileManager.default.fileExists(atPath: file.path) else { throw Issue.missing }
        let (_, digest) = try verifiedData(file)
        return Installed(file: file, digest: digest)
    }

    public struct Installed: Sendable {
        private let file: URL
        let digest: String

        fileprivate init(file: URL, digest: String) {
            self.file = file
            self.digest = digest
        }

        func withVerifiedFile<T>(programs: [Int], _ work: (URL) throws -> T) throws -> T {
            if digest == subsetSHA256, !subsetPrograms.isSuperset(of: programs) { throw Issue.unsupportedProgram }
            let (data, actualDigest) = try verifiedData(file)
            guard digest == actualDigest else { throw Issue.unverified }
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let verified = root.appending(path: fileName)
            try data.write(to: verified, options: .withoutOverwriting)
            return try work(verified)
        }
    }

    private static func verifiedData(_ file: URL) throws -> (Data, String) {
        guard let data = try? MediaAdmission.readRegularFile(file, byteLimit: bytes) else { throw Issue.unverified }
        let expected: String
        switch data.count {
        case bytes: expected = sha256
        case subsetBytes: expected = subsetSHA256
        default: throw Issue.unverified
        }
        guard Asset.sha256(of: data) == expected else { throw Issue.unverified }
        return (data, expected)
    }
}

func publishExclusively<E: Error>(_ stage: URL, as final: URL, conflict: E, failure: E) throws {
    guard stage.isFileURL, final.isFileURL else { throw failure }
    let status = stage.withUnsafeFileSystemRepresentation { source -> Int32 in
        final.withUnsafeFileSystemRepresentation { dest in
            guard let source, let dest else { return EINVAL }
            return renamex_np(source, dest, UInt32(RENAME_EXCL)) == 0 ? 0 : errno
        }
    }
    if status != 0 { throw status == EEXIST ? conflict : failure }
}
