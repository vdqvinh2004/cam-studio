import Darwin
import Foundation

public enum ProviderStatusReason: Equatable, Sendable {
    case notInstalled, untrustedInstallation, architectureUnverified, unsupportedArchitecture
    case versionUnverified, unsupportedVersion, qualificationMissing, termsUnverified, capabilityUnverified
    case stdinUnavailable, isolationUnverified, accountUnverified, vendorSignInRequired
    case billingUnverified, paidExtrasPossible, quotaUnverified, quotaExhausted, none
}

public struct ProviderRouteStatus: Equatable, Sendable {
    public let route: ProviderRoute
    public let availability: ProviderAvailability
    public let reason: ProviderStatusReason
    /// Passive installer label, not a runtime probe or a grant of launch authority.
    public let version: String?
    public let cliIdentity: ProviderCLIIdentity?
    public var termsURL: URL { route.provider.termsURL }

    public init(route: ProviderRoute, availability: ProviderAvailability, reason: ProviderStatusReason,
                version: String?, cliIdentity: ProviderCLIIdentity? = nil) {
        self.route = route
        self.availability = availability
        self.reason = reason
        self.version = version
        self.cliIdentity = cliIdentity
    }
}

public struct ProviderDetection: Sendable {
    private let home: URL
    private let installerPrefixes: [URL]
    private let store: RuntimeQualificationStore?

    public init() {
        let support = URL.applicationSupportDirectory.appending(path: "CamStudio", directoryHint: .isDirectory)
        self.init(home: FileManager.default.homeDirectoryForCurrentUser,
                  installerPrefixes: [URL(filePath: "/opt/homebrew"), URL(filePath: "/usr/local")],
                  store: RuntimeQualificationStore(storage: support))
    }

    init(home: URL, installerPrefixes: [URL], store: RuntimeQualificationStore? = nil) {
        self.home = home
        self.installerPrefixes = installerPrefixes
        self.store = store
    }

