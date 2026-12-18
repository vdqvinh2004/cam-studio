import Darwin
import Foundation
import Testing
@testable import StudioProviders

/// Regression for an intermittent `.busy`: another thread's `posix_spawn` briefly shares our fd table, so closing the
/// admission descriptor alone left the flock held. Sequential attempts on one storage directory must never see `.busy`.
@Test func sequentialAttemptsNeverSeeBusyWhileOtherThreadsSpawnChildren() async throws {
    let files = try FakeProcessDirectory()
    defer { files.clean() }
    let route = ProviderRoute(provider: .claude, capability: .text)!
    let child = try files.script("exec /bin/cat")
    let runner = ProviderProcess(storage: files.root)
    let stop = Atomic()
    let spawners = (0..<4).map { _ in
        Thread {
            while !stop.isSet {
                var pid: pid_t = 0
                var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("/usr/bin/true"), nil]
                if posix_spawn(&pid, "/usr/bin/true", nil, nil, &arguments, environ) == 0 {
                    var status: Int32 = 0
                    waitpid(pid, &status, 0)
                }
                free(arguments[0])
            }
        }
    }
    spawners.forEach { $0.start() }
    defer { stop.set() }
    for _ in 0..<60 {
        let request = ProviderOperation(id: UUID(), baseRevisionID: UUID(), route: route, purpose: .plan, prompt: "x")
        let result = await runner.run(request, consent: ProviderConsent(approving: request),
                                      command: ProcessCommand(executable: child, arguments: []))
        #expect(result.failure != .busy)
    }
}

private final class Atomic: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
