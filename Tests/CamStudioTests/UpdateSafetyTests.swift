import CamKit
import Foundation
import Testing
@testable import CamStudio

@Suite @MainActor struct UpdateSafetyTests {
    @Test func defaultAutomaticCheckThrottlesAcrossRelaunchClockReversalAndOptOut() throws {
        let name = "CamStudio.UpdateSafetyTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let probe = FixtureReleaseProbe()
        let installer = FixtureInstaller()
        let clock = FixtureClock()
        func controller() -> UpdateController {
            StudioUpdates.controller(defaults: defaults, now: { clock.now }, probe: { probe }, installer: installer,
                                     version: "1.0.0", installBlocker: { nil })
        }
        let first = controller()
        #expect(first.automaticChecks)
        first.runScheduledCheckIfDue()
        first.runScheduledCheckIfDue()
        #expect(probe.calls == 1)
        let reopened = controller()
        clock.now.addTimeInterval(-30)
        reopened.runScheduledCheckIfDue()
        #expect(probe.calls == 1)
        clock.now.addTimeInterval(24 * 60 * 60 + 30)
        reopened.runScheduledCheckIfDue()
        #expect(probe.calls == 2)
        reopened.setAutomaticChecks(false)
        let optedOut = controller()
        #expect(!optedOut.automaticChecks)
        clock.now.addTimeInterval(24 * 60 * 60)
        optedOut.runScheduledCheckIfDue()
        #expect(probe.calls == 2)
        #expect(installer.downloads == 0)
    }

    @Test func offeringAnUpdateDoesNotDownloadWithoutConsentOrWhileBusy() {
        let probe = FixtureReleaseProbe()
        let installer = FixtureInstaller()
        let activity = FixtureActivity()
        let updates = StudioUpdates.controller(defaults: MemoryPreferences(), now: { .now }, probe: { probe }, installer: installer,
                                               version: "1.0.0", installBlocker: { activity.blocker })
        updates.check()
        #expect(updates.snapshot.phase == .available)
        #expect(updates.canInstall)
        updates.installAvailable()
        #expect(installer.downloads == 0)
        activity.blocker = "documentsOpen"
        updates.installAvailable(consented: true)
        #expect(updates.snapshot.waiting)
        #expect(installer.downloads == 0)
        activity.blocker = nil
        updates.refreshSafety()
        #expect(updates.canInstall)
        #expect(installer.downloads == 0)
        updates.installAvailable(consented: true)
        #expect(installer.downloads == 1)
    }

    @Test func activeRenderSaveOrRecoveryDefersInstallAndUnqualifiedInstallStaysClosed() {
        let activity = StudioActivity()
        #expect(StudioUpdates.blocker(activity: activity, documentsOpen: false) == "installationNotQualified")
        #expect(StudioUpdates.blocker(activity: activity, documentsOpen: true) == "documentsOpen")
        for (kind, reason) in [(StudioActivity.Kind.saving, "savingDocument"), (.rendering, "renderingDocument"),
                               (.recovering, "recoveringProject")] {
            let lease = activity.begin(kind)
            #expect(StudioUpdates.blocker(activity: activity, documentsOpen: true) == reason)
            #expect(StudioUpdates.describe(reason, waiting: true) != nil)
            activity.end(kind, lease)
        }
        #expect(StudioUpdates.blocker(activity: activity, documentsOpen: false) == "installationNotQualified")
    }

    @Test func productionRecoveryHoldsRealLeaseAndActivityChangesRefreshTheBlocker() async throws {
        let activity = StudioActivity()
        let probe = FixtureReleaseProbe()
        let updates = StudioUpdates.controller(defaults: MemoryPreferences(), now: { .now }, probe: { probe },
                                               installer: FixtureInstaller(), version: "1.0.0") {
            StudioUpdates.blocker(activity: activity, documentsOpen: false)
        }
        StudioUpdates.observeActivity(activity, refreshing: updates)
        updates.check()
        #expect(!updates.canInstall)
        let blockers = Blockers()
        activity.observe { blockers.record(activity.blockingReason) }
        _ = try? StudioDocument.recoverPackage(from: URL(fileURLWithPath: "/nonexistent/\(UUID()).camstudio"), activity: activity)
        #expect(blockers.seen.contains("recoveringProject"))
        #expect(activity.blockingReason == nil)
        let lease = activity.begin(.saving)
        StudioUpdates.observeActivity(activity, refreshing: updates)
        await Task.yield()
        #expect(StudioUpdates.blocker(activity: activity, documentsOpen: false) == "savingDocument")
        activity.end(.saving, lease)
    }

