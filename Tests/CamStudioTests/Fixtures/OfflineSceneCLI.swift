import Foundation
import StudioCore
import Testing
@testable import StudioProviders
@testable import CamStudio

final class Review4OperationLog: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [ProviderOperation] = []

    func add(_ operation: ProviderOperation) {
        lock.lock(); values.append(operation); lock.unlock()
    }

    var operations: [ProviderOperation] {
        lock.lock(); defer { lock.unlock() }
        return values
    }
}

struct OfflineSceneCLI {
    let root: URL
    let process: ProviderProcess
    let authoring: SceneAuthoring
    let route: ProviderRoute
    let identity: ProviderCLIIdentity
    let authorization: ProviderAuthorization
    let countURL: URL

    private static func codexEnvelope(_ text: String) throws -> String {
        func record(_ fields: [String: Any]) throws -> String {
            let data = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self) + "\n"
        }
        return try record(["type": "thread.started", "thread_id": "fixture-thread"])
            + record(["type": "turn.started"])
            + record(["type": "item.completed", "item": ["id": "1", "type": "agent_message", "text": text]])
            + record(["type": "turn.completed",
                      "usage": ["input_tokens": 1, "cached_input_tokens": 0, "output_tokens": 1]])
    }

    static func make(draft: String, repair: String? = nil, revise: String? = nil) async throws -> OfflineSceneCLI {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let count = root.appending(path: "scene-calls")
            let probe = root.appending(path: "probe.jsonl")
            let draftReply = root.appending(path: "draft.jsonl")
            let repairReply = root.appending(path: "repair.jsonl")
            let reviseReply = root.appending(path: "revise.jsonl")
            let fallback = draft
            try Data(try codexEnvelope(ProviderQualificationService.probeSceneJSON).utf8).write(to: probe)
            try Data(try codexEnvelope(draft).utf8).write(to: draftReply)
            try Data(try codexEnvelope(repair ?? fallback).utf8).write(to: repairReply)
            try Data(try codexEnvelope(revise ?? fallback).utf8).write(to: reviseReply)
            let scriptPath = root.appending(path: "fake-scene-cli")
            let script = """
            #!/bin/sh
            prompt=$(/bin/cat)
            case "$prompt" in
              *"Return exactly this JSON object"*) /bin/cat '\(probe.path)' ;;
              *"Repair the previous scene"*)
                printf 'repair\\n' >> '\(count.path)'
                /bin/cat '\(repairReply.path)'
                ;;
              *"Revise the previous scene"*)
                printf 'revise\\n' >> '\(count.path)'
                /bin/cat '\(reviseReply.path)'
                ;;
              *"You write ONE SceneV1"*)
                printf 'draft\\n' >> '\(count.path)'
                /bin/cat '\(draftReply.path)'
                ;;
              *) exit 1 ;;
            esac
            """
            try Data((script + "\n").utf8).write(to: scriptPath)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptPath.path)
            let child = try #require(ExecutableIdentity.inspect(scriptPath))
            let process = ProviderProcess(storage: root)
            let service = ProviderQualificationService(process: process, testExecutable: child, version: "0.179.0")
            let route = try #require(ProviderRoute(provider: .codex, capability: .scene))
            let base = ProviderAuthorization(route: route, termsRead: true, enabled: true, paidFallbackDisabled: true)
            let request = try await service.prepare(route, authorization: base).get()
            _ = try await service.qualify(request, authorization: base,
                                          consent: ProviderConsent(approving: request.operation)).get()
            let authorization = ProviderAuthorization(route: route, termsRead: true, enabled: true,
                                                      paidFallbackDisabled: true, cliIdentity: request.identity)
            let authoring = SceneAuthoring(process: process, testExecutable: child, version: "0.179.0")
            return OfflineSceneCLI(root: root, process: process, authoring: authoring, route: route,
                                   identity: request.identity, authorization: authorization, countURL: count)
        } catch {
            try? FileManager.default.removeItem(at: root)
            throw error
        }
    }

    func clean() { try? FileManager.default.removeItem(at: root) }

    func sceneCallCount() -> Int {
        guard let text = try? String(contentsOf: countURL, encoding: .utf8) else { return 0 }
        return text.split(separator: "\n").count
    }

    func client(_ log: Review4OperationLog? = nil) -> ReviewProviderClient {
        let authoring = self.authoring
        return ReviewProviderClient(
            plan: { _, _, _, _, _ in .failure(.denied) },
            still: { _, _, _, _ in .failure(.denied) },
            sceneDraft: { operation, batch, authorization, progress in
                log?.add(operation)
                return await authoring.sceneDraft(operation, batch: batch, authorization: authorization, progress: progress)
            },
            sceneRepair: { operation, batch, authorization, progress in
                log?.add(operation)
                return await authoring.sceneRepair(operation, batch: batch, authorization: authorization, progress: progress)
            },
            sceneRevise: { operation, batch, authorization, progress in
                log?.add(operation)
                return await authoring.sceneRevise(operation, batch: batch, authorization: authorization, progress: progress)
            })
    }
}
