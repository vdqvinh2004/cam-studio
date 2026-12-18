#if DEBUG
import Foundation

/// DEBUG-only QA seam (T084): when `CAMSTUDIO_QA_FAKE_PROVIDER` names an executable, the Claude scene route
/// resolves to that fake child. The child gets the prompt on stdin and prints one scene JSON on stdout.
/// It never exists in release builds; `scripts/check-release-scene.py` fails the release if it does.
public enum QAFakeProvider {
    public static let variable = "CAMSTUDIO_QA_FAKE_PROVIDER"
    static let version = "1.2.3"

    public static var executableURL: URL? {
        ProcessInfo.processInfo.environment[variable].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
    }

    public static var route: ProviderRoute { ProviderRoute(provider: .claude, capability: .scene)! }

    /// Ready status for the fake route, bound to the fake child's real identity.
    public static func status() -> ProviderRouteStatus? {
        guard let url = executableURL, let executable = ExecutableIdentity.inspect(url) else { return nil }
        return ProviderRouteStatus(route: route, availability: .ready, reason: .none, version: version,
                                   cliIdentity: ProviderCLIIdentity(executable: executable, version: version))
    }

    /// Consumes the claim like the real runner, then runs the fake child and returns its stdout.
    public static func run(_ operation: ProviderOperation, consent: ProviderConsent) async -> Result<Data, ProviderFailure> {
        guard let url = executableURL, let executable = ExecutableIdentity.inspect(url),
              consent.consume(for: operation, executable: executable) else { return .failure(.denied) }
        consent.reportSpawned()
        return await Task.detached { () -> Result<Data, ProviderFailure> in
            let process = Process()
            process.executableURL = url
            let input = Pipe(), output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            do { try process.run() } catch { return .failure(.providerUnavailable) }
            input.fileHandleForWriting.write(Data(operation.prompt.utf8))
            try? input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 ? .success(data) : .failure(.providerUnavailable)
        }.value
    }
}
#endif