    @Test(arguments: ["signature", "signer", "identity", "version", "checksum", "insecure"])
    func sharedTrustRejectsBadReleaseFixtures(_ fault: String) throws {
        try withPackageDirectory { root in
            let identity = CamStudioApp.identity
            let installed = root.appending(path: identity.bundleName)
            let contents = installed.appending(path: "Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let plist: [String: Any] = ["CFBundleIdentifier": identity.bundleIdentifier, "CFBundleShortVersionString": "2.0.0"]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                .write(to: contents.appending(path: "Info.plist"))
            let leaf = String(repeating: "a", count: 40)
            let file = identity.zipName(version: "2.0.0")
            switch fault {
            case "checksum":
                #expect(UpdatePackage.expectedDigest(checksumFile: "\(String(repeating: "0", count: 64))  wrong.zip", zipName: file) == nil)
            case "insecure":
                let release = ["assets": [
                    ["name": file, "browser_download_url": "http://github.com/fixture/\(file)"],
                    ["name": file + ".sha256", "browser_download_url": "https://github.com/fixture/\(file).sha256"],
                ]]
                #expect(GitHubReleaseFeed.assets(of: release, version: "2.0.0", identity: identity) == nil)
            default:
                let runner = SignatureFixture(status: fault == "signature" ? 1 : 0,
                                              leaf: fault == "signer" ? String(repeating: "b", count: 40) : leaf,
                                              name: fault == "identity" ? "com.example.other" : identity.bundleIdentifier)
                let refused = UpdatePackage.verifyBundle(installed, identifier: identity.bundleIdentifier, pinnedLeaf: leaf,
                                                         version: fault == "version" ? "3.0.0" : "2.0.0", runner: runner)
                let expected: [String: UpdatePackage.Failure] = ["signature": .signatureInvalid, "signer": .signerMismatch,
                                                                  "identity": .identifierMismatch, "version": .versionMismatch]
                #expect(refused == expected[fault])
            }
        }
    }

    @Test func tamperedAppZipFailsUpdateChecksumTrustCheck() throws {
        try withPackageDirectory { root in
            let identity = CamStudioApp.identity
            let app = root.appending(path: identity.bundleName)
            let contents = app.appending(path: "Contents")
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            try Data([0x01, 0x02, 0x03, 0x04]).write(to: contents.appending(path: "fixture.bin"))
            let zip = root.appending(path: identity.zipName(version: "2.0.0"))
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-c", "-k", "--keepParent", app.path, zip.path]
            try ditto.run()
            ditto.waitUntilExit()
            try #require(ditto.terminationStatus == 0)
            let published = try #require(UpdatePackage.digest(of: zip))
            let checksumText = "\(published)  \(zip.lastPathComponent)\n"
            #expect(UpdatePackage.expectedDigest(checksumFile: checksumText, zipName: zip.lastPathComponent) == published)
            #expect(UpdatePackage.digest(of: zip) == published)
            var bytes = try Data(contentsOf: zip)
            try #require(bytes.count > 2)
            bytes[bytes.count / 2] ^= 0xff
            try bytes.write(to: zip)
            let tampered = try #require(UpdatePackage.digest(of: zip))
            #expect(tampered != published)
            #expect(tampered != UpdatePackage.expectedDigest(checksumFile: checksumText, zipName: zip.lastPathComponent))
            #expect(UpdatePackage.Failure.checksumMismatch.rawValue == "updateChecksumMismatch")
        }
    }
}

@MainActor private final class FixtureClock { var now = Date(timeIntervalSinceReferenceDate: 90_000) }
private final class Blockers: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String?] = []
    func record(_ value: String?) { lock.withLock { values.append(value) } }
    var seen: [String?] { lock.withLock { values } }
}
@MainActor private final class FixtureActivity { var blocker: String? }

@MainActor private final class FixtureReleaseProbe: UpdateProbeDriver {
    var calls = 0
    func checkInformation(completion: @escaping @MainActor (UpdateProbeOutcome) -> Void) throws {
        calls += 1
        let zip = URL(string: "https://github.com/fixture/CamStudio-2.0.0-macos-arm64.zip")!
        completion(.available("2.0.0", UpdateAssets(zipURL: zip, checksumURL: zip.appendingPathExtension("sha256"))))
    }
}

@MainActor private final class FixtureInstaller: UpdateInstalling {
    var downloads = 0
    var canInstall: Bool { true }
    func install(_ assets: UpdateAssets, version: String, current: ReleaseVersion,
                 completion: @escaping @MainActor (UpdateInstallOutcome) -> Void) { downloads += 1 }
}

private final class MemoryPreferences: CamPreferences {
    private var values: [String: Any] = [:]
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
}

private struct SignatureFixture: CamCommandRunning {
    let status: Int32
    let leaf: String
    let name: String
    func run(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String) {
        arguments.contains("--verify") ? (status, "") : (0, "identifier \"\(name)\" and certificate leaf = H\"\(leaf)\"")
    }
}
