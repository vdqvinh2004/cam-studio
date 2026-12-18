import Foundation

/// OpenCode V2 config: a single-step primary agent with no tool or integration permissions.
/// This is an offline profile, not authority to open the user's signed-in database or spawn a server.
enum OpenCodeProfile {
    static let arguments = ["run", "--standalone", "--format", "json", "--model", "opencode-go/kimi-k3",
                            "--agent", "camstudio", "--title", "CamStudio", "--archived"]

    private static let configuration = #"""
        {
          "default_agent": "camstudio",
          "agents": {"camstudio": {"mode": "primary", "steps": 1,
            "permissions": [{"action": "*", "resource": "*", "effect": "deny"}]}},
          "policies": [
            {"action": "provider.use", "resource": "*", "effect": "deny"},
            {"action": "provider.use", "resource": "opencode-go", "effect": "allow"},
            {"action": "tool.use", "resource": "*", "effect": "deny"},
            {"action": "mcp.use", "resource": "*", "effect": "deny"},
            {"action": "skill.use", "resource": "*", "effect": "deny"},
            {"action": "plugin.use", "resource": "*", "effect": "deny"},
            {"action": "websearch.use", "resource": "*", "effect": "deny"}
          ],
          "plugins": [], "mcp": {"servers": {}}, "lsp": false, "formatter": false,
          "snapshots": false, "share": "disabled", "update": "disable"
        }
        """#

    static func prepare(_ scratch: URL) -> ProviderFailure? {
        do {
            try Data(configuration.utf8).write(to: scratch.appending(path: "opencode.json"), options: .withoutOverwriting)
            return nil
        } catch { return .providerUnavailable }
    }
}
