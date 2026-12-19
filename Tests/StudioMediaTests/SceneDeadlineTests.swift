import Foundation
import StudioCore
@testable import StudioMedia
import Testing

// T038 (002-scene-dsl): deadline tests for FR-005, FR-006 and SC-003.
// Policy is fixed by specs/002-scene-dsl/evidence/R-03-decision.md: in-process cooperative cancel,
// no render helper; pre-draw cost gate (node <= 250 ms, frame estimate x 1.5 <= 400 ms); caps include
// 64 path commands; allowances 1 s per node, 2 s hard frame stop, 90 s hard per-shot limit.
//
// The behaviour tests drive SceneV1, SceneCost, SceneDeadline and SceneRenderer, which arrive in
// T012, T015, T025 and T041. Until then they are compiled out with `SCENE_DEADLINE` and carry the
// disabled trait with the same reason; T041 enables them by removing the flag and the disabled
// traits. The fixture checks below run now.

private enum DeadlineFixtures {
    struct NamedScene {
        let name: String
        let data: Data
    }

    static func scene(nodes: [[String: Any]], effects: [[String: Any]] = []) -> Data {
        let object: [String: Any] = [
            "version": 1,
            "style": "motion",
            "palette": ["#112233", "#445566"],
            "background": ["top": "p0", "bottom": "p1"],
            "nodes": nodes,
            "effects": effects,
        ]
        return try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func rect(id: String) -> [String: Any] {
        ["id": id, "kind": "rect", "x": 0, "y": 0, "w": 1, "h": 1, "fill": "p0"]
    }

    static func gradient(id: String) -> [String: Any] {
        ["id": id, "kind": "gradient", "x": 0, "y": 0, "w": 1, "h": 1, "top": "p0", "bottom": "p1"]
    }

    static func polygon(id: String, points: Int) -> [String: Any] {
        let corners: [[Double]] = [[0, 0], [1, 0], [1, 1], [0, 1]]
        let pts: [[Double]] = (0..<points).map { corners[$0 % corners.count] }
        return ["id": id, "kind": "poly", "pts": pts, "fill": "p0"]
    }

    static func path(id: String, commands: Int) -> [String: Any] {
        var d: [[Any]] = [["M", 0.1, 0.1]]
        for i in 1..<commands {
            d.append(["L", 0.1 + 0.8 * Double(i) / Double(commands), 0.5])
        }
        return ["id": id, "kind": "path", "d": d, "fill": "p0", "stroke": "p1", "strokeW": 0.02]
    }

    static func particles(id: String, count: Int, size: Double) -> [String: Any] {
        ["id": id, "kind": "particles", "seed": 1, "count": count,
         "x": 0, "y": 0, "w": 1, "h": 1, "size": size, "color": "p1"]
    }

    static func effects(_ kinds: [String]) -> [[String: Any]] {
        kinds.map { kind in
            kind == "posterize"
                ? ["kind": kind, "levels": 4]
                : ["kind": kind, "amount": 0.3]
        }
    }

    /// Worst legal scenes under the tightened caps that must cross the pre-draw cost gate.
    static func overBudgetScenes() -> [NamedScene] {
        let d = (0..<200).map { polygon(id: "p\($0)", points: 40) }
        let f = [particles(id: "dust", count: 2000, size: 0.08)]
        let h = (0..<400).map { gradient(id: "g\($0)") }
        let l = (0..<200).map { gradient(id: "g\($0)") }
            + (0..<100).map { path(id: "p\($0)", commands: 4) }
            + (0..<100).map { polygon(id: "q\($0)", points: 4) }
        let allEffects = effects(["vignette", "grain", "scanlines", "bloom", "posterize"])
        return [
            NamedScene(name: "D_8000_points", data: scene(nodes: d)),
            NamedScene(name: "F_2000_particles", data: scene(nodes: f)),
            NamedScene(name: "H_400_gradients", data: scene(nodes: h)),
            NamedScene(name: "L_combined", data: scene(nodes: l, effects: allEffects)),
        ]
    }

    /// A legal 64-command full-canvas fill+stroke path: the worst node allowed by the cap and gate.
    static func path64Scene() -> NamedScene {
        NamedScene(name: "A_path64_fill_stroke", data: scene(nodes: [path(id: "path64", commands: 64)]))
    }

    static func path65Scene() -> NamedScene {
        NamedScene(name: "Z_path65", data: scene(nodes: [path(id: "path65", commands: 65)]))
    }

    static func slowNodeScene() -> NamedScene {
        NamedScene(name: "slow-node", data: scene(nodes: [
            rect(id: "fast"),
            rect(id: "slow"),
        ]))
    }

    static func singleNodeScene(id: String = "slow") -> NamedScene {
        NamedScene(name: "single-\(id)", data: scene(nodes: [rect(id: id)]))
    }

    static func fourNodeScene() -> NamedScene {
        NamedScene(name: "four-nodes", data: scene(nodes: (0..<4).map { rect(id: "n\($0)") }))
    }

    struct Caps {
        let nodes: Int
        let maxPathCommands: Int
        let points: Int
        let particles: Int
        let maxParticleSize: Double
        let effects: Int
    }

    static func caps(of data: Data) throws -> Caps {
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let nodes = try #require(object["nodes"] as? [[String: Any]])
        let effectList = object["effects"] as? [[String: Any]] ?? []
        var commands = 0, points = 0, particles = 0, largest = 0.0
        for node in nodes {
            switch node["kind"] as? String {
            case "rect", "gradient", "image":
                points += 4
            case "ellipse":
                points += 16
            case "poly":
                points += (node["pts"] as? [[Double]])?.count ?? 0
            case "path":
                let d = node["d"] as? [[Any]] ?? []
                commands = max(commands, d.count)
                for command in d {
                    // Prototype point accounting: M/L 1, Q 2, C 3, Z 0.
                    switch command.first as? String {
                    case "Q": points += 2
                    case "C": points += 3
                    case "Z": break
                    default: points += 1
                    }
                }
            case "particles":
                particles += node["count"] as? Int ?? 0
                largest = max(largest, node["size"] as? Double ?? 0)
            default:
                break
            }
        }
        return Caps(nodes: nodes.count, maxPathCommands: commands, points: points,
                    particles: particles, maxParticleSize: largest, effects: effectList.count)
    }

    /// First-fit cost model from R-03 section 4, used only to prove the fixtures straddle the gate.
    static func estimates(of data: Data) throws -> (frame: Double, maxNode: Double) {
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let nodes = try #require(object["nodes"] as? [[String: Any]])
        let effectList = object["effects"] as? [[String: Any]] ?? []
        func area(_ node: [String: Any]) -> Double {
            switch node["kind"] as? String {
            case "ellipse":
                let rx = node["rx"] as? Double ?? 0, ry = node["ry"] as? Double ?? 0
                return min(1, 4 * rx * ry)
            case "poly":
                let pts = node["pts"] as? [[Double]] ?? []
                guard pts.count > 2 else { return 0 }
                var sum = 0.0
                for i in 0..<pts.count {
                    let a = pts[i], b = pts[(i + 1) % pts.count]
                    sum += a[0] * b[1] - b[0] * a[1]
                }
                return min(1, abs(sum) / 2)
            default:
                let w = node["w"] as? Double ?? 1, h = node["h"] as? Double ?? 1
                return min(1, w * h)
            }
        }
        var frame = 130.0, maxNode = 0.0
        for node in nodes {
            var cost = 0.0
            switch node["kind"] as? String {
            case "rect", "ellipse", "gradient", "image":
                cost = 12 * area(node)
            case "poly":
                cost = 12 * area(node) + 0.4 * Double((node["pts"] as? [[Double]])?.count ?? 0)
            case "path":
                let commands = Double((node["d"] as? [[Any]])?.count ?? 0)
                let stroked = node["stroke"] != nil
                cost = 12 * area(node) + (stroked ? 15 + 0.02 * commands * commands : 0.22 * commands)
            case "particles":
                let count = Double(node["count"] as? Int ?? 0)
                let size = node["size"] as? Double ?? 0
                cost = count * 0.20 * pow(size / 0.1, 2)
            case "text":
                cost = 0.5
            default:
                break
            }
            frame += cost
            maxNode = max(maxNode, cost)
        }
        for effect in effectList {
            switch effect["kind"] as? String {
            case "bloom": frame += 100
            case "grain": frame += 110
            case "posterize": frame += 25
            case "vignette": frame += 20
            case "scanlines": frame += 12
            default: break
            }
        }
        return (frame, maxNode)
    }
}

@Suite("Scene deadline fixtures (T038)")
struct SceneDeadlineFixtureTests {
    @Test("worst legal scenes stay inside tightened caps and cross the R-03 cost gate")
    func worstLegalFixtures() throws {
        let scenes = DeadlineFixtures.overBudgetScenes()
        #expect(scenes.map(\.name) == ["D_8000_points", "F_2000_particles", "H_400_gradients", "L_combined"])
        for item in scenes {
            let caps = try DeadlineFixtures.caps(of: item.data)
            let estimate = try DeadlineFixtures.estimates(of: item.data)
            #expect(caps.nodes <= 400, "\(item.name)")
            #expect(caps.maxPathCommands <= 64, "\(item.name)")
            #expect(caps.points <= 8_000, "\(item.name)")
            #expect(caps.particles <= 2_000, "\(item.name)")
            #expect(caps.maxParticleSize <= 0.08, "\(item.name)")
            #expect(caps.effects <= 6, "\(item.name)")
            #expect(estimate.maxNode > 250 || estimate.frame * 1.5 > 400, "\(item.name) must be over budget")
        }
    }

