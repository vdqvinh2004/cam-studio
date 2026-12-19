import Foundation
import StudioCLI
import StudioCore
import StudioProject
import Testing

@Suite struct EnvelopeTests {
    private struct LintResult: Encodable {
        struct Validation: Encodable {
            let issues: [String] = []
        }

        let sceneDigest: String
        let validation = Validation()
    }

    private struct OversizedResult: Encodable {
        let text: String
    }

    private struct LeakyError: Error, CustomStringConvertible {
        var description: String { "secret-project-text candidate-bytes" }
    }

    private static let digest = String(repeating: "a", count: 64)

    @Test func successEnvelopeMatchesGolden() throws {
        let envelope = Envelope.success(LintResult(sceneDigest: Self.digest))
        let expected = #"{"ok":true,"result":{"sceneDigest":"\#(Self.digest)","validation":{"issues":[]}},"schema":"camstudio.v1"}"# + "\n"
        #expect(String(decoding: envelope.encoded(), as: UTF8.self) == expected)
    }

    @Test func failureEnvelopeMatchesGoldenWithNullLimit() throws {
        let issue = ValidationReport.Issue(reason: .outOfRange, path: "nodes[2].x", limit: nil)
        let envelope = Envelope.failure(.invalidScene, issues: [issue])
        let expected = #"{"error":{"code":"invalidScene","exit":3,"issues":[{"limit":null,"path":"$.nodes[2].x","rule":"outOfRange"}],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n"
        #expect(String(decoding: envelope.encoded(), as: UTF8.self) == expected)
    }

    @Test func everyClosedCommandCodeHasItsTableExit() throws {
        let expected: [String: Int] = [
            "ioFailure": 1, "internalFailure": 1, "acceptanceUnconfirmed": 1,
            "usage": 2, "invalidInput": 2, "unsafePath": 2,
            "invalidScene": 3,
            "staleBase": 4,
            "unsupportedPackage": 5, "invalidPackage": 5, "missingEpisode": 5, "missingShot": 5,
            "noAcceptedScene": 5, "unavailableEdition": 5, "styleUnavailable": 5,
            "destinationExists": 5, "appUnavailable": 5, "documentNotOpen": 5,
            "documentBlocked": 5, "confirmationDenied": 5, "confirmationExpired": 5,
            "confirmationInvalid": 5,
            "cancelled": 6, "deadlineExceeded": 6,
        ]
        #expect(Set(expected.keys) == Set(CommandCode.allCases.map(\.rawValue)))
        for (raw, exit) in expected {
            let code = try #require(CommandCode(rawValue: raw))
            #expect(code.exit == exit)
            let error = CommandError(code: code)
            #expect(error.exit == exit)
            #expect(error.issues.isEmpty)
            #expect(!error.issuesTruncated)
            let text = String(decoding: Envelope.failure(error).encoded(), as: UTF8.self)
            #expect(text == #"{"error":{"code":"\#(raw)","exit":\#(exit),"issues":[],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n")
        }
    }

    @Test func issuesAreSanitizedToKnownSchemaPaths() throws {
        let cases: [(raw: String, sanitized: String)] = [
            ("", "$"),
            ("version", "$.version"),
            ("style", "$.style"),
            ("palette[3]", "$.palette[3]"),
            ("background.top", "$.background.top"),
            ("camera[0].ease", "$.camera[0].ease"),
            ("effects[0].amount", "$.effects[0].amount"),
            ("nodes[2].x", "$.nodes[2].x"),
            ("nodes[0].anim[1].keys[0][1]", "$.nodes[0].anim[1].keys[0][1]"),
            ("nodes[0].slot.id", "$.nodes[0].slot.id"),
            ("nodes[0].rows[2]", "$.nodes[0].rows[2]"),
            ("nodes[0].pts[0][1]", "$.nodes[0].pts[0][1]"),
            ("nodes[0].d[2][3]", "$.nodes[0].d[2][3]"),
            ("secretTopLevel", "$"),
            ("nodes[0].secretKey", "$.nodes[0]"),
            ("nodes[0].colors.@", "$.nodes[0].colors"),
            ("nodes[0].colors.x", "$.nodes[0].colors"),
            ("secret.deep", "$"),
            ("nodes[0].x.extra", "$.nodes[0].x"),
            ("nodes[0].anim[0].secret", "$.nodes[0].anim[0]"),
        ]
        for entry in cases {
            let issue = Issue(ValidationReport.Issue(reason: .outOfRange, path: entry.raw, limit: nil))
            #expect(issue.path == entry.sanitized, "path for \(entry.raw)")
            #expect(issue.rule == "outOfRange")
            #expect(issue.limit == nil)
        }
    }

