import Darwin
import Foundation
import Testing
@testable import StudioCLI

private func makeRoot() throws -> URL {
    let root = URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        .appending(path: "CLIPath-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    return root
}

private func makePipe() throws -> (read: Int32, write: Int32) {
    var descriptors: [Int32] = [-1, -1]
    guard pipe(&descriptors) == 0 else { throw CLIPath.Issue.ioFailure }
    return (descriptors[0], descriptors[1])
}

private func writeAll(_ fd: Int32, _ data: Data) -> Int {
    data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
        guard let base = buffer.baseAddress else { return 0 }
        var offset = 0
        while offset < buffer.count {
            let count = Darwin.write(fd, base.advanced(by: offset), buffer.count - offset)
            if count < 0 {
                if errno == EINTR { continue }
                return -1
            }
            offset += count
        }
        return offset
    }
}

@Suite struct CLIPathTests {
    @Test func readsRegularFileAndStdinWithinLimit() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "candidate.json")
        let data = Data("{\"scene\":true}".utf8)
        try data.write(to: file)
        #expect(try CLIPath.readInput(file.path) == data)

        let boundary = Data(repeating: 0x61, count: CLIPath.maximumSceneBytes)
        let boundaryFile = root.appending(path: "boundary.json")
        try boundary.write(to: boundaryFile)
        #expect(try CLIPath.readInput(boundaryFile.path).count == CLIPath.maximumSceneBytes)

        let (readEnd, writeEnd) = try makePipe()
        defer { close(readEnd) }
        #expect(writeAll(writeEnd, data) == data.count)
        close(writeEnd)
        #expect(try CLIPath.readInput("-", stdin: readEnd) == data)
    }

    @Test func refusesOversizedFileAndPipedStdin() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let oversized = Data(repeating: 0x62, count: CLIPath.maximumSceneBytes + 1)
        let file = root.appending(path: "oversized.json")
        try oversized.write(to: file)
        #expect(throws: CLIPath.Issue.invalidScene) {
            try CLIPath.readInput(file.path)
        }

        let descriptor = open(file.path, O_RDONLY | O_CLOEXEC)
        #expect(descriptor >= 0)
        defer { close(descriptor) }
        #expect(throws: CLIPath.Issue.invalidScene) {
            try CLIPath.readInput("-", stdin: descriptor)
        }

        // A piped writer larger than the pipe buffer must not hang or be consumed past the cap.
        let (readEnd, writeEnd) = try makePipe()
        defer { close(readEnd) }
        let payload = oversized
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { close(writeEnd); done.signal() }
            payload.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
                guard let base = buffer.baseAddress else { return }
                var offset = 0
                while offset < buffer.count {
                    let count = Darwin.write(writeEnd, base.advanced(by: offset), min(8_192, buffer.count - offset))
                    if count <= 0 {
                        if errno == EINTR { continue }
                        break
                    }
                    offset += count
                }
            }
        }
        #expect(throws: CLIPath.Issue.invalidScene) {
            try CLIPath.readInput("-", limit: CLIPath.maximumSceneBytes, stdin: readEnd)
        }
        done.wait()
    }

    @Test func refusesSymlinkAncestorsAndSpecialInputTypes() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appending(path: "real", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: false)
        let file = real.appending(path: "candidate.json")
        try Data("{}".utf8).write(to: file)
        let link = root.appending(path: "link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.readInput(link.appending(path: "candidate.json").path)
        }
        let leafLink = root.appending(path: "leaf.json")
        try FileManager.default.createSymbolicLink(at: leafLink, withDestinationURL: file)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.readInput(leafLink.path)
        }
        #expect(throws: CLIPath.Issue.invalidInput) {
            try CLIPath.readInput(real.path)
        }
        let fifo = root.appending(path: "candidate.fifo")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        #expect(throws: CLIPath.Issue.invalidInput) {
            try CLIPath.readInput(fifo.path)
        }
    }

    @Test func refusesAncestorSubstitutionBeforeInputReturns() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let real = root.appending(path: "real", directoryHint: .isDirectory)
        let other = root.appending(path: "other", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let file = real.appending(path: "candidate.json")
        try Data("{}".utf8).write(to: file)
        let moved = root.appending(path: "moved", directoryHint: .isDirectory)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.readInput(file.path) {
                try FileManager.default.moveItem(at: real, to: moved)
                try FileManager.default.createSymbolicLink(at: real, withDestinationURL: other)
            }
        }
    }

    @Test func inputDeadlineBoundsWaitingOnStdin() throws {
        let (readEnd, writeEnd) = try makePipe()
        defer { close(readEnd); close(writeEnd) }
        let start = ContinuousClock.now
        #expect(throws: CLIPath.Issue.deadlineExceeded) {
            try CLIPath.readInput("-", deadline: CLIPath.Deadline(limit: .milliseconds(100)), stdin: readEnd)
        }
        let elapsed = start.duration(to: .now)
        #expect(elapsed >= .milliseconds(50))
        #expect(elapsed < .seconds(2))
    }

    @Test func publishesPNGThroughPrivateStagingWithoutReplacing() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A])
        let out = root.appending(path: "preview.png")
        var stagingMode: mode_t?
        var stagingData: Data?
        let url = try CLIPath.publishPNG(data, to: out.path, beforePublish: {
            let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
            let staging = try #require(entries.first { $0 != "preview.png" })
            #expect(staging.hasPrefix(".camstudio-"))
            let staged = root.appending(path: staging)
            let attributes = try FileManager.default.attributesOfItem(atPath: staged.path)
            stagingMode = (attributes[.posixPermissions] as? NSNumber)?.uint16Value
            stagingData = try Data(contentsOf: staged)
        })
        #expect(url.path == out.path)
        #expect(try Data(contentsOf: url) == data)
        #expect(stagingMode == 0o600)
        #expect(stagingData == data)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["preview.png"])
    }

    @Test func refusesExistingTargetSymlinksUnsafeTypeAndPackageDestination() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let data = Data([1, 2, 3])
        let existing = root.appending(path: "existing.png")
        try Data("old".utf8).write(to: existing)
        #expect(throws: CLIPath.Issue.destinationExists) {
            try CLIPath.publishPNG(data, to: existing.path)
        }
        #expect(try Data(contentsOf: existing) == Data("old".utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["existing.png"])

        let linkDestination = root.appending(path: "link.png")
        let linkTarget = root.appending(path: "target.txt")
        try Data("target".utf8).write(to: linkTarget)
        try FileManager.default.createSymbolicLink(at: linkDestination, withDestinationURL: linkTarget)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(data, to: linkDestination.path)
        }
        #expect(try Data(contentsOf: linkTarget) == Data("target".utf8))

        let notDirectory = root.appending(path: "file")
        try Data("x".utf8).write(to: notDirectory)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(data, to: notDirectory.appending(path: "out.png").path)
        }
        #expect(throws: CLIPath.Issue.invalidInput) {
            try CLIPath.publishPNG(data, to: root.appending(path: "out.jpg").path)
        }

        let package = root.appending(path: "Saved.camstudio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(data, to: package.appending(path: "out.png").path)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: package.path).isEmpty)
    }

    @Test func noReplaceRaceKeepsCompetingDestination() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appending(path: "race.png")
        let winner = Data("winner".utf8)
        #expect(throws: CLIPath.Issue.destinationExists) {
            try CLIPath.publishPNG(Data("loser".utf8), to: out.path, beforePublish: {
                try winner.write(to: out)
            })
        }
        #expect(try Data(contentsOf: out) == winner)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["race.png"])

        let linkOut = root.appending(path: "race-link.png")
        let target = root.appending(path: "race-target.txt")
        try Data("target".utf8).write(to: target)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(Data([9]), to: linkOut.path, beforePublish: {
                try FileManager.default.createSymbolicLink(at: linkOut, withDestinationURL: target)
            })
        }
        #expect(try Data(contentsOf: target) == Data("target".utf8))
        #expect(!FileManager.default.fileExists(atPath: linkOut.path) || (try? FileManager.default.destinationOfSymbolicLink(atPath: linkOut.path)) != nil)
    }

    @Test func ancestorSubstitutionAndDeadlineRefusePublication() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outDir = root.appending(path: "out", directoryHint: .isDirectory)
        let other = root.appending(path: "other", directoryHint: .isDirectory)
        let moved = root.appending(path: "moved", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        let out = outDir.appending(path: "preview.png")
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(Data([1]), to: out.path, beforePublish: {
                try FileManager.default.moveItem(at: outDir, to: moved)
                try FileManager.default.createSymbolicLink(at: outDir, withDestinationURL: other)
            })
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: other.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)

        let deadlineOut = root.appending(path: "late.png")
        #expect(throws: CLIPath.Issue.deadlineExceeded) {
            try CLIPath.publishPNG(Data([1]), to: deadlineOut.path,
                                   deadline: CLIPath.Deadline(limit: .milliseconds(20)),
                                   beforePublish: {
                Thread.sleep(forTimeInterval: 0.05)
            })
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["moved", "other", "out"])
    }

    @Test func refusesTerminalDotPathsButKeepsInteriorDotComponents() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appending(path: "candidate.json")
        let data = Data("{\"scene\":true}".utf8)
        try data.write(to: file)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.readInput(file.path + "/.")
        }
        #expect(try CLIPath.readInput(root.path + "/./candidate.json") == data)

        let out = root.appending(path: "preview.png")
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(Data([1]), to: out.path + "/.")
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
        let published = try CLIPath.publishPNG(Data([1]), to: root.path + "/./preview.png")
        #expect(published.path == out.path)
        #expect(try Data(contentsOf: published) == Data([1]))
    }

    @Test func refusesReplacedStageWithoutPublishingOrRemovingForeignFile() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appending(path: "preview.png")
        let foreign = Data("foreign".utf8)
        var foreignStage: URL?
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(Data([0x89, 0x50, 0x4E, 0x47]), to: out.path, beforePublish: {
                let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
                let name = try #require(entries.first { $0.hasPrefix(".camstudio-") })
                let stage = root.appending(path: name)
                try FileManager.default.removeItem(at: stage)
                try foreign.write(to: stage)
                foreignStage = stage
            })
        }
        #expect(!FileManager.default.fileExists(atPath: out.path))
        let stage = try #require(foreignStage)
        #expect(try Data(contentsOf: stage) == foreign)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == [stage.lastPathComponent])
    }

    @Test func failsClosedWhenStageIsReplacedBetweenFinalCheckAndRename() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let out = root.appending(path: "preview.png")
        let foreign = Data("foreign".utf8)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(Data([0x89]), to: out.path, beforeRename: {
                let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
                let name = try #require(entries.first { $0.hasPrefix(".camstudio-") })
                let stage = root.appending(path: name)
                try FileManager.default.removeItem(at: stage)
                try foreign.write(to: stage)
            })
        }
        #expect(try Data(contentsOf: out) == foreign)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["preview.png"])
    }

    @Test func movingParentIntoPackageBeforeStagingLeavesNoTemporaryFile() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outDir = root.appending(path: "out", directoryHint: .isDirectory)
        let package = root.appending(path: "Saved.camstudio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        let moved = package.appending(path: "out", directoryHint: .isDirectory)
        var publishHookCalled = false
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(Data([1]), to: outDir.appending(path: "preview.png").path,
                                   beforeStage: {
                try FileManager.default.moveItem(at: outDir, to: moved)
            }, beforePublish: {
                publishHookCalled = true
            })
        }
        #expect(!publishHookCalled)
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: package.path) == ["out"])
    }

    @Test func movingParentIntoPackageBeforeRenameRollsBackPublication() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outDir = root.appending(path: "out", directoryHint: .isDirectory)
        let package = root.appending(path: "Saved.camstudio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        let moved = package.appending(path: "out", directoryHint: .isDirectory)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(Data([1]), to: outDir.appending(path: "preview.png").path,
                                   beforeRename: {
                try FileManager.default.moveItem(at: outDir, to: moved)
            })
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: package.path) == ["out"])
    }

    @Test func swappingOutputParentBeforeRenameRollsBackPublication() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outDir = root.appending(path: "out", directoryHint: .isDirectory)
        let other = root.appending(path: "other", directoryHint: .isDirectory)
        let moved = root.appending(path: "moved", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
        #expect(throws: CLIPath.Issue.unsafePath) {
            try CLIPath.publishPNG(Data([1]), to: outDir.appending(path: "preview.png").path,
                                   beforeRename: {
                try FileManager.default.moveItem(at: outDir, to: moved)
                try FileManager.default.moveItem(at: other, to: outDir)
            })
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: moved.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outDir.path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == ["moved", "out"])
    }
}