    @Test("64-command full-canvas path is the legal boundary, 65 commands is over the cap")
    func pathCommandBoundary() throws {
        let legal = DeadlineFixtures.path64Scene()
        let legalCaps = try DeadlineFixtures.caps(of: legal.data)
        let legalEstimate = try DeadlineFixtures.estimates(of: legal.data)
        #expect(legalCaps.maxPathCommands == 64)
        #expect(legalCaps.nodes == 1)
        #expect(legalEstimate.maxNode <= 250)
        #expect(legalEstimate.frame * 1.5 <= 400)

        let illegal = DeadlineFixtures.path65Scene()
        #expect(try DeadlineFixtures.caps(of: illegal.data).maxPathCommands == 65)
    }
}

// T041 enabled: `SceneV1.decode`, the cost model in `SceneCost` and `SceneDeadline` exist.

private actor DrawCounter {
    private(set) var count = 0
    func increment() { count += 1 }
}

private actor AcceptedPicture {
    private(set) var digest = "previous"
    func commit(_ digest: String) { self.digest = digest }
}

private actor Flag {
    private(set) var value = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func set(_ value: Bool) {
        self.value = value
        let pending = waiters
        waiters = []
        pending.forEach { $0.resume() }
    }

    func waitUntilSet() async {
        if value { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

private actor DeadlineGate {
    private var entered = false
    private var enteredWatcher: CheckedContinuation<Void, Never>?
    private var released = false
    private var releaseWatcher: CheckedContinuation<Void, Never>?

    func enterAndWait() async {
        if let watcher = enteredWatcher {
            enteredWatcher = nil
            watcher.resume()
        } else {
            entered = true
        }
        if !released {
            await withCheckedContinuation { releaseWatcher = $0 }
        }
    }

    func waitUntilEntered() async {
        if entered { return }
        await withCheckedContinuation { enteredWatcher = $0 }
    }

    func release() {
        released = true
        if let watcher = releaseWatcher {
            releaseWatcher = nil
            watcher.resume()
        }
    }
}

private final class BlockingDeadlineGate: @unchecked Sendable {
    private let condition = NSCondition()
    private var entered = false
    private var completed = false
    private var released = false
    private var enteredWatcher: CheckedContinuation<Void, Never>?
    private var completedWatcher: CheckedContinuation<Void, Never>?

    func enterAndWait(timeout: TimeInterval = 60) {
        condition.lock()
        entered = true
        let enteredWatcher = enteredWatcher
        self.enteredWatcher = nil
        condition.broadcast()
        condition.unlock()
        enteredWatcher?.resume()

        condition.lock()
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !released && Date() < deadline {
            if !condition.wait(until: deadline) { break }
        }
        completed = true
        let completedWatcher = completedWatcher
        self.completedWatcher = nil
        condition.unlock()
        completedWatcher?.resume()
    }

    func waitUntilEntered() async {
        await withCheckedContinuation { continuation in
            condition.lock()
            if entered {
                condition.unlock()
                continuation.resume()
            } else {
                enteredWatcher = continuation
                condition.unlock()
            }
        }
    }

    func waitUntilCompleted() async {
        await withCheckedContinuation { continuation in
            condition.lock()
            if completed {
                condition.unlock()
                continuation.resume()
            } else {
                completedWatcher = continuation
                condition.unlock()
            }
        }
    }

    var isCompleted: Bool {
        condition.lock()
        defer { condition.unlock() }
        return completed
    }

    func release() {
        condition.lock()
        released = true
        condition.broadcast()
        condition.unlock()
    }
}

private final class SteppedDeadlineClock: @unchecked Sendable {
    private let condition = NSCondition()
    private let base = ContinuousClock.now
    private var offset: Duration = .zero
    private var polls = 0
    private var permit = false

    var now: ContinuousClock.Instant {
        condition.lock()
        defer { condition.unlock() }
        return base.advanced(by: offset)
    }

    var elapsed: Duration {
        condition.lock()
        defer { condition.unlock() }
        return offset
    }

    var deadlineClock: SceneDeadline.DeadlineClock {
        SceneDeadline.DeadlineClock(now: { self.now }, pause: { self.pause() })
    }

    func advance(by duration: Duration) {
        condition.lock()
        offset += duration
        condition.unlock()
    }

    func pause() {
        condition.lock()
        polls += 1
        condition.broadcast()
        while !permit { condition.wait() }
        permit = false
        condition.unlock()
    }

    func releaseOnePoll() {
        condition.lock()
        permit = true
        condition.broadcast()
        condition.unlock()
    }

    func waitForPoll(atLeast count: Int, timeout: TimeInterval = 30) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date(timeIntervalSinceNow: timeout)
        while polls < count {
            if !condition.wait(until: deadline) { return polls >= count }
        }
        return true
    }
}

@Suite("Scene deadline behaviour (T038)", .serialized)
struct SceneDeadlineBehaviourTests {
    @Test("R-03 policy numbers: 64 command cap, 250/400 ms gate, 1/2/90 s allowances")
    func policyNumbers() {
        #expect(SceneDeadline.Policy.pathCommandLimit == 64)
        #expect(SceneDeadline.Policy.nodeEstimateMilliseconds == 250)
        #expect(SceneDeadline.Policy.frameEstimateMilliseconds == 400)
        #expect(SceneDeadline.Policy.frameEstimateSafetyFactor == 1.5)
        #expect(SceneDeadline.Policy.allowances == .init(node: .seconds(1), frame: .seconds(2), shot: .seconds(90)))
    }

    @Test("an engineered slow node stops at the node allowance in clock ticks")
    func slowNodeStopsAtAllowance() async throws {
        let scene = try SceneV1.decode(DeadlineFixtures.slowNodeScene().data)
        let clock = SteppedDeadlineClock()
        let gate = DeadlineGate()
        let completed = Flag()
        let runner = Task {
            do {
                let result = try await SceneDeadline.runFrame(
                    scene: scene, clock: clock.deadlineClock
                ) { checkpoint in
                    try checkpoint.beginNode("fast")
                    try checkpoint.beginNode("slow")
                    // Simulates one uninterruptible Core Graphics node; the caller must abandon it.
                    await gate.enterAndWait()
                    return "late"
                }
                await completed.set(true)
                return result
            } catch {
                await completed.set(true)
                throw error
            }
        }
        defer { Task { await gate.release() } }
        await gate.waitUntilEntered()
        try #require(clock.waitForPoll(atLeast: 1))

        clock.advance(by: .milliseconds(999))
        clock.releaseOnePoll()
        try #require(clock.waitForPoll(atLeast: 2))
        #expect(clock.elapsed == .milliseconds(999))
        #expect(await completed.value == false)

        clock.advance(by: .milliseconds(1))
        clock.releaseOnePoll()
        await #expect(throws: SceneDeadline.Issue.deadlineExceeded(node: "slow")) {
            _ = try await runner.value
        }
        #expect(clock.elapsed == .seconds(1))
        #expect(await completed.value)
        await gate.release()
    }

    @Test("real-time watchdog stops an engineered slow node while its thread is blocked")
    func slowNodeStopsAtAllowanceSmoke() async throws {
        let scene = try SceneV1.decode(DeadlineFixtures.slowNodeScene().data)
        let gate = BlockingDeadlineGate()
        defer { gate.release() }
        let runner = Task {
            try await SceneDeadline.runFrame(scene: scene) { checkpoint in
                try checkpoint.beginNode("fast")
                try checkpoint.beginNode("slow")
                // Simulates one uninterruptible Core Graphics node; the caller must abandon it.
                gate.enterAndWait()
                return "late"
            }
        }
        await gate.waitUntilEntered()
        await #expect(throws: SceneDeadline.Issue.deadlineExceeded(node: "slow")) {
            _ = try await runner.value
        }
        #expect(!gate.isCompleted)
        gate.release()
        await gate.waitUntilCompleted()
    }

    @Test("costOverBudget refuses every legal worst scene before any node draws")
    func costOverBudgetRefusesBeforeDrawing() async throws {
        let counter = DrawCounter()
        for item in DeadlineFixtures.overBudgetScenes() {
            let scene = try SceneV1.decode(item.data)
            await #expect(throws: SceneDeadline.Issue.costOverBudget) {
                _ = try await SceneDeadline.runFrame(scene: scene) { checkpoint in
                    await counter.increment()
                    for node in scene.nodes { try checkpoint.beginNode(node.id) }
                    return 0
                }
            }
            #expect(await counter.count == 0, "\(item.name) drew before the cost gate")
        }
    }