    @Test func errorEnvelopeNeverEmitsUnknownKeyOrValue() throws {
        let report = ValidationReport(issues: [
            .init(reason: .unknownKey, path: "nodes[0].secretKey", limit: nil),
            .init(reason: .badColor, path: "nodes[0].colors.@evil", limit: 3),
        ])
        let envelope = Envelope.failure(.invalidScene, issues: report.issues)
        let text = String(decoding: envelope.encoded(), as: UTF8.self)
        #expect(!text.contains("secretKey"))
        #expect(!text.contains("@evil"))
        #expect(text.contains(#""limit":3"#))
        #expect(text.contains(#""path":"$.nodes[0]""#))
        #expect(text.contains(#""path":"$.nodes[0].colors""#))
    }

    @Test func commandErrorCapsIssuesAt64InOrder() throws {
        var raw: [ValidationReport.Issue] = []
        for index in 0..<70 {
            raw.append(ValidationReport.Issue(reason: .outOfRange, path: "nodes[\(index)].x", limit: index))
        }
        let error = CommandError(code: .invalidScene, issues: raw)
        #expect(error.issues.count == 64)
        #expect(error.issuesTruncated)
        #expect(error.issues[0].path == "$.nodes[0].x")
        #expect(error.issues[0].limit == 0)
        #expect(error.issues[63].path == "$.nodes[63].x")
        #expect(error.issues[63].limit == 63)

        let exact = CommandError(code: .invalidScene, issues: Array(raw.prefix(64)))
        #expect(exact.issues.count == 64)
        #expect(!exact.issuesTruncated)
    }

    @Test func oversizedSuccessBecomesClassifiedFailure() throws {
        let big = OversizedResult(text: String(repeating: "a", count: Envelope.maxOutputBytes))
        let nonContext = Envelope.success(big).encoded()
        #expect(nonContext.count <= Envelope.maxOutputBytes)
        #expect(String(decoding: nonContext, as: UTF8.self)
            == #"{"error":{"code":"internalFailure","exit":1,"issues":[],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n")

        let context = Envelope.success(big).encoded(oversizeCode: .invalidPackage)
        #expect(context.count <= Envelope.maxOutputBytes)
        #expect(String(decoding: context, as: UTF8.self)
            == #"{"error":{"code":"invalidPackage","exit":5,"issues":[],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n")
    }

    @Test func dispatchRequiresLeadingJSONAndKnownCommand() {
        let invocations: [[String]] = [
            [],
            ["context", "package-path"],
            ["--json"],
            ["--json", "bogus", "secret-argument"],
            ["--json", "scene"],
            ["--json", "scene", "bogus", "secret-argument"],
            ["--json", "render"],
            ["--json", "render", "bogus", "secret-argument"],
        ]
        for arguments in invocations {
            var output = Data()
            var diagnostics = ""
            let status = CLIDispatch.run(arguments: arguments, stdout: { output.append($0) }, stderr: { diagnostics += $0 })
            #expect(status == 2, "status for \(arguments)")
            #expect(String(decoding: output, as: UTF8.self)
                == #"{"error":{"code":"usage","exit":2,"issues":[],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n")
            #expect(diagnostics == "camstudio: usage\n")
            #expect(!diagnostics.contains("secret-argument"))
        }
    }

