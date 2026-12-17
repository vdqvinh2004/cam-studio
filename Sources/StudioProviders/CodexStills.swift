import Darwin
import Foundation
import ImageIO
import StudioCore
import UniformTypeIdentifiers

public struct StillReference: Sendable {
    public let png: Data
    public let approvedForUpload: Bool
    public let digest: String

    public init(png: Data, approvedForUpload: Bool) {
        self.png = png
        self.approvedForUpload = approvedForUpload
        digest = png.count <= StillPNG.byteLimit ? Asset.sha256(of: png) : ""
    }
}

public struct CodexStillCandidate: Sendable {
    public let png: Data
    public let width: Int
    public let height: Int
    public let asset: Asset
}

struct StillOutputRights: Sendable {
    let model: String
    let record: String
}

public struct CodexStills: Sendable {
    private static let route = ProviderRoute(provider: .codex, capability: .still)!
    private static let instruction = """
        Use Codex $imagegen's built-in image generation only. Create one illustrative PNG for the brief below.
        Use only the attached references. Return one PNG to the approved handoff output/result.png.
        If unavailable, stop. Do not use an API, shell, network tool, other model, or paid fallback.
        """

    private let process: ProviderProcess
    private let executable: ExecutableIdentity?
    private let rights: StillOutputRights?

    public init(storage: URL) {
        process = ProviderProcess(storage: storage)
        // Neither the built-in-only permissions nor the exact output ingress/terms have been qualified.
        executable = nil
        rights = nil
    }

    init(process: ProviderProcess, testExecutable: ExecutableIdentity, rights: StillOutputRights?) {
        self.process = process
        executable = testExecutable
        self.rights = rights
    }

    public static func operation(id: UUID, baseRevisionID: UUID, prompt: String, references: [StillReference]) -> ProviderOperation {
        ProviderOperation(id: id, baseRevisionID: baseRevisionID, route: route, purpose: .still, prompt: instruction + "\n\n" + prompt,
                          attachmentDigests: references.map(\.digest))
    }

    public func generate(_ operation: ProviderOperation, consent: ProviderConsent, references: [StillReference],
                         authorization: ProviderAuthorization? = nil,
                         progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in }) async
        -> Result<CodexStillCandidate, ProviderFailure> {
        guard operation.route == Self.route, operation.purpose == .still,
              operation.prompt.hasPrefix(Self.instruction + "\n\n"), references.count <= 4,
              references.allSatisfy({ $0.approvedForUpload && !$0.digest.isEmpty }),
              references.reduce(0, { $0 + $1.png.count }) <= StillPNG.byteLimit,
              operation.attachmentDigests == references.map(\.digest) else { return .failure(.denied) }
        guard let authorization else { return .failure(.denied) }
        if let failure = authorization.failure(for: Self.route) { return .failure(failure) }
        guard let executable, let rights,
              !rights.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !rights.record.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.notCleared) }
        let names = references.indices.map { "references/reference-\($0 + 1).png" }
        let args = TextCLICommand.codexBaseArgs + ["--sandbox", "read-only", "--disable", "shell_tool", "--enable", "image_generation"]
            + names.flatMap { ["--image", $0] } + ["-"]
        return await process.run(operation, consent: consent, command: ProcessCommand(executable: executable, arguments: args),
                                 progress: progress, prepare: { scratch in
            guard references.allSatisfy({ StillPNG.dimensions($0.png) != nil }) else { return .invalidOutput }
            guard mkdir(scratch.appending(path: "references").path, 0o700) == 0,
                  mkdir(scratch.appending(path: "output").path, 0o700) == 0 else { return .providerUnavailable }
            do {
                for (name, reference) in zip(names, references) {
                    try reference.png.write(to: scratch.appending(path: name), options: .withoutOverwriting)
                }
                return nil
            } catch { return .providerUnavailable }
        }, finish: { transcript, scratch in
            Result { () throws(ProviderFailure) -> CodexStillCandidate in
                _ = try ProviderTerminal.codex(transcript, still: true)
                guard let bytes = StillPNG.readOutput(in: scratch), let (width, height) = StillPNG.dimensions(bytes)
                else { throw .invalidOutput }
                let provenance = Asset.Provenance(origin: .generated(provider: "codex", revision: rights.model),
                                                  source: "Codex built-in image generation", rights: rights.record)
                let asset = Asset(digest: Asset.sha256(of: bytes), kind: .photo, format: .png,
                                  provenance: provenance, exportUse: .cleared)
                guard asset.isExportable else { throw .notCleared }
                return CodexStillCandidate(png: bytes, width: width, height: height, asset: asset)
            }
        })
    }
}

private enum StillPNG {
    static let byteLimit = 20 * 1024 * 1024

    static func readOutput(in scratch: URL) -> Data? {
        let root = open(scratch.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard root >= 0 else { return nil }
        defer { close(root) }
        let parent = openat(root, "output", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard parent >= 0 else { return nil }
        defer { close(parent) }
        let iterator = fcntl(parent, F_DUPFD_CLOEXEC, 3)
        guard iterator >= 0 else { return nil }
        guard let dir = fdopendir(iterator) else { close(iterator); return nil }
        defer { closedir(dir) }
        var found = false
        while true {
            errno = 0
            guard let entry = readdir(dir) else { if errno != 0 { return nil }; break }
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if name == "." || name == ".." { continue }
            guard name == "result.png", !found else { return nil }
            found = true
        }
        guard found else { return nil }
        let fd = openat(parent, "result.png", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == getuid(), info.st_size > 0, info.st_size <= byteLimit else { return nil }
        var data = Data(count: Int(info.st_size))
        let settled = data.withUnsafeMutableBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let count = read(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset)
                if count < 0 && errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            var remainder: UInt8 = 0
            return read(fd, &remainder, 1) == 0
        }
        return settled ? data : nil
    }

    static func dimensions(_ png: Data) -> (Int, Int)? {
        guard png.count <= byteLimit, hasSinglePNGContainer(png),
              let source = CGImageSourceCreateWithData(png as CFData, nil), CGImageSourceGetCount(source) == 1,
              CGImageSourceGetType(source) as String? == UTType.png.identifier,
              CGImageSourceGetStatus(source) == .statusComplete,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...8192).contains(width), (1...8192).contains(height), width * height <= 24_000_000,
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              image.width == width, image.height == height, CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { return nil }
        return (width, height)
    }

    private static func hasSinglePNGContainer(_ png: Data) -> Bool {
        guard png.prefix(8).elementsEqual([137, 80, 78, 71, 13, 10, 26, 10]) else { return false }
        return png.withUnsafeBytes { bytes in
            var index = 8, hasData = false
            while bytes.count - index >= 12 {
                let size = Int(UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: index, as: UInt32.self)))
                guard size <= bytes.count - index - 12 else { return false }
                let type = UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: index + 4, as: UInt32.self))
                if index == 8 && (type != 0x49484452 || size != 13) { return false } // IHDR
                index += size + 12
                switch type {
                case 0x49444154: hasData = true // IDAT
                case 0x49454e44: return size == 0 && hasData && index == bytes.count // IEND
                case 0x6163544c, 0x6663544c, 0x66644154: return false // APNG
                default: break
                }
            }
            return false
        }
    }
}
