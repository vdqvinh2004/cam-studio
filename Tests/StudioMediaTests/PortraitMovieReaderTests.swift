import Foundation
import StudioCore
@testable import StudioMedia
import Testing

@Suite("Portrait movie bounded reader")
struct PortraitMovieReaderTests {
    @Test("a stalled sample read fails at the deadline instead of blocking forever")
    func stalledReadTimesOut() async throws {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let cancelled = Flag()
        let queue = DispatchQueue(label: "test.stalled.reader")
        let clock = ContinuousClock()
        let start = clock.now
        let task = Task<Int, Error> {
            try await PortraitMovie.boundedRead(queue: queue, stallTimeout: .milliseconds(80), cancel: { cancelled.set() }) {
                started.signal()
                release.wait()
                return 1
            }
        }
        await wait(started)
        await #expect(throws: ReviewExport.Issue.decodeFailed) { _ = try await task.value }
        #expect(clock.now - start < .seconds(5))
        #expect(cancelled.isSet)
    }

    @Test("cancelling a stalled sample read resumes it with CancellationError")
    func cancellationStopsStalledRead() async throws {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let queue = DispatchQueue(label: "test.cancelled.reader")
        let task = Task<Int, Error> {
            try await PortraitMovie.boundedRead(queue: queue, stallTimeout: .seconds(30), cancel: { release.signal() }) {
                started.signal()
                release.wait()
                return 1
            }
        }
        await wait(started)
        let start = ContinuousClock.now
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test("a movie with corrupt media data fails decode without waiting")
    func corruptMovieFailsFast() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "reader-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let shot = Shot(id: UUID(), range: .init(start: 0, end: 3),
                        visual: .init(template: .productCard, palette: .warm, layers: [.accent, .productName]))
        let source = try PortraitMovie.FrameSource([shot], productName: "Fixture", assets: [], mode: .photoAndNative, in: root)
        let movie = root.appending(path: "shot.mp4")
        try await PortraitMovie.write(to: movie, frameCount: 3, audio: nil, source: source)
        var bytes = [UInt8](try Data(contentsOf: movie))
        var cursor = 0
        var foundMedia = false
        while cursor + 8 <= bytes.count {
            var size = bytes[cursor..<(cursor + 4)].reduce(0) { $0 * 256 + Int($1) }
            var header = 8
            if size == 1, cursor + 16 <= bytes.count {
                size = bytes[(cursor + 12)..<(cursor + 16)].reduce(0) { $0 * 256 + Int($1) }
                header = 16
            }
            guard size >= header, cursor + size <= bytes.count else { break }
            if String(bytes: bytes[(cursor + 4)..<(cursor + 8)], encoding: .ascii) == "mdat" {
                let payload = cursor + header
                for index in payload..<min(cursor + size, payload + 256) { bytes[index] ^= 0xFF }
                foundMedia = true
            }
            cursor += size
        }
        try #require(foundMedia)
        try Data(bytes).write(to: movie, options: .atomic)
        let start = ContinuousClock.now
        await #expect(throws: ReviewExport.Issue.decodeFailed) {
            try await PortraitMovie.check(movie, frameCount: 3, hasAudio: false, stallTimeout: .seconds(5))
        }
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    private func wait(_ semaphore: DispatchSemaphore) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                semaphore.wait()
                continuation.resume()
            }
        }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false

    var isSet: Bool {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func set() {
        lock.lock()
        value = true
        lock.unlock()
    }
}
