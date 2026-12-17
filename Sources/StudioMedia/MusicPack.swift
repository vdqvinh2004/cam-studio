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

    public enum Issue: Error, Equatable, Sendable { case missing, unverified, consentConsumed, alreadyInstalled, activationFailed }

    public actor Approval {
        private let folder: URL
        private var consumed = false

        fileprivate init(folder: URL) { self.folder = folder }

        /// The app stages the exact approved download; this boundary owns only verification and activation.
        public func activate(stagedFile: URL) throws -> Installed {
            guard !consumed else { throw Issue.consentConsumed }
            consumed = true
            try Task.checkCancellation()
            let data = try verifiedData(stagedFile)
            let final = folder.appending(path: fileName)
            let stage = folder.appending(path: ".\(UUID().uuidString).sf2")
            defer { try? FileManager.default.removeItem(at: stage) }
            try data.write(to: stage, options: .withoutOverwriting)
            try Task.checkCancellation()
            try publishExclusively(stage, as: final, conflict: Issue.alreadyInstalled, failure: Issue.activationFailed)
            return Installed(file: final)
        }
    }

    /// Call only after showing `name`, `source`, `bytes` and `terms` and receiving an affirmative choice.
    public static func approveInstall(in ownedMusicFolder: URL) -> Approval { Approval(folder: ownedMusicFolder) }

    public static func installed(in ownedMusicFolder: URL) throws -> Installed {
        let file = ownedMusicFolder.appending(path: fileName)
        guard FileManager.default.fileExists(atPath: file.path) else { throw Issue.missing }
        _ = try verifiedData(file)
        return Installed(file: file)
    }

    public struct Installed: Sendable {
        private let file: URL
        fileprivate init(file: URL) { self.file = file }

        func withVerifiedFile<T>(_ work: (URL) throws -> T) throws -> T {
            let data = try verifiedData(file)
            let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let verified = root.appending(path: fileName)
            try data.write(to: verified, options: .withoutOverwriting)
            return try work(verified)
        }
    }

    private static func verifiedData(_ file: URL) throws -> Data {
        guard let data = try? MediaAdmission.readRegularFile(file, byteLimit: bytes), data.count == bytes,
              Asset.sha256(of: data) == sha256 else { throw Issue.unverified }
        return data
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
