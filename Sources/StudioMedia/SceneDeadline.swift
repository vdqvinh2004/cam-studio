import Foundation
import StudioCore

/// R-03 pre-draw cost gate and cooperative in-process deadlines (FR-005, FR-006, SC-003).
/// A frame runs on an abandoned Worker Task; the caller keeps its own watchdog and returns
/// `deadlineExceeded(node)` without waiting for an uninterruptible Core Graphics call.
public enum SceneDeadline {
    public struct Policy {
        public static let pathCommandLimit = SceneLimits.maxPathCommands
        public static let nodeEstimateMilliseconds = SceneCost.nodeBudgetMilliseconds
        public static let frameEstimateMilliseconds = SceneCost.frameBudgetMilliseconds
        public static let frameEstimateSafetyFactor = SceneCost.frameSafetyFactor
        public static let allowances = Allowances()
    }

    public struct Allowances: Equatable, Sendable {
        public let node: Duration
        public let frame: Duration
        public let shot: Duration

        public init(node: Duration = .seconds(1), frame: Duration = .seconds(2), shot: Duration = .seconds(90)) {
            self.node = node
            self.frame = frame
            self.shot = shot
        }
    }

    public enum Issue: Error, Equatable, Sendable {
        case costOverBudget
        case deadlineExceeded(node: String)
    }

    /// Shared shot clock so a caller can enforce the 90 s hard limit across all frames of a shot.
    public final class ShotClock: @unchecked Sendable {
        let start: ContinuousClock.Instant
        let limit: Duration

        public init(start: ContinuousClock.Instant = .now, limit: Duration = Policy.allowances.shot) {
            self.start = start
            self.limit = limit
        }

        public var elapsed: Duration { start.duration(to: .now) }
        public var isExpired: Bool { elapsed >= limit }
    }

    struct DeadlineClock: Sendable {
        let now: @Sendable () -> ContinuousClock.Instant
        let pause: @Sendable () -> Void

        static let live = DeadlineClock(now: { .now }, pause: { Thread.sleep(forTimeInterval: 0.005) })
    }

    /// Checkpoint passed to the draw closure; the renderer calls `beginNode` before each node/effect.
    public final class Checkpoint: @unchecked Sendable {
        private let lock = NSLock()
        private let allowances: Allowances
        private let clock: DeadlineClock
        private let frameStart: ContinuousClock.Instant
        private let shotStart: ContinuousClock.Instant
        private let shotLimit: Duration
        private var activeNode: String?
        private var activeNodeStart: ContinuousClock.Instant?
        private var cancelled = false

        init(allowances: Allowances, frameStart: ContinuousClock.Instant,
             shotStart: ContinuousClock.Instant, shotLimit: Duration, clock: DeadlineClock) {
            self.allowances = allowances
            self.clock = clock
            self.frameStart = frameStart
            self.shotStart = shotStart
            self.shotLimit = shotLimit
        }

        public var isCancelled: Bool {
            lock.withLock { cancelled }
        }

        public func checkCancellation() throws {
            if isCancelled { throw CancellationError() }
            try Task.checkCancellation()
        }

        public func beginNode(_ id: String) throws {
            let now = clock.now()
            let (wasCancelled, previousNode, previousStart) = lock.withLock {
                (cancelled, activeNode, activeNodeStart)
            }
            if wasCancelled { throw CancellationError() }
            try Task.checkCancellation()
            if let previousNode, let previousStart,
               previousStart.duration(to: now) >= allowances.node {
                throw Issue.deadlineExceeded(node: previousNode)
            }
            if frameStart.duration(to: now) >= allowances.frame {
                throw Issue.deadlineExceeded(node: id)
            }
            if shotStart.duration(to: now) >= shotLimit {
                throw Issue.deadlineExceeded(node: id)
            }
            lock.withLock {
                activeNode = id
                activeNodeStart = now
            }
        }

        public func beginEffect(_ kind: String) throws {
            try beginNode(kind)
        }

        func cancel() {
            lock.withLock { cancelled = true }
        }

        struct Snapshot {
            let activeNode: String?
            let nodeElapsed: Duration?
            let frameElapsed: Duration
            let shotElapsed: Duration
        }

        func snapshot(at now: ContinuousClock.Instant) -> Snapshot {
            lock.withLock {
                Snapshot(activeNode: activeNode,
                         nodeElapsed: activeNodeStart.map { $0.duration(to: now) },
                         frameElapsed: frameStart.duration(to: now),
                         shotElapsed: shotStart.duration(to: now))
            }
        }
    }

