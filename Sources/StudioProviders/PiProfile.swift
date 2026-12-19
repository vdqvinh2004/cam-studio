import CryptoKit
import Darwin
import Foundation

/// Pi's npm entry point is a small loader. Pin the reviewed bundle it loads and bind
/// the local Node executable to the qualification as well as the CLI entry point.
struct PiProfile: Equatable, Sendable {
    static let version = "1.10.0"
    static let modelID = "deepseek-v4.1-flash"
    static let model = "opencode-go/" + modelID
    private static let reviewedBundle = "370f822e27314d5e2c8a1a11ce44424c08016b3afd1d539dcd72ca1e1046993b"
    private static let entryPoint = "dist/bundle/cli.js"
    static let arguments = [
        "--print", "--mode", "json", "--no-session", "--provider", "opencode-go", "--model", model,
        // Pi defaults to medium, which clamps to high for this model; low is the lowest catalog level it accepts.
        "--thinking", "low",
        "--offline", "--no-approve", "--no-tools", "--no-extensions", "--no-mcp", "--no-skills",
        "--no-context-files", "--no-prompt-templates", "--no-themes", "--agent-dir", "state",
        "--system-prompt", "Return exactly one JSON object and no other text."
    ]
    static let settings = Data(#"{"retry":{"enabled":false,"provider":{"maxRetries":0}},"compaction":{"enabled":false}}"#.utf8)

    let executable: ExecutableIdentity
    let node: ExecutableIdentity
    let package: URL
    let auth: URL

    static func launchers(home: URL, installerPrefixes: [URL]) -> [URL] {
        [home.appending(path: ".local/bin/pi"), home.appending(path: ".pi/agent/bin/pi")]
            + installerPrefixes.map { $0.appending(path: "bin/pi") }
            + nvmBins(home: home).map { $0.appending(path: "pi") }
    }

    static func locate(home: URL, installerPrefixes: [URL], explicitChoice: URL?) -> Self? {
        let home = home.resolvingSymlinksInPath()
        let agent = home.appending(path: ".pi/agent")
        let install = agent.appending(path: "install")
        let managedPackage = install.appending(path: "releases/\(version)/node_modules/@earendil-works/pi-coding-agent")
        let managedEntry = managedPackage.appending(path: entryPoint)
        let launcher = agent.appending(path: "bin/pi")
        let installedVersion = try? readSmallFile(install.appending(path: "current-version"), maximum: 64)
        let managedActive = installedVersion == Data((version + "\n").utf8)
        let possibleEntries: [URL]
        if let explicitChoice {
            guard let selected = ExecutableIdentity.canonical(explicitChoice) else { return nil }
            if selected == launcher || selected == managedEntry {
                guard managedActive else { return nil }
                possibleEntries = [managedEntry]
            } else {
                possibleEntries = [selected]
            }
        } else {
            possibleEntries = (managedActive ? [managedEntry] : [])
                + launchers(home: home, installerPrefixes: installerPrefixes)
        }
        for entry in possibleEntries {
            guard let canonical = ExecutableIdentity.canonical(entry), canonical.path.hasSuffix("/" + entryPoint),
                  ProviderDetection.trustedParents(of: canonical),
                  var executable = ExecutableIdentity.inspect(canonical) else { continue }
            let package = canonical.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            guard bundleMatches(package),
                  let node = nodeExecutable(home: home, installerPrefixes: installerPrefixes) else { continue }
            executable.runtimeSHA256 = hex(SHA256.hash(data: Data(reviewedBundle.utf8) + Data(node.digest)))
            return Self(executable: executable, node: node, package: package, auth: agent.appending(path: "auth.json"))
        }
        return nil
    }

    private static func nvmBins(home: URL) -> [URL] {
        let versions = home.appending(path: ".nvm/versions/node")
        let localVersions = (try? FileManager.default.contentsOfDirectory(atPath: versions.path)) ?? []
        return localVersions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            .map { versions.appending(path: $0).appending(path: "bin") }
    }

    private static func nodeExecutable(home: URL, installerPrefixes: [URL]) -> ExecutableIdentity? {
        let candidates = [home.appending(path: ".local/share/pi-node/current/bin/node")]
            + installerPrefixes.map { $0.appending(path: "bin/node") }
            + nvmBins(home: home).map { $0.appending(path: "node") }
        return candidates.lazy.compactMap { candidate -> ExecutableIdentity? in
            guard let canonical = ExecutableIdentity.canonical(candidate), ProviderDetection.trustedParents(of: canonical),
                  let identity = ExecutableIdentity.inspect(canonical), identity.architecture == .arm64,
                  identity.isSigned(team: "HX7739G8FX", identifier: "node") else { return nil }
            return identity
        }.first
    }

    private static func bundleMatches(_ package: URL) -> Bool {
        let bundle = package.appending(path: "dist/bundle")
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey]
        do {
            let children = try FileManager.default.contentsOfDirectory(at: bundle, includingPropertiesForKeys: Array(keys))
            let chunks = bundle.appending(path: "chunks")
            let chunkValues = try chunks.resourceValues(forKeys: keys)
            guard chunkValues.isDirectory == true, chunkValues.isSymbolicLink == false else { return false }
            let files = try children.filter { $0.path != chunks.path }
                + FileManager.default.contentsOfDirectory(at: chunks, includingPropertiesForKeys: Array(keys))
                + [package.appending(path: "package.json")]
            guard files.count == 94 else { return false }
            var hash = SHA256()
            for file in files.sorted(by: { $0.path < $1.path }) {
                let values = try file.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, values.isSymbolicLink == false, !Task.isCancelled else { return false }
                let bytes = try readSmallFile(file, maximum: 12 * 1024 * 1024)
                hash.update(data: Data(file.path.dropFirst(package.path.count + 1).utf8))
                hash.update(data: Data([0]))
                hash.update(data: Data(SHA256.hash(data: bytes)))
            }
            return hex(hash.finalize()) == reviewedBundle
        } catch { return false }
    }

