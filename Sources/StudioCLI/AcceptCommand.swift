import Darwin
import Foundation
import StudioCore
import StudioProject

/// Prepares a saved-target request and redeems an app grant over the original local connection.
package enum AcceptCommand {
    package static func run(arguments: [String], releasedStyles: Set<SceneStyle> = []) -> Envelope {
        let box = CompletionBox()
        Task.detached(priority: .userInitiated) {
            box.finish(await execute(arguments, releasedStyles: releasedStyles))
        }
        return box.wait()
    }

    private struct Arguments: Sendable {
        let path: String
        let episode: UUID
        let shot: UUID
        let base: UUID
        let token: UUID
        let source: String
    }

    package static func execute(_ arguments: [String], releasedStyles: Set<SceneStyle> = [],
                                endpoint: SceneApprovalEndpoint? = nil,
                                preflightLimit: Duration = .seconds(30), stdin: Int32 = STDIN_FILENO) async -> Envelope {
        let start = ContinuousClock.now
        let limit = min(preflightLimit, .seconds(30))
        let end = start + limit
        let deadline = CLIPath.Deadline(start: start, limit: limit)
        let request: SceneApprovalRequestMessage
        do {
            request = try await prepare(try parse(arguments), styles: releasedStyles, deadline: deadline,
                                        until: end, stdin: stdin)
            try deadline.check()
            try Task.checkCancellation()
        } catch let failure as SceneCommands.Failure {
            return .failure(failure.code)
        } catch let issue as SceneProjectContext.Issue {
            return .failure(SceneCommands.code(for: issue))
        } catch let failure as SceneCandidate.Failure {
            return SceneCommands.candidateFailure(failure.report)
        } catch let issue as CLIPath.Issue {
            return SceneCommands.failure(for: issue)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch {
            return .failure(.ioFailure)
        }

        let socket: SceneApprovalSocket
        do {
            socket = try await (endpoint ?? SceneApprovalEndpoint.currentLogin()).connect(until: end)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch SceneApprovalSocketError.deadline {
            return .failure(.deadlineExceeded)
        } catch {
            return .failure(.appUnavailable)
        }
        let envelope = await exchange(request, socket: socket, requestDeadline: end)
        await socket.close()
        return envelope
    }

    private static func parse(_ arguments: [String]) throws -> Arguments {
        guard let path = arguments.first, !path.isEmpty, !path.hasPrefix("--") else {
            throw SceneCommands.Failure(.usage)
        }
        let known: Set<String> = ["--episode", "--shot", "--base", "--expect-token", "--scene"]
        var values: [String: String] = [:]
        var index = 1
        while index < arguments.count {
            let flag = arguments[index]
            guard known.contains(flag), values[flag] == nil else { throw SceneCommands.Failure(.usage) }
            guard index + 1 < arguments.count, !arguments[index + 1].isEmpty,
                  !arguments[index + 1].hasPrefix("--") else { throw SceneCommands.Failure(.invalidInput) }
            values[flag] = arguments[index + 1]
            index += 2
        }

        guard Set(values.keys) == known, let source = values["--scene"] else {
            throw SceneCommands.Failure(.usage)
        }
        func id(_ flag: String) throws -> UUID {
            guard let string = values[flag], let value = UUID(uuidString: string) else {
                throw SceneCommands.Failure(.invalidInput)
            }
            return value
        }
        return try .init(path: path, episode: id("--episode"), shot: id("--shot"), base: id("--base"),
                         token: id("--expect-token"), source: source)
    }

    private static func prepare(_ args: Arguments, styles: Set<SceneStyle>, deadline: CLIPath.Deadline,
                                until end: ContinuousClock.Instant, stdin: Int32) async throws -> SceneApprovalRequestMessage {
        try deadline.check()
        try Task.checkCancellation()
        let (results, continuation) = AsyncThrowingStream<SceneApprovalRequestMessage, any Error>.makeStream()
        // The preflight can wait in Foundation file coordination. The CLI deadline still bounds
        // what the caller waits for, and the detached read can never initiate a broker interaction.
        let worker = Task.detached {
            do {
                let data = try CLIPath.readInput(args.source, deadline: deadline, stdin: stdin)
                let request = try SceneCommands.withValidatedPackage(args.path, deadline: deadline) { url, directory in
                    let saved = try SceneProjectContext.read(from: url, admittedDirectory: directory,
                                                             episodeID: args.episode, shotID: args.shot,
                                                             releasedStyles: styles)
                    let target = saved.target
                    guard target.baseRevisionID == args.base, target.saveToken == args.token else {
                        throw SceneCommands.Failure(.staleBase)
                    }
                    let candidate = try SceneCandidate.validate(data, in: saved)
                    return SceneApprovalRequestMessage(
                        requestID: UUID(), packagePath: url.path, projectID: target.projectID,
                        episodeID: target.episodeID, shotID: args.shot, baseRevisionID: target.baseRevisionID,
                        saveToken: target.saveToken, sceneDigest: candidate.sceneDigest,
                        sceneBase64: candidate.bytes.base64EncodedString())
                }
                continuation.yield(request)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        let timeout = Task {
            do {
                try await ContinuousClock().sleep(until: end)
                continuation.finish(throwing: CLIPath.Issue.deadlineExceeded)
            } catch is CancellationError {}
        }
        defer {
            worker.cancel()
            timeout.cancel()
        }
        var iterator = results.makeAsyncIterator()
        guard let result = try await iterator.next() else { throw CancellationError() }
        return result
    }

    private static func exchange(_ request: SceneApprovalRequestMessage, socket: SceneApprovalSocket,
                                 requestDeadline: ContinuousClock.Instant) async -> Envelope {
        let requestFrame: Data
        do { requestFrame = try SceneApprovalProtocol.encode(.request(request)) }
        catch { return .failure(.invalidInput) }
        do {
            try await socket.send(requestFrame, until: requestDeadline)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch SceneApprovalSocketError.deadline {
            return .failure(.deadlineExceeded)
        } catch {
            return .failure(.appUnavailable)
        }

        let first: SceneApprovalServerMessage
        let grantDeadline: ContinuousClock.Instant
        do {
            let deadline = ContinuousClock.now + .seconds(120)
            guard let frame = try await socket.receive(until: deadline) else { return .failure(.appUnavailable) }
            grantDeadline = ContinuousClock.now + .seconds(15)
            first = try SceneApprovalProtocol.decodeServer(frame)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch SceneApprovalSocketError.deadline {
            return .failure(.confirmationExpired)
        } catch SceneApprovalProtocol.Refusal.version {
            return .failure(.appUnavailable)
        } catch is SceneApprovalSocketError {
            return .failure(.appUnavailable)
        } catch {
            return .failure(.confirmationInvalid)
        }

        switch first {
        case let .result(result):
            guard result.requestID == request.requestID, case .failure = result.result else {
                return .failure(.confirmationInvalid)
            }
            return result.envelope
        case let .grant(grant):
            // A terminal reply cannot already be queued before redemption.
            guard grant.requestID == request.requestID, await socket.isIdle() else { return .failure(.confirmationInvalid) }
            return await redeem(grant, request: request, socket: socket, until: grantDeadline)
        }
    }

    private static func redeem(_ grant: SceneApprovalGrantMessage, request: SceneApprovalRequestMessage,
                               socket: SceneApprovalSocket, until deadline: ContinuousClock.Instant) async -> Envelope {
        do {
            let frame = try SceneApprovalProtocol.encode(.redeem(.init(requestID: request.requestID, token: grant.token)))
            try await socket.send(frame, until: deadline)
        } catch SceneApprovalSocketError.transmissionStarted {
            return .failure(.acceptanceUnconfirmed)
        } catch is CancellationError {
            return .failure(.cancelled)
        } catch SceneApprovalSocketError.deadline {
            return .failure(.confirmationExpired)
        } catch {
            return .failure(.confirmationInvalid)
        }

        // After any redemption transmission, only a valid terminal result can confirm the outcome.
        do {
            let deadline = ContinuousClock.now + .seconds(120)
            guard let frame = try await socket.receive(until: deadline),
                  case let .result(result) = try SceneApprovalProtocol.decodeServer(frame),
                  result.requestID == request.requestID else { return .failure(.acceptanceUnconfirmed) }
            if case let .success(outcome) = result.result {
                guard (outcome.revisionID == request.baseRevisionID) == (outcome.outcome == "noChange") else {
                    return .failure(.acceptanceUnconfirmed)
                }
            }
            return result.envelope
        } catch {
            return .failure(.acceptanceUnconfirmed)
        }
    }
}