    public static func runFrame<T: Sendable>(
        scene: SceneV1,
        allowances: Allowances = Policy.allowances,
        shot: ShotClock? = nil,
        draw: @escaping @Sendable (Checkpoint) async throws -> T
    ) async throws -> T {
        try await runFrame(scene: scene, allowances: allowances, shot: shot, clock: .live, draw: draw)
    }

    static func runFrame<T: Sendable>(
        scene: SceneV1,
        allowances: Allowances = Policy.allowances,
        shot: ShotClock? = nil,
        clock: DeadlineClock,
        draw: @escaping @Sendable (Checkpoint) async throws -> T
    ) async throws -> T {
        guard !SceneCost.estimate(scene).isOverBudget else { throw Issue.costOverBudget }
        let start = clock.now()
        let shotStart = shot?.start ?? start
        let shotLimit = min(allowances.shot, shot?.limit ?? allowances.shot)
        if shotStart.duration(to: start) >= shotLimit {
            throw Issue.deadlineExceeded(node: "shot")
        }
        let checkpoint = Checkpoint(allowances: allowances, frameStart: start,
                                    shotStart: shotStart, shotLimit: shotLimit, clock: clock)
        let coordinator = ContinuationCoordinator<T>()
        let executor = DedicatedExecutor()
        let worker = Task(executorPreference: executor) {
            defer { executor.stop() }
            do {
                coordinator.resolve(.success(try await draw(checkpoint)))
            } catch {
                coordinator.resolve(.failure(error))
            }
        }
        let watchdog = Thread {
            while !coordinator.isResolved {
                let now = clock.now()
                let snapshot = checkpoint.snapshot(at: now)
                if let node = snapshot.activeNode, let elapsed = snapshot.nodeElapsed,
                   elapsed >= allowances.node {
                    checkpoint.cancel()
                    worker.cancel()
                    coordinator.resolve(.failure(Issue.deadlineExceeded(node: node)))
                    return
                }
                if snapshot.frameElapsed >= allowances.frame {
                    checkpoint.cancel()
                    worker.cancel()
                    coordinator.resolve(.failure(Issue.deadlineExceeded(node: snapshot.activeNode ?? "frame")))
                    return
                }
                if snapshot.shotElapsed >= shotLimit {
                    checkpoint.cancel()
                    worker.cancel()
                    coordinator.resolve(.failure(Issue.deadlineExceeded(node: snapshot.activeNode ?? "shot")))
                    return
                }
                clock.pause()
            }
        }
        watchdog.qualityOfService = .userInteractive
        watchdog.start()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                coordinator.install(continuation)
            }
        } onCancel: {
            checkpoint.cancel()
            worker.cancel()
            coordinator.resolve(.failure(CancellationError()))
        }
    }

    private final class DedicatedExecutor: TaskExecutor, SerialExecutor, @unchecked Sendable {
        private let condition = NSCondition()
        private var queue: [UnownedJob] = []
        private var stopped = false
        private var thread: Thread?

        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            condition.lock()
            guard !stopped else {
                condition.unlock()
                return
            }
            queue.append(job)
            condition.broadcast()
            if thread == nil {
                let created = Thread { self.run() }
                created.name = "SceneDeadline.worker"
                created.qualityOfService = .userInteractive
                thread = created
                created.start()
            }
            condition.unlock()
        }

        func asUnownedSerialExecutor() -> UnownedSerialExecutor {
            .init(ordinary: self)
        }

        func stop() {
            condition.lock()
            stopped = true
            condition.broadcast()
            condition.unlock()
        }

        private func run() {
            while true {
                condition.lock()
                while queue.isEmpty && !stopped { condition.wait() }
                if queue.isEmpty && stopped {
                    condition.unlock()
                    return
                }
                let job = queue.removeFirst()
                condition.unlock()
                job.runSynchronously(on: asUnownedSerialExecutor())
            }
        }
    }

    private final class ContinuationCoordinator<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var resolved = false
        private var result: Result<T, any Error>?
        private var continuation: CheckedContinuation<T, any Error>?

        var isResolved: Bool {
            lock.withLock { resolved }
        }

        func install(_ continuation: CheckedContinuation<T, any Error>) {
            let ready = lock.withLock {
                if resolved {
                    return result
                }
                self.continuation = continuation
                return nil
            }
            if let ready {
                continuation.resume(with: ready)
            }
        }

        func resolve(_ value: Result<T, any Error>) {
            let target = lock.withLock {
                guard !resolved else { return nil as CheckedContinuation<T, any Error>? }
                resolved = true
                if let continuation {
                    self.continuation = nil
                    return continuation
                }
                result = value
                return nil
            }
            target?.resume(with: value)
        }
    }
}
