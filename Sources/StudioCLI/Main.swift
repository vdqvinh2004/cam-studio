import Foundation
import StudioCore
import StudioProject

@main
struct StudioCLI {
    static func main() {
        exit(CLIDispatch.run(arguments: Array(CommandLine.arguments.dropFirst())))
    }
}

package enum CLIDispatch {
    package typealias Handler = ([String]) throws -> Envelope

    private struct Route {
        let key: String
        let arguments: [String]
    }

    package static func run(arguments: [String],
                            handlers: [String: Handler]? = nil,
                            releasedStyles: Set<SceneStyle> = [],
                            stdout: (Data) -> Void = { FileHandle.standardOutput.write($0) },
                            stderr: (String) -> Void = { FileHandle.standardError.write(Data($0.utf8)) }) -> Int32 {
        guard let route = route(arguments: arguments) else {
            return finish(.failure(.usage), stdout: stdout, stderr: stderr)
        }
        let envelope: Envelope
        if let handlers {
            guard let handler = handlers[route.key] else {
                return finish(.failure(.internalFailure), stdout: stdout, stderr: stderr)
            }
            do {
                envelope = try handler(route.arguments)
            } catch {
                envelope = .failure(.internalFailure)
            }
        } else {
            do {
                envelope = try dispatch(route, releasedStyles: releasedStyles)
            } catch {
                envelope = .failure(.internalFailure)
            }
        }
        return finish(envelope, oversizeCode: route.key == "context" ? .invalidPackage : .internalFailure,
                      stdout: stdout, stderr: stderr)
    }

    /// Wires implemented v1 commands; unwired routes return an honest internal failure until joined.
    private static func dispatch(_ route: Route, releasedStyles: Set<SceneStyle>) throws -> Envelope {
        switch route.key {
        case "context":
            return ContextCommand.context(route.arguments, releasedStyles: releasedStyles)
        case "scene schema":
            return ContextCommand.schema(route.arguments)
        case "scene validate":
            return SceneCommands.validate(route.arguments, releasedStyles: releasedStyles)
        case "scene lint":
            return SceneCommands.lint(route.arguments, releasedStyles: releasedStyles)
        case "render preview":
            return PreviewCommand.run(arguments: route.arguments, releasedStyles: releasedStyles)
        default:
            return .failure(.internalFailure)
        }
    }

    private static func route(arguments: [String]) -> Route? {
        guard arguments.first == "--json", arguments.count >= 2 else { return nil }
        let rest = Array(arguments.dropFirst())
        switch rest[0] {
        case "context":
            return Route(key: "context", arguments: Array(rest.dropFirst()))
        case "scene":
            guard rest.count >= 2, ["schema", "validate", "lint", "accept"].contains(rest[1]) else { return nil }
            return Route(key: "scene \(rest[1])", arguments: Array(rest.dropFirst(2)))
        case "render":
            guard rest.count >= 2, rest[1] == "preview" else { return nil }
            return Route(key: "render preview", arguments: Array(rest.dropFirst(2)))
        default:
            return nil
        }
    }

    private static func finish(_ envelope: Envelope, oversizeCode: CommandCode = .internalFailure,
                               stdout: (Data) -> Void, stderr: (String) -> Void) -> Int32 {
        let output = envelope.output(oversizeCode: oversizeCode)
        stdout(output.data)
        if let code = output.errorCode {
            stderr("camstudio: \(code.rawValue)\n")
        }
        return output.exit
    }
}
