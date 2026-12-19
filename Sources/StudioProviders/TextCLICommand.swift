import Foundation

/// Qualification and creative operations exercise the same vendor command and parser.
enum TextCLICommand {
    static let codexBaseArgs = ["--ask-for-approval", "never", "-c", "web_search=\"disabled\"", "exec", "--json", "--color", "never",
                                "--skip-git-repo-check", "--ephemeral", "--ignore-user-config", "--ignore-rules"]
    static let codexRestrictedArgs = codexBaseArgs + [
        "--sandbox", "read-only", "-c", "forced_login_method=\"chatgpt\"", "-c", "model_provider=\"openai\"",
        "-c", "tools.update_plan.enabled=false", "-c", "tools.experimental_request_user_input.enabled=false",
        "-c", "project_doc_max_bytes=0", "-c", "check_for_update_on_startup=false",
        "--disable", "shell_tool", "--disable", "shell_snapshot", "--disable", "view_image", "--disable", "sleep_tool",
        "--disable", "code_mode", "--disable", "multi_agent", "--disable", "multi_agent_v2", "--disable", "apps",
        "--disable", "hooks"
    ]

    static func run<Candidate: Sendable>(_ process: ProviderProcess, installed: RuntimeInstallation, operation: ProviderOperation,
                                         consent: ProviderConsent, shape: ProviderShape, timeout: Duration? = nil,
                                         progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in },
                                         observe: (@Sendable (ProviderTranscript) -> Void)? = nil,
                                         decode: @escaping @Sendable ([String: Any]) -> Result<Candidate, ProviderFailure>) async
        -> Result<Candidate, ProviderFailure> {
        let provider = operation.route.provider
        return await run(process, installed: installed, operation: operation, consent: consent, schema: shape.schema,
                         timeout: timeout, progress: progress, observe: observe) { transcript in
            Result { () throws(ProviderFailure) -> [String: Any] in
                try payload(from: transcript, provider: provider, shape: shape)
            }.flatMap(decode)
        }
    }

    static func run<Candidate: Sendable>(_ process: ProviderProcess, installed: RuntimeInstallation, operation: ProviderOperation,
                                         consent: ProviderConsent, schema: [String: Any], timeout: Duration? = nil,
                                         progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in },
                                         observe: (@Sendable (ProviderTranscript) -> Void)? = nil,
                                         parse: @escaping @Sendable (ProviderTranscript) -> Result<Candidate, ProviderFailure>) async
        -> Result<Candidate, ProviderFailure> {
        let provider = operation.route.provider
        guard let schema = try? JSONSerialization.data(withJSONObject: schema, options: [.sortedKeys]) else {
            return .failure(.providerUnavailable)
        }
        let command = ProcessCommand(executable: installed.executable, arguments: arguments(for: provider, schema: schema),
                                     native: installed.native, piEventStream: provider == .pi)
        return await process.run(operation, consent: consent, command: command, timeout: timeout, progress: progress, prepare: { scratch in
            if provider == .opencode { return OpenCodeProfile.prepare(scratch) }
            if provider == .pi {
                if case .pi(let profile) = installed.native { return profile.prepare(scratch) }
                return PiProfile.prepareState(scratch)
            }
            guard provider == .codex else { return nil }
            do {
                try schema.write(to: scratch.appending(path: "schema.json"), options: .withoutOverwriting)
                guard installed.native == .codex else { return nil }
                let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath()
                let state = scratch.appending(path: ".codex", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: state, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                try FileManager.default.createSymbolicLink(at: state.appending(path: "auth.json"),
                                                           withDestinationURL: home.appending(path: ".codex/auth.json"))
                return nil
            } catch { return .providerUnavailable }
        }, finish: { transcript, _ in
            observe?(transcript)
            return parse(transcript)
        })
    }

    static func arguments(for provider: ProviderVendor, schema: Data) -> [String] {
        switch provider {
        case .claude:
            ["-p", "--input-format", "text", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
             "--no-session-persistence", "--safe-mode", "--restricted", "--setting-sources", "", "--strict-mcp-config",
             "--mcp-config", "{\"mcpServers\":{}}", "--tools", "", "--disable-slash-commands", "--no-chrome",
             "--permission-mode", "dontAsk", "--permission-prompts", "none", "--settings",
             "{\"forceLoginMethod\":\"claudeai\",\"disableAllHooks\":true,\"disableClaudeAiConnectors\":true}",
             "--json-schema", String(decoding: schema, as: UTF8.self)]
        case .codex:
            codexRestrictedArgs + ["--disable", "image_generation", "--output-schema", "schema.json", "-"]
        case .opencode: OpenCodeProfile.arguments
        case .pi: PiProfile.arguments
        }
    }

    static func payload(from transcript: ProviderTranscript, provider: ProviderVendor, shape: ProviderShape)
        throws(ProviderFailure) -> [String: Any] {
        let object: [String: Any]
        switch provider {
        case .claude: object = try ProviderTerminal.claude(transcript)
        case .codex:
            guard let text = try ProviderTerminal.codex(transcript, still: false).finalText else { throw .invalidOutput }
            object = try ProviderJSON.object(Data(text.utf8))
        case .opencode: object = try ProviderJSON.object(Data(ProviderTerminal.openCode(transcript).utf8))
        case .pi: throw .unsupported
        }
        if let failure = shape.violation(object) { throw failure }
        return object
    }
}
