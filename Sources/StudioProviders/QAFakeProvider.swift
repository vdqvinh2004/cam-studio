#if DEBUG
import Foundation

public enum QAFakeProvider {
    private static let executable = ExecutableIdentity.inspect(URL(filePath: "/bin/zsh"))!

    public static func status() -> ProviderRouteStatus {
        let route = ProviderRoute(provider: .claude, capability: .scene)!
        let identity = ProviderCLIIdentity(executable: executable, version: "1.2.3")
        return ProviderRouteStatus(route: route, availability: .ready, reason: .none, version: identity.version,
                                   cliIdentity: identity)
    }

    public static func consume(_ operation: ProviderOperation, consent: ProviderConsent) -> Bool {
        guard consent.consume(for: operation, executable: executable) else { return false }
        consent.reportSpawned()
        return true
    }
}
#endif
