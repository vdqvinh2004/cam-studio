import CamKit
import Darwin
import Foundation
import Testing
@testable import StudioProviders
@testable import CamStudio

private struct AdmissionSettingsFixture {
    let suiteName: String
    let defaults: UserDefaults
    let root: URL
    let storage: URL

    init() throws {
        suiteName = "CamStudio.AdmissionSettingsTests.\(UUID())"
        defaults = try #require(UserDefaults(suiteName: suiteName))
        root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        storage = root.appending(path: "Application Support/CamStudio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: storage, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    func clean() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: root)
    }

    func writeState(_ bytes: [UInt8]) throws {
        let directory = storage.appending(path: "ProviderAdmission", directoryHint: .isDirectory)
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        }
        let state = directory.appending(path: "state")
        try Data(bytes).write(to: state)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: state.path)
    }

    func makeScratch(_ id: UUID) throws -> URL {
        let url = storage.appending(path: "Attempt-\(id.uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try Data("old".utf8).write(to: url.appending(path: "payload"))
        return url
    }

    func stateBytes() throws -> [UInt8] {
        try Array(Data(contentsOf: storage.appending(path: "ProviderAdmission/state")))
    }
}

private func admissionGrouped(_ executable: String, _ arguments: [String]) throws -> pid_t {
    var flags: posix_spawnattr_t?
    guard posix_spawnattr_init(&flags) == 0 else { throw CocoaError(.fileWriteUnknown) }
    defer { posix_spawnattr_destroy(&flags) }
    guard posix_spawnattr_setflags(&flags, Int16(POSIX_SPAWN_SETPGROUP)) == 0,
          posix_spawnattr_setpgroup(&flags, 0) == 0 else { throw CocoaError(.fileWriteUnknown) }
    let strings = ([executable] + arguments).map { strdup($0) } + [nil]
    defer { for value in strings { free(value) } }
    var pid: pid_t = 0
    guard posix_spawn(&pid, executable, nil, &flags, strings, environ) == 0 else { throw CocoaError(.fileWriteUnknown) }
    return pid
}

private func admissionDeadGroup() throws -> pid_t {
    let pid = try admissionGrouped("/usr/bin/true", [])
    var status: Int32 = 0
    _ = waitpid(pid, &status, 0)
    return pid
}

private func admissionStop(_ pid: pid_t) {
    _ = kill(-pid, SIGKILL)
    var status: Int32 = 0
    _ = waitpid(pid, &status, 0)
}

@Suite @MainActor struct ProviderAdmissionSettingsTests {
    @Test func settingsRecoversStaleRequestAndExplainsResultInBothLanguages() async throws {
        let fixture = try AdmissionSettingsFixture()
        defer { fixture.clean() }
        let attempt = UUID()
        let scratch = try fixture.makeScratch(attempt)
        let record = AdmissionRecord.owned(AdmissionOwner(attempt: attempt, pgid: try admissionDeadGroup(),
                                                          start: ProcessStartTime(seconds: 1, microseconds: 0)))
        try fixture.writeState([Character("C").asciiValue!] + record.encodedBody())
        let settings = StudioSettings(defaults: fixture.defaults, discover: { [] }, providerStorage: fixture.storage)
        await settings.providers.refresh()
        #expect(settings.providers.admission == .blocked(.staleRecord))
        CamLanguage.$override.withValue(false) {
            #expect(studioText("Check for Stuck Request") == "Check for Stuck Request")
            #expect(providerAdmissionMessage(.staleRecord).contains("can be cleared"))
        }
        CamLanguage.$override.withValue(true) {
            #expect(studioText("Check for Stuck Request") == "Kiểm tra yêu cầu bị kẹt")
            #expect(providerAdmissionMessage(.staleRecord).isEmpty == false)
        }

        #expect(await settings.providers.checkForStuckRequest() == .recovered)
        #expect(settings.providers.admission == .clear)
        #expect(settings.providers.admissionRecovery == .recovered)
        #expect(try fixture.stateBytes() == [Character("R").asciiValue!])
        #expect(!FileManager.default.fileExists(atPath: scratch.path))
        CamLanguage.$override.withValue(false) {
            #expect(providerAdmissionResultText(.recovered) ==
                    "Stuck request cleared. The old process has stopped and provider requests can continue.")
        }
        CamLanguage.$override.withValue(true) {
            #expect(providerAdmissionResultText(.recovered).isEmpty == false)
            #expect(providerAdmissionResultText(.recovered) != "Stuck request cleared. The old process has stopped and provider requests can continue.")
        }
        try fixture.writeState([Character("C").asciiValue!])
        await settings.providers.refresh()
        #expect(settings.providers.admission == .blocked(.legacyState))
        #expect(settings.providers.admissionRecovery == nil)
    }

    @Test func settingsKeepsLiveAndLegacyRequestsBlockedWhenOwnershipIsUncertain() async throws {
        let fixture = try AdmissionSettingsFixture()
        defer { fixture.clean() }
        let pid = try admissionGrouped("/bin/sleep", ["30"])
        defer { if kill(pid, 0) == 0 { admissionStop(pid) } }
        let attempt = UUID()
        let scratch = try fixture.makeScratch(attempt)
        let start = try #require(SystemProcess.startTime(of: pid).found)
        let record = AdmissionRecord.owned(AdmissionOwner(attempt: attempt, pgid: pid, start: start))
        try fixture.writeState([Character("C").asciiValue!] + record.encodedBody())
        let settings = StudioSettings(defaults: fixture.defaults, discover: { [] }, providerStorage: fixture.storage)
        await settings.providers.refresh()
        #expect(settings.providers.admission == .blocked(.liveProcess))
        #expect(await settings.providers.checkForStuckRequest() == .blocked(.liveProcess))
        #expect(settings.providers.admission == .blocked(.liveProcess))
        #expect(settings.providers.admissionRecovery == .blocked(.liveProcess))
        #expect(try fixture.stateBytes() == [Character("C").asciiValue!] + record.encodedBody())
        #expect(FileManager.default.fileExists(atPath: scratch.path))
        CamLanguage.$override.withValue(false) {
            #expect(providerAdmissionResultText(.blocked(.liveProcess)).contains("still running"))
        }
        CamLanguage.$override.withValue(true) {
            #expect(providerAdmissionResultText(.blocked(.liveProcess)).isEmpty == false)
        }

        admissionStop(pid)
        await settings.providers.refresh()
        #expect(settings.providers.admission == .blocked(.staleRecord))
        #expect(settings.providers.admissionRecovery == nil)
        try fixture.writeState([Character("C").asciiValue!])
        await settings.providers.refresh()
        #expect(settings.providers.admission == .blocked(.legacyState))
        #expect(settings.providers.admissionRecovery == nil)
        #expect(await settings.providers.checkForStuckRequest() == .blocked(.restartRequired))
        #expect(settings.providers.admission == .blocked(.restartRequired))
        let boot = try #require(SystemProcess.bootSession())
        #expect(try fixture.stateBytes() == [UInt8(ascii: "C")] + AdmissionRecord.unidentified(boot: boot).encodedBody())
        #expect(FileManager.default.fileExists(atPath: scratch.path))
        CamLanguage.$override.withValue(false) {
            #expect(providerAdmissionResultText(.blocked(.restartRequired)).contains("Restart your Mac"))
        }
        CamLanguage.$override.withValue(true) {
            #expect(providerAdmissionResultText(.blocked(.restartRequired)).contains("khởi động lại máy Mac"))
        }
    }
}