    private static func readSmallFile(_ url: URL, maximum: Int) throws -> Data {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o022 == 0,
              info.st_uid == getuid() || info.st_uid == 0, (1...maximum).contains(Int(info.st_size)),
              let data = try file.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return data
    }

    private static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    func matches(_ identity: ExecutableIdentity) -> Bool {
        executable == identity && node.matchesCurrentFile() && Self.bundleMatches(package)
    }

    func prepare(_ scratch: URL) -> ProviderFailure? {
        if !authIsPrivate { return .signInNeeded }
        return Self.prepareState(scratch, auth: auth)
    }

    private var authIsPrivate: Bool {
        var info = stat()
        return ProviderDetection.trustedParents(of: auth) && lstat(auth.path, &info) == 0
            && info.st_uid == getuid() && info.st_mode & S_IFMT == S_IFREG && info.st_mode & 0o077 == 0
    }

    static func prepareState(_ scratch: URL, auth: URL? = nil) -> ProviderFailure? {
        let state = scratch.appending(path: "state", directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            try settings.write(to: state.appending(path: "settings.json"), options: .withoutOverwriting)
            if let auth {
                try FileManager.default.createSymbolicLink(at: state.appending(path: "auth.json"), withDestinationURL: auth)
            }
            return nil
        } catch { return .providerUnavailable }
    }

    static let allowedMessageUpdateKinds = Set(["text_start", "text_delta", "text_end",
                                                "thinking_start", "thinking_delta", "thinking_end"])

    static func validMessageUpdate(_ update: [String: Any]) -> Bool {
        let event = update["assistantMessageEvent"] as? [String: Any]
        return allowedMessageUpdateKinds.contains(event?["type"] as? String ?? "")
    }

    static func reply(_ transcript: ProviderTranscript) throws(ProviderFailure) -> String {
        let records = try ProviderTerminal.records(transcript)
        let allowed = Set(["session", "agent_start", "turn_start", "message_start", "message_update",
                           "message_end", "turn_end", "agent_end", "agent_settled"])
        guard records.allSatisfy({ ($0["type"] as? String).map(allowed.contains) == true }) else { throw .refused }
        guard let settled = records.last, settled["type"] as? String == "agent_settled",
              ProviderJSON.bool(settled["aborted"]) == false else {
            throw .unknownCompletion
        }
        let turns = records.filter { $0["type"] as? String == "turn_end" }
        let end = records.filter { $0["type"] as? String == "agent_end" }
        let starts = records.filter { $0["type"] as? String == "agent_start" || $0["type"] as? String == "turn_start" }
        let assistants = records.filter { $0["type"] as? String == "message_end" }
            .compactMap { $0["message"] as? [String: Any] }.filter { $0["role"] as? String == "assistant" }
        guard starts.map({ $0["type"] as? String }) == ["agent_start", "turn_start"],
              turns.count == 1, end.count == 1, ProviderJSON.bool(end[0]["willRetry"]) == false,
              records.filter({ $0["type"] as? String == "agent_settled" }).count == 1,
              (turns[0]["toolResults"] as? [Any])?.isEmpty == true, assistants.count == 1,
              records.filter({ $0["type"] as? String == "message_update" }).allSatisfy(validMessageUpdate)
        else { throw .refused }
        let assistant = assistants[0]
        guard let turnMessage = turns[0]["message"] as? [String: Any],
              let endMessages = end[0]["messages"] as? [[String: Any]],
              let lastMessage = endMessages.last,
              NSDictionary(dictionary: assistant).isEqual(to: turnMessage),
              NSDictionary(dictionary: assistant).isEqual(to: lastMessage) else { throw .refused }
        guard assistant["provider"] as? String == "opencode-go", assistant["model"] as? String == modelID else {
            throw .refused
        }
        let stopReason = assistant["stopReason"] as? String
        if transcript.exitStatus != 0, stopReason != "error" { throw .unknownCompletion }
        switch stopReason {
        case "stop": break
        case "length": throw .invalidOutput(at: "stdout", rule: "truncated final reply")
        case "error":
            let message = (assistant["errorMessage"] as? String ?? "").lowercased()
            if message.contains("429") || message.contains("usage limit") { throw .quotaBlocked }
            if message.contains("401") || message.contains("api key") { throw .signInNeeded }
            throw .providerUnavailable
        default: throw .refused
        }
        guard let content = assistant["content"] as? [[String: Any]],
              content.allSatisfy({ ["text", "thinking"].contains($0["type"] as? String ?? "") }),
              !content.isEmpty else { throw .refused }
        let blocks = content.filter { $0["type"] as? String == "text" }
        let pieces = blocks.compactMap { $0["text"] as? String }
        guard blocks.count == pieces.count else { throw .refused }
        return pieces.joined()
    }
}
