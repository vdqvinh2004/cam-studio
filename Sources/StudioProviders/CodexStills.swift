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
    static let model = "gpt-6.2-sol"
    private static let instruction = """
        Call the built-in image_gen.imagegen tool exactly once to create one illustrative PNG for the brief below.
        Use only the attached references. Let the tool save the image in its default location; do not copy it.
        If the tool is unavailable, stop without substituting an API, shell, web, other tool, or paid fallback.
        """

    // Pin local tool metadata, not an entitlement or backend. The model metadata must request direct
    // calls even when the runtime feature is off; shell and apply_patch are absent.
    private static let directModelCatalog = #"""
        {"models":[{"slug":"\#(model)","display_name":"GPT-6.2 Sol","priority":0,"visibility":"list",
          "supported_in_api":true,"supported_reasoning_levels":[{"effort":"low","description":"Low"}],
          "default_reasoning_level":"low","tool_mode":"direct","shell_type":"disabled","apply_patch_tool_type":null,
          "input_modalities":["text","image"],"support_verbosity":false,"supports_parallel_tool_calls":false,
          "base_instructions":"Generate one image with the built-in tool, then stop.",
          "context_window":272000,"truncation_policy":{"mode":"tokens","limit":10000},"experimental_supported_tools":[]}]}
        """#

    static func arguments(referenceNames: [String] = []) -> [String] {
        let disabled = ["code_mode_only", "defer_image_generation", "plugins", "remote_plugin", "browser_use", "computer_use",
                        "goals", "tool_suggest", "skill_mcp_dependency_install", "system_proxy_fallback", "request_permissions_tool"]
        return TextCLICommand.codexRestrictedArgs + ["--model", model, "-c", "model_catalog_json=\"still-model.json\"",
                                                     "-c", "approval_policy=\"never\"", "-c", "mcp_servers={}", "--enable", "image_generation"]
            + disabled.flatMap { ["--disable", $0] } + referenceNames.flatMap { ["--image", $0] } + ["-"]
    }

    static func prepareNativeState(in scratch: URL) -> ProviderFailure? {
        do {
            try Data(directModelCatalog.utf8).write(to: scratch.appending(path: "still-model.json"), options: .withoutOverwriting)
            let state = scratch.appending(path: ".codex", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
            try FileManager.default.createSymbolicLink(at: state.appending(path: "auth.json"),
                                                       withDestinationURL: home.appending(path: ".codex/auth.json"))
            return nil
        } catch { return .providerUnavailable }
    }

    private let process: ProviderProcess
    private let testExecutable: ExecutableIdentity?
    private let rights: StillOutputRights?

    public init(storage: URL) {
        process = ProviderProcess(storage: storage)
        testExecutable = nil
        rights = StillOutputRights(model: "gpt-image-2 via \(Self.model)", record:
            "\(ProviderVendor.codex.termsURL.absoluteString) — Ownership of content (as between the user and OpenAI)")
    }

    init(process: ProviderProcess, testExecutable: ExecutableIdentity, rights: StillOutputRights?) {
        self.process = process
        self.testExecutable = testExecutable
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
        guard let rights,
              !rights.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !rights.record.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return .failure(.notCleared) }
        let names = references.indices.map { "references/reference-\($0 + 1).png" }
        let args = Self.arguments(referenceNames: names)
        let command: ProcessCommand
        if let testExecutable {
            command = ProcessCommand(executable: testExecutable, arguments: args)
        } else {
            let qualification = ProviderQualificationService(storage: process.storage)
            switch await qualification.authorizedInstallation(Self.route, authorization: authorization, explicitChoice: nil) {
            case .failure(let failure): return .failure(failure)
            case .success(let installed):
                command = ProcessCommand(executable: installed.executable, arguments: args, native: installed.native)
            }
        }
        return await process.run(operation, consent: consent, command: command, progress: progress, prepare: { scratch in
            guard references.allSatisfy({ StillPNG.dimensions($0.png) != nil }) else { return .invalidOutput }
            if !names.isEmpty, mkdir(scratch.appending(path: "references").path, 0o700) != 0 { return .providerUnavailable }
            if command.native == .codex, let failure = Self.prepareNativeState(in: scratch) { return failure }
            do {
                for (name, reference) in zip(names, references) {
                    try reference.png.write(to: scratch.appending(path: name), options: .withoutOverwriting)
                }
                return nil
            } catch { return .providerUnavailable }
        }, finish: { transcript, scratch in
            Result { () throws(ProviderFailure) -> CodexStillCandidate in
                guard let bytes = try StillPNG.readOutput(in: scratch, after: transcript), let (width, height) = StillPNG.dimensions(bytes)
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

enum StillPNG {
    static let byteLimit = 20 * 1024 * 1024

    static func readOutput(in scratch: URL, after transcript: ProviderTranscript) throws(ProviderFailure) -> Data? {
        _ = try ProviderTerminal.codex(transcript, still: true)
        guard let thread = try ProviderTerminal.records(transcript).first?["thread_id"] as? String,
              validArtifactID(thread) else { return nil }
        let directory = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        let root = open(scratch.path, directory)
        guard root >= 0 else { return nil }
        defer { close(root) }
        let state = openat(root, ".codex", directory)
        guard state >= 0 else { return nil }
        defer { close(state) }
        let generated = openat(state, "generated_images", directory)
        guard generated >= 0 else { return nil }
        defer { close(generated) }
        // CODEX_HOME starts empty except for the auth link; require exactly this thread and one new PNG.
        guard onlyName(in: generated) == thread else { return nil }
        let parent = openat(generated, thread, directory)
        guard parent >= 0 else { return nil }
        defer { close(parent) }
        guard let name = onlyName(in: parent), name.hasSuffix(".png"), validArtifactID(name.dropLast(4)) else { return nil }
        let fd = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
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

    private static func onlyName(in parent: Int32) -> String? {
        let iterator = fcntl(parent, F_DUPFD_CLOEXEC, 3)
        guard iterator >= 0 else { return nil }
        guard let dir = fdopendir(iterator) else { close(iterator); return nil }
        defer { closedir(dir) }
        var found: String?
        while true {
            errno = 0
            guard let entry = readdir(dir) else { return errno == 0 ? found : nil }
            let name = withUnsafeBytes(of: entry.pointee.d_name) { String(cString: $0.bindMemory(to: CChar.self).baseAddress!) }
            if name == "." || name == ".." { continue }
            guard found == nil else { return nil }
            found = name
        }
    }

    private static func validArtifactID(_ id: some StringProtocol) -> Bool {
        (1...128).contains(id.utf8.count) && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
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
