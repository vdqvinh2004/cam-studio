import Foundation

/// Process containment is independent of CLI flags; a successful small probe alone grants no policy exemption.
enum NativeCLIProfile: Equatable, Sendable {
    case claude, codex, opencode, pi(PiProfile)

    func matchesRuntime(_ executable: ExecutableIdentity) -> Bool {
        if case .pi(let profile) = self { return profile.matches(executable) }
        return true
    }

    static func forRoute(_ route: ProviderRoute) -> Self? {
        switch (route.provider, route.capability) {
        case (.claude, .text), (.claude, .scene): .claude
        case (.codex, .text), (.codex, .scene): .codex
        case (.opencode, .text): .opencode
        // Codex stills need a separate built-in-only ingress, not text proof.
        default: nil
        }
    }

    func launch(executable: URL, arguments: [String], scratch: URL) -> (path: String, args: [String], env: [String])? {
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path
        // /var is a symlink to /private/var; sandbox paths match the kernel's resolved directory.
        let scratchPath = realpath(scratch.path, nil).map { String(cString: $0) } ?? scratch.path
        let context: String
        let bundleFiles: String
        let authenticationFile: String
        let environment: [String]
        var runtime = executable.path
        var entry: [String] = []
        var extraParameters: [String] = []
        var textEncodingPath = home + "/.CFUserTextEncoding"
        switch self {
        case .claude:
            context = home
            authenticationFile = home + "/.claude/.credentials.json"
            let path = executable.path
            if let slash = path.range(of: "/claude.app/Contents/MacOS/", options: .backwards) {
                bundleFiles = String(path[..<slash.lowerBound]) + "/claude.app"
            } else {
                bundleFiles = executable.path
            }
            // Temp files stay in scratch; user settings/history remain unreadable and unwritable.
            // The CLI reads its own Keychain sign-in through /usr/bin/security with the user's account name.
            let user = NSUserName()
            environment = ["HOME=\(home)", "USER=\(user)", "LOGNAME=\(user)",
                           "CLAUDE_CODE_TMPDIR=\(scratchPath)",
                           "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1", "DISABLE_AUTOUPDATER=1"]
        case .codex:
            context = home + "/.codex"
            authenticationFile = context + "/auth.json"
            let path = executable.path
            if let range = path.range(of: "/releases/"), let bin = path.range(of: "/bin/", options: .backwards), bin.lowerBound > range.upperBound {
                bundleFiles = String(path[..<bin.lowerBound])
            } else {
                bundleFiles = executable.path
            }
            // A fresh state directory avoids touching user history; prepare links only the CLI's own auth file in place.
            environment = ["HOME=\(scratchPath)", "CODEX_HOME=\(scratchPath)/.codex"]
        case .opencode:
            context = scratchPath
            authenticationFile = scratchPath
            bundleFiles = executable.path
            // Setting the global config dir to cwd also stops V2's ancestor config walk.
            environment = ["HOME=\(scratchPath)", "OPENCODE_CONFIG_DIR=\(scratchPath)", "OPENCODE_DISABLE_FREE_MODELS=1"]
        case .pi(let profile):
            guard executable == profile.executable.url, arguments == PiProfile.arguments else { return nil }
            context = scratchPath
            authenticationFile = profile.auth.path
            bundleFiles = profile.package.appending(path: "dist/bundle").path
            runtime = profile.node.url.path
            entry = [executable.path]
            extraParameters = ["-D", "CAM_PI_PACKAGE=\(profile.package.path)/package.json",
                               "-D", "CAM_PI_AUTHLOCK=\(profile.auth.path).lock"]
            textEncodingPath = scratchPath + "/.CFUserTextEncoding"
            environment = ["HOME=\(scratchPath)", "NODE_DISABLE_COMPILE_CACHE=1"]
        }
        guard ![home, context, bundleFiles, authenticationFile, scratchPath].contains(where: { $0.contains("\u{0}") }) else { return nil }
        return ("/usr/bin/sandbox-exec", extraParameters + ["-D", "CAM_EXEC=\(runtime)", "-D", "CAM_BUNDLE=\(bundleFiles)",
                                          "-D", "CAM_WORK=\(scratchPath)", "-D", "CAM_AUTH=\(authenticationFile)",
                                          "-D", "CAM_KEYCHAIN=\(home)/Library/Keychains",
                                          "-D", "CAM_SECPREFS=\(home)/Library/Preferences/com.apple.security.plist",
                                          "-D", "CAM_CFTEXT=\(textEncodingPath)",
                                          "-p", Self.sandbox + Self.extraSandbox(for: self), runtime] + entry + arguments,
                environment + ["TMPDIR=\(scratchPath)", "PATH=/usr/bin:/bin", "LANG=en_US.UTF-8"])
    }

    private static let sandbox = """
        (version 1)
        (allow default)
        (deny process-exec)
        (allow process-exec (literal (param "CAM_EXEC")))
        (deny network-inbound)
        (deny network-bind)
        (deny file-read-data)
        (allow file-read-data
            (literal (param "CAM_EXEC")) (literal (param "CAM_AUTH"))
            (subpath (param "CAM_WORK")) (subpath (param "CAM_BUNDLE"))
            (subpath "/System") (subpath "/usr/lib") (subpath "/usr/share")
            (subpath "/Library/Apple/System") (subpath "/private/var/db/dyld")
            (subpath "/private/var/db/timezone") (subpath "/private/var/db/mds/messages/501")
            (subpath "/Library/Preferences/Logging") (subpath "/private/etc")
            (literal "/") (literal "/dev/null") (literal "/dev/zero") (literal "/dev/random") (literal "/dev/urandom")
            (literal "/dev/autofs_nowait") (literal "/dev/dtracehelper") (literal (param "CAM_CFTEXT")))
        (deny file-write*)
        (allow file-write* (subpath (param "CAM_WORK")) (literal "/dev/null"))
        """

    private static let claudeSandbox = """

        (allow process-exec (literal "/usr/bin/security"))
        (allow file-read-data (literal "/usr/bin/security")
            (subpath (param "CAM_KEYCHAIN")) (literal (param "CAM_SECPREFS")))
        """

    private static func extraSandbox(for profile: Self) -> String {
        switch profile {
        case .claude: claudeSandbox
        case .codex: ""
        case .opencode: "\n(deny process-fork)"
        case .pi:
            """

            (deny process-fork)
            (allow file-read-data (literal (param "CAM_PI_PACKAGE")) (subpath (param "CAM_PI_AUTHLOCK")))
            (allow file-write* (subpath (param "CAM_PI_AUTHLOCK")))
            """
        }
    }
}