    /// Checks fixed installer locations and optional explicit file choices. Never executes a CLI,
    /// consults PATH, reads vendor account/config state, or makes a network request.
    public func discover(explicitChoices: [ProviderVendor: URL] = [:]) async -> [ProviderRouteStatus] {
        let worker = Task.detached(priority: .utility) {
            ProviderVendor.allCases.flatMap { provider in
                let installation = locate(provider, explicit: explicitChoices[provider])
                let routes = [ProviderRoute(provider: provider, capability: .text),
                              ProviderRoute(provider: provider, capability: .still),
                              ProviderRoute(provider: provider, capability: .scene)].compactMap { $0 }
                return routes.map { status(for: $0, installation: installation) }
            }
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    enum Installation {
        case missing, untrusted, found(ExecutableIdentity, version: String?)
        case pi(PiProfile)
    }

    private func status(for route: ProviderRoute, installation: Installation) -> ProviderRouteStatus {
        func make(_ availability: ProviderAvailability, _ reason: ProviderStatusReason, _ version: String? = nil,
                  identity: ProviderCLIIdentity? = nil) -> ProviderRouteStatus {
            ProviderRouteStatus(route: route, availability: availability, reason: reason, version: version, cliIdentity: identity)
        }
        switch installation {
        case .missing: return make(.missing, .notInstalled)
        case .untrusted: return make(.unsupported, .untrustedInstallation)
        case .pi(let profile):
            let identity = ProviderCLIIdentity(executable: profile.executable, version: PiProfile.version)
            let ready = store?.contains(route: route, version: identity.version, executable: profile.executable) == true
            return make(ready ? .ready : .detected, ready ? .none : .qualificationMissing, identity.version, identity: identity)
        case let .found(binary, version):
            switch binary.architecture {
            case .unknown: return make(.detected, .architectureUnverified, version)
            case .other: return make(.unsupported, .unsupportedArchitecture, version)
            case .arm64: break
            }
            let baseline = route.provider.reviewedVersion
            if let version, version.compare(baseline, options: .numeric) == .orderedAscending {
                return make(.unsupported, .unsupportedVersion, version)
            }
            // The OpenCode config is offline-only. Do not consult its account/session database in discovery.
            if route.provider == .opencode { return make(.notCleared, .vendorSignInRequired, version) }
            guard let version else { return make(.detected, .versionUnverified) }
            let identity = ProviderCLIIdentity(executable: binary, version: version)
            if store?.contains(route: route, version: version, executable: binary) == true {
                return make(.ready, .none, version, identity: identity)
            }
            // Runtime safety qualification is local, user-approved, and per exact vendor version and binary.
            // Text routes can self-qualify with the stdin probe; other capabilities need built-in evidence.
            guard NativeCLIProfile.forRoute(route) != nil else { return make(.notCleared, .qualificationMissing, version) }
            return make(.detected, version == baseline ? .qualificationMissing : .versionUnverified, version, identity: identity)
        }
    }

    func locate(_ vendor: ProviderVendor, explicit choice: URL?) -> Installation {
        if vendor == .pi {
            let launchers = PiProfile.launchers(home: home, installerPrefixes: installerPrefixes)
            let release = home.appending(path: ".pi/agent/install/current-version")
            guard choice != nil || (launchers + [release]).contains(where: { FileManager.default.fileExists(atPath: $0.path) })
            else { return .missing }
            guard let profile = PiProfile.locate(home: home, installerPrefixes: installerPrefixes, explicitChoice: choice) else {
                return .untrusted
            }
            return .pi(profile)
        }
        let name = vendor.rawValue
        let localPath = vendor == .opencode ? ".opencode/bin/\(name)" : ".local/bin/\(name)"
        let candidates = [(location: home.appending(path: localPath), prefix: home, local: true)] + installerPrefixes.map {
            (location: $0.appending(path: "bin/\(name)"), prefix: $0, local: false)
        }
        if let choice {
            guard let canonical = ExecutableIdentity.canonical(choice), Self.trustedParents(of: canonical),
                  let identity = ExecutableIdentity.inspect(canonical) else { return .untrusted }
            let version = candidates.lazy.compactMap { candidate -> String? in
                guard ExecutableIdentity.canonical(candidate.location) == canonical,
                      let prefix = ExecutableIdentity.canonical(candidate.prefix) else { return nil }
                return Self.layout(canonical, for: vendor, relativeTo: prefix, local: candidate.local)?.version
            }.first
            return .found(identity, version: version)
        }
        var sawUntrusted = false
        for candidate in candidates {
            var info = stat()
            guard lstat(candidate.location.path, &info) == 0 else {
                if errno != ENOENT && errno != ENOTDIR { sawUntrusted = true }
                continue
            }
            guard let canonical = ExecutableIdentity.canonical(candidate.location),
                  let prefix = ExecutableIdentity.canonical(candidate.prefix),
                  let layout = Self.layout(canonical, for: vendor, relativeTo: prefix, local: candidate.local),
                  Self.trustedParents(of: canonical), let identity = ExecutableIdentity.inspect(canonical) else {
                sawUntrusted = true
                continue
            }
            return .found(identity, version: layout.version)
        }
        return sawUntrusted ? .untrusted : .missing
    }

    static func trustedParents(of binary: URL) -> Bool {
        var directory = binary.deletingLastPathComponent()
        while true {
            var info = stat()
            guard lstat(directory.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
                  info.st_uid == 0 || info.st_uid == getuid(), info.st_mode & 0o022 == 0 else { return false }
            if directory.path == "/" { return true }
            directory.deleteLastPathComponent()
        }
    }

    private struct Layout {
        let version: String?

        init(label: String? = nil) {
            guard let label, ProviderVendor.validVersion(label) else { version = nil; return }
            version = label
        }
    }

    private static func layout(_ binary: URL, for vendor: ProviderVendor, relativeTo prefix: URL, local: Bool) -> Layout? {
        let root = prefix.path + "/"
        guard binary.path.hasPrefix(root) else { return nil }
        let path = String(binary.path.dropFirst(root.count)), name = vendor.rawValue
        let components = path.split(separator: "/")
        if local {
            switch vendor {
            case .claude:
                if components.count == 5, components.prefix(4) == [".local", "share", "claude", "versions"] {
                    return Layout(label: String(components[4]))
                }
                if components.count == 10, components.prefix(5) == [".local", "share", "claude", "versions", "bundles"],
                   components.suffix(4) == ["claude.app", "Contents", "MacOS", "claude"] {
                    return Layout(label: components[5].split(separator: "@").first.map(String.init))
                }
            case .codex:
                if path == ".local/bin/codex" { return Layout() }
                if components.count == 7, components.prefix(4) == [".codex", "packages", "standalone", "releases"],
                   components.suffix(2) == ["bin", "codex"], components[4].hasSuffix("-aarch64-apple-darwin") {
                    return Layout(label: String(components[4].dropLast("-aarch64-apple-darwin".count)))
                }
                if components.count == 6, components.prefix(4) == [".local", "share", "codex", "versions"], components[5] == "codex" {
                    return Layout(label: String(components[4]))
                }
            case .opencode:
                if path == ".opencode/bin/opencode" { return Layout() }
            case .pi: return nil
            }
            return nil
        }
        let formula = vendor == .claude ? "claude-code" : name
        if components.count == 5, components[0] == "Cellar", [formula, name].contains(String(components[1])),
           components[3] == "bin", components[4] == name {
            return Layout(label: String(components[2]))
        }
        if components.count == 4, components[0] == "Caskroom", components[1] == formula,
           [name, "\(name)-aarch64-apple-darwin", "\(name)-darwin-arm64"].contains(String(components[3])) {
            return Layout(label: String(components[2]))
        }
        let npm: String = switch vendor {
        case .claude: "@anthropic-ai/claude-code/cli.js"
        case .codex: "@openai/codex/bin/codex.js"
        case .opencode: "opencode-ai/bin/opencode"
        case .pi: ""
        }
        return path == "lib/node_modules/\(npm)" ? Layout() : nil
    }
}

extension ProviderVendor {
    static func validVersion(_ label: String) -> Bool {
        label.utf8.count <= 32 && label.wholeMatch(of: /[0-9]+\.[0-9]+\.[0-9]+/) != nil
    }

    /// The researched protocol baselines, not blanket support for these or any later versions.
    var reviewedVersion: String {
        switch self {
        case .claude: "2.1.351"
        case .codex: "0.178.0"
        case .opencode: "2.5.1"
        case .pi: PiProfile.version
        }
    }
}

enum CLIArchitecture: Equatable, Sendable {
    case arm64, other, unknown

    static func inspect(_ fd: Int32, size: off_t) -> Self {
        var header = [UInt8](repeating: 0, count: 32)
        guard pread(fd, &header, header.count, 0) == header.count else { return .unknown }
        return header.withUnsafeBytes { bytes in
            let magic = bytes.loadUnaligned(as: UInt32.self)
            let arm64: UInt32 = 0x0100000c
            switch magic {
            case 0xfeedfacf, 0xfeedface:
                return bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self) == arm64 ? .arm64 : .other
            case 0xcefaedfe, 0xcffaedfe: return .other
            case 0xbebafeca, 0xbfbafeca:
                let count = Int(UInt32(bigEndian: bytes.loadUnaligned(fromByteOffset: 4, as: UInt32.self)))
                let stride = magic == 0xbebafeca ? 20 : 32
                guard (1...32).contains(count) else { return .unknown }
                var entries = [UInt8](repeating: 0, count: count * stride)
                guard pread(fd, &entries, entries.count, 8) == entries.count else { return .unknown }
                return entries.withUnsafeBytes { table in
                    for index in 0..<count {
                        let start = index * stride
                        guard UInt32(bigEndian: table.loadUnaligned(fromByteOffset: start, as: UInt32.self)) == arm64 else { continue }
                        let offset: UInt64 = stride == 20
                            ? UInt64(UInt32(bigEndian: table.loadUnaligned(fromByteOffset: start + 8, as: UInt32.self)))
                            : UInt64(bigEndian: table.loadUnaligned(fromByteOffset: start + 8, as: UInt64.self))
                        let length: UInt64 = stride == 20
                            ? UInt64(UInt32(bigEndian: table.loadUnaligned(fromByteOffset: start + 12, as: UInt32.self)))
                            : UInt64(bigEndian: table.loadUnaligned(fromByteOffset: start + 16, as: UInt64.self))
                        guard offset >= 8 + entries.count, offset <= size, length >= 32, length <= UInt64(size) - offset else { return .unknown }
                        var slice: [UInt32] = [0, 0]
                        guard pread(fd, &slice, 8, off_t(offset)) == 8, slice == [0xfeedfacf, arm64] else { return .unknown }
                        return .arm64
                    }
                    return .other
                }
            default: return .unknown
            }
        }
    }
}