    @Test("production shot render refuses the over-budget particle fixture before drawing")
    func productionShotRenderRefusesOverBudget() async throws {
        let fixture = try #require(DeadlineFixtures.overBudgetScenes().first { $0.name == "F_2000_particles" })
        let scene = try SceneV1.decode(fixture.data)
        let shot = Shot(id: UUID(), range: FrameRange(start: 0, end: 2),
                        visual: .init(template: .scene, palette: .neutral, layers: [.scene(scene)]))
        await #expect(throws: SceneDeadline.Issue.costOverBudget) {
            _ = try await ReviewExport.renderShot(shot, productName: "Fixture", assets: [], mode: .photoAndNative)
        }
    }

    @Test("production scene accept refuses the over-budget particle fixture before drawing")
    func productionSceneAcceptRefusesOverBudget() async throws {
        let fixture = try #require(DeadlineFixtures.overBudgetScenes().first { $0.name == "F_2000_particles" })
        let overBudget = try SceneV1.decode(fixture.data)
        let base = UUID()
        let brief = ProductBrief(text: "Synthetic product review", productName: "Fixture")
        let original = SceneV1(style: .flat, nodes: [
            .init(id: "bg", kind: .rect, x: 0, y: 0, w: 1, h: 1, fill: "#000000"),
        ])
        let ranges = [FrameRange(start: 0, end: 4), FrameRange(start: 4, end: 300),
                      FrameRange(start: 300, end: 600), FrameRange(start: 600, end: 900)]
        let shots = ranges.enumerated().map { index, range in
            Shot(id: UUID(), range: range,
                 visual: index == 0
                    ? .init(template: .scene, palette: .neutral, layers: [.scene(original)])
                    : .init(template: .productCard, palette: .warm, layers: [.accent, .productName]))
        }
        let line = ScriptLine(id: UUID(), text: brief.productName)
        let episode = Episode(id: UUID(), brief: brief, canonRevisionID: UUID(), shots: shots,
                              editions: [CutEdition(language: .en, script: [line]),
                                         CutEdition(language: .vi, script: [line])])
        let intent = EditIntent(baseRevisionID: base, episodeID: episode.id,
                                operation: .replaceScene(shotID: shots[0].id, scene: overBudget))
        let scope = try intent.scope(in: episode, acceptedHead: base, assets: [])
        await #expect(throws: SceneDeadline.Issue.costOverBudget) {
            _ = try await SelectiveRender.apply(intent, to: episode, acceptedHead: base, approvedScope: scope,
                                                assets: [], approvedFacts: episode.brief.facts, mode: .photoAndNative)
        }
    }

    @Test("a discarded late result never commits over the accepted picture")
    func lateResultNeverCommits() async throws {
        let scene = try SceneV1.decode(DeadlineFixtures.singleNodeScene().data)
        let clock = SteppedDeadlineClock()
        let gate = DeadlineGate()
        let accepted = AcceptedPicture()
        let workerCancelled = Flag()
        let render = Task {
            do {
                let output = try await SceneDeadline.runFrame(scene: scene, clock: clock.deadlineClock) { checkpoint in
                    try checkpoint.beginNode("slow")
                    await gate.enterAndWait()
                    await workerCancelled.set(Task.isCancelled)
                    return "late"
                }
                await accepted.commit(output)
            } catch {
                // Deadline expiry is expected; the caller keeps the previous accepted picture.
            }
        }
        defer { Task { await gate.release() } }
        await gate.waitUntilEntered()
        try #require(clock.waitForPoll(atLeast: 1))
        clock.advance(by: .seconds(1))
        clock.releaseOnePoll()
        await render.value
        #expect(await accepted.digest == "previous")
        await gate.release()
        await workerCancelled.waitUntilSet()
        #expect(await workerCancelled.value)
        #expect(await accepted.digest == "previous")
    }

    @MainActor
    @Test("the main thread keeps responding while a frame draws on the worker")
    func mainThreadResponsiveness() async throws {
        let scene = try SceneV1.decode(DeadlineFixtures.fourNodeScene().data)
        let gate = BlockingDeadlineGate()
        defer { gate.release() }
        let allowances = SceneDeadline.Allowances(node: .seconds(60), frame: .seconds(120), shot: .seconds(300))
        let render = Task {
            try await SceneDeadline.runFrame(scene: scene, allowances: allowances) { checkpoint in
                try checkpoint.beginNode("n0")
                gate.enterAndWait()
                return 0
            }
        }
        await gate.waitUntilEntered()
        let ticked = Flag()
        await Task { @MainActor in await ticked.set(true) }.value
        #expect(await ticked.value)
        #expect(!gate.isCompleted)
        gate.release()
        #expect(try await render.value == 0)
    }
}
