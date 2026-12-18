import Foundation
import Testing
@testable import CamStudio

/// Writes the T084 fixture package for QA runs: `CAMSTUDIO_QA_WRITE_FIXTURE=/dir swift test --filter QAFixtureWriter`.
/// Without the variable it does nothing.
@Suite @MainActor struct QAFixtureWriterTests {
    @Test func writesFixturePackageWhenRequested() async throws {
        guard let dir = ProcessInfo.processInfo.environment["CAMSTUDIO_QA_WRITE_FIXTURE"] else { return }
        let root = URL(fileURLWithPath: dir, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let (_, url) = try await ReviewFixture.makeProject(in: root)
        print("QA_FIXTURE", url.path)
    }
}