    @Test func dispatchRoutesEachV1CommandToItsHandler() throws {
        let routes: [(arguments: [String], key: String, forwarded: [String])] = [
            (["--json", "context", "pkg", "--episode", "id"], "context", ["pkg", "--episode", "id"]),
            (["--json", "scene", "schema", "--spec"], "scene schema", ["--spec"]),
            (["--json", "scene", "validate", "pkg", "--shot", "id"], "scene validate", ["pkg", "--shot", "id"]),
            (["--json", "scene", "lint", "pkg", "--shot", "id"], "scene lint", ["pkg", "--shot", "id"]),
            (["--json", "scene", "accept", "pkg", "--base", "id"], "scene accept", ["pkg", "--base", "id"]),
            (["--json", "render", "preview", "pkg", "--out", "out.png"], "render preview", ["pkg", "--out", "out.png"]),
        ]
        for route in routes {
            var received: [String]?
            let handlers: [String: CLIDispatch.Handler] = [route.key: { arguments in
                received = arguments
                return .success(LintResult(sceneDigest: Self.digest))
            }]
            var output = Data()
            var diagnostics = ""
            let status = CLIDispatch.run(arguments: route.arguments, handlers: handlers,
                                         stdout: { output.append($0) }, stderr: { diagnostics += $0 })
            #expect(status == 0)
            #expect(received == route.forwarded)
            #expect(!output.isEmpty)
            #expect(diagnostics.isEmpty)
        }
    }

    @Test func dispatchReportsGoldenStatusForEveryFailureCode() throws {
        for code in CommandCode.allCases {
            let handler: CLIDispatch.Handler = { _ in .failure(code) }
            var output = Data()
            var diagnostics = ""
            let status = CLIDispatch.run(arguments: ["--json", "context", "secret-package-path"],
                                         handlers: ["context": handler],
                                         stdout: { output.append($0) }, stderr: { diagnostics += $0 })
            #expect(status == Int32(code.exit))
            #expect(String(decoding: output, as: UTF8.self) == String(decoding: Envelope.failure(code).encoded(), as: UTF8.self))
            #expect(diagnostics == "camstudio: \(code.rawValue)\n")
            #expect(!diagnostics.contains("secret-package-path"))
            #expect(!String(decoding: output, as: UTF8.self).contains("secret-package-path"))
        }
    }

    @Test func dispatchedThrowIsRedactedAsInternalFailure() throws {
        let handler: CLIDispatch.Handler = { _ in throw LeakyError() }
        var output = Data()
        var diagnostics = ""
        let status = CLIDispatch.run(arguments: ["--json", "scene", "validate", "secret-package-path"],
                                     handlers: ["scene validate": handler],
                                     stdout: { output.append($0) }, stderr: { diagnostics += $0 })
        #expect(status == 1)
        #expect(String(decoding: output, as: UTF8.self)
            == #"{"error":{"code":"internalFailure","exit":1,"issues":[],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n")
        #expect(diagnostics == "camstudio: internalFailure\n")
        #expect(!diagnostics.contains("secret"))
        #expect(!String(decoding: output, as: UTF8.self).contains("secret"))
    }

    @Test func subprocessPrintsOneEnvelopeAndExitsWithStatus() throws {
        let binary = try Self.cliBinary()
        let process = Process()
        process.executableURL = binary
        process.arguments = ["--json", "unknown", "secret-value"]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        try process.run()
        process.waitUntilExit()
        let output = stdout.fileHandleForReading.readDataToEndOfFile()
        let diagnostics = stderr.fileHandleForReading.readDataToEndOfFile()
        #expect(process.terminationReason == .exit)
        #expect(process.terminationStatus == 2)
        #expect(String(decoding: output, as: UTF8.self)
            == #"{"error":{"code":"usage","exit":2,"issues":[],"issuesTruncated":false},"ok":false,"schema":"camstudio.v1"}"# + "\n")
        #expect(String(decoding: diagnostics, as: UTF8.self) == "camstudio: usage\n")
    }

    private static func cliBinary() throws -> URL {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        for relative in [".build/debug/StudioCLI", ".build/arm64-apple-macosx/debug/StudioCLI"] {
            let candidate = root.appending(path: relative)
            if FileManager.default.isExecutableFile(atPath: candidate.path) { return candidate }
        }
        throw CocoaError(.fileNoSuchFile)
    }
}
