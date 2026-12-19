import CamKit
import Darwin
import Foundation
import Testing
@testable import CamStudio

@Suite @MainActor struct SkillInstallSettingsTests {
    @Test func declinedInstallWritesNothingAndConfirmedInstallStaysInsideChosenFolder() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let settings = StudioSettings(defaults: fixture.defaults, discover: { [] },
                                      skillSource: fixture.source,
                                      chooseSkillDestination: { fixture.scope })
        settings.chooseSkillDestination()
        let request = try #require(settings.pendingSkillInstall)
        #expect(request.plan.source == fixture.source)
        #expect(request.plan.destinationScope == fixture.scope)
        #expect(request.plan.destination == fixture.scope.appending(path: "camstudio", directoryHint: .isDirectory))
        #expect(request.plan.existing == .new)
        #expect(request.plan.files == ["SKILL.md", "references/scene-workflow.md"])
        #expect(request.plan.fileCount == 2)
        #expect(request.plan.byteCount == fixture.sourceByteCount)
        #expect(settings.skillInstallStatus == .idle)

        settings.declineSkillInstall()
        #expect(settings.pendingSkillInstall == nil)
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
        #expect(try fixture.scopeEntries() == [])
        #expect(try fixture.outsideText() == "keep")
        #expect(settings.skillInstallStatus == .idle)

        settings.chooseSkillDestination()
        #expect(settings.pendingSkillInstall != nil)
        settings.confirmSkillInstall()
        #expect(settings.pendingSkillInstall == nil)
        #expect(settings.skillInstallStatus == .installed(destination: fixture.destination, updated: false))
        #expect(try fixture.installedText("SKILL.md") == fixture.sourceText("SKILL.md"))
        #expect(try fixture.installedText("references/scene-workflow.md") == fixture.sourceText("references/scene-workflow.md"))
        #expect(try fixture.scopeEntries() == ["camstudio"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.scope.path).filter { $0.contains(".tmp") }.isEmpty)
        #expect(try fixture.outsideText() == "keep")
    }

    @Test func settingsRequiresConfirmationForKnownOwnedUpdateAndShowsUpdateStatus() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let installer = SkillInstaller()
        _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        try fixture.writeSource("SKILL.md", "# CamStudio fixture\nversion: 2\n")
        let settings = StudioSettings(defaults: fixture.defaults, discover: { [] },
                                      skillSource: fixture.source,
                                      chooseSkillDestination: { fixture.scope })
        settings.chooseSkillDestination()
        let request = try #require(settings.pendingSkillInstall)
        #expect(request.plan.existing == .owned)
        settings.confirmSkillInstall()
        #expect(settings.skillInstallStatus == .installed(destination: fixture.destination, updated: true))
        #expect(try fixture.installedText("SKILL.md") == "# CamStudio fixture\nversion: 2\n")
    }

    @Test func settingsRefusesUnrelatedDestinationAndMissingBundledSkill() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let unrelated = fixture.scope.appending(path: "camstudio", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
        try Data("user notes\n".utf8).write(to: unrelated.appending(path: "notes.txt"))
        let settings = StudioSettings(defaults: fixture.defaults, discover: { [] },
                                      skillSource: fixture.source,
                                      chooseSkillDestination: { fixture.scope })
        settings.chooseSkillDestination()
        #expect(settings.pendingSkillInstall == nil)
        guard case .refused(let message) = settings.skillInstallStatus else {
            Issue.record("expected unrelated destination refusal, got \(settings.skillInstallStatus)")
            return
        }
        #expect(message == SkillInstaller.Issue.unrelatedContent.message)
        #expect(try String(contentsOf: unrelated.appending(path: "notes.txt"), encoding: .utf8) == "user notes\n")
        #expect(try fixture.scopeEntries() == ["camstudio"])

        let missing = StudioSettings(defaults: fixture.defaults, discover: { [] },
                                     skillSource: nil,
                                     chooseSkillDestination: { fixture.scope })
        missing.chooseSkillDestination()
        #expect(missing.pendingSkillInstall == nil)
        #expect(missing.skillInstallStatus == .refused(SkillInstaller.Issue.invalidSource.message))
    }

    @Test func settingsCancelsWhenFolderPickerIsDismissed() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let settings = StudioSettings(defaults: fixture.defaults, discover: { [] },
                                      skillSource: fixture.source,
                                      chooseSkillDestination: { nil })
        settings.chooseSkillDestination()
        #expect(settings.pendingSkillInstall == nil)
        #expect(settings.skillInstallStatus == .idle)
        #expect(try fixture.scopeEntries() == [])
    }

    @Test func approvalRefusalAndInstallStringsAreLocalizedInEnglishAndVietnamese() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let settings = StudioSettings(defaults: fixture.defaults, discover: { [] },
                                      skillSource: fixture.source,
                                      chooseSkillDestination: { fixture.scope })
        settings.chooseSkillDestination()
        let view = AgentSkillSection(settings: settings)
        CamLanguage.$override.withValue(false) {
            #expect(view.sectionTitle == "Agent skill")
            #expect(view.installButtonTitle == "Install CamStudio Skill…")
            #expect(view.localDisclosure == "CamStudio copies local skill files into the folder you choose. It does not install or run an agent, change shell profiles, or contact a vendor.")
            #expect(view.sharingDisclosure == "When you later use the skill with your own agent, project text you share may be sent to that agent’s vendor and use your own plan quota. Choose what to share.")
            #expect(view.confirmTitle == "Install CamStudio skill?")
            #expect(view.confirmActionTitle == "Install Skill")
            #expect(view.confirmDestinationNote == "This creates a camstudio folder inside the folder you chose. Nothing outside that folder is changed.")
            #expect(view.confirmUpdateNote == "This replaces the existing CamStudio-owned skill at this location. Other content is left untouched.")
            #expect(SkillInstaller.Issue.symlink.message == "The skill or destination contains a symbolic link. Nothing was installed.")
            #expect(SkillInstaller.Issue.hardLink.message == "The skill contains a hard-linked file. Nothing was installed.")
            #expect(SkillInstaller.Issue.nonRegularFile.message == "The skill contains something that is not a regular file or folder. Nothing was installed.")
            #expect(SkillInstaller.Issue.pathEscape.message == "The skill contains a path outside its folder. Nothing was installed.")
            #expect(SkillInstaller.Issue.tooLarge.message == "The skill is larger than the installer limit. Nothing was installed.")
            #expect(SkillInstaller.Issue.tooManyFiles.message == "The skill contains too many files. Nothing was installed.")
            #expect(SkillInstaller.Issue.tooDeep.message == "The skill folder is nested too deeply. Nothing was installed.")
            #expect(SkillInstaller.Issue.overwriteNotConfirmed.message == "The destination needs explicit confirmation before it is replaced. Nothing was changed.")
            #expect(SkillInstaller.Issue.unrelatedContent.message == "A different folder named “camstudio” already exists there. Nothing was overwritten.")
            #expect(SkillInstaller.Issue.invalidSource.message == "The bundled CamStudio skill is unavailable or incomplete. Reinstall CamStudio.")
            #expect(SkillInstaller.Issue.invalidDestination.message == "Choose an existing local folder for the skill. Nothing was installed.")
            #expect(SkillInstaller.Issue.ioFailure.message == "The skill could not be copied. Existing content was kept.")
        }
        CamLanguage.$override.withValue(true) {
            #expect(view.sectionTitle == "Kỹ năng agent")
            #expect(view.installButtonTitle == "Cài kỹ năng CamStudio…")
            #expect(view.localDisclosure.hasPrefix("CamStudio chỉ sao chép"))
            #expect(view.sharingDisclosure.contains("hạn mức"))
            #expect(view.confirmTitle == "Cài kỹ năng CamStudio?")
            #expect(view.confirmActionTitle == "Cài kỹ năng")
            #expect(view.confirmDestinationNote.contains("camstudio"))
            #expect(view.confirmUpdateNote.contains("CamStudio"))
            #expect(SkillInstaller.Issue.symlink.message != "The skill or destination contains a symbolic link. Nothing was installed.")
            #expect(SkillInstaller.Issue.unrelatedContent.message != "A different folder named “camstudio” already exists there. Nothing was overwritten.")
            #expect(SkillInstaller.Issue.overwriteNotConfirmed.message != "The destination needs explicit confirmation before it is replaced. Nothing was changed.")
        }
        settings.declineSkillInstall()
    }
}

@Suite struct SkillInstallerTests {
    @Test func installCopiesToStagingThenRenamesOnlyInsideChosenScope() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let installer = SkillInstaller()
        let plan = try installer.plan(source: fixture.source, destinationScope: fixture.scope)
        #expect(plan.existing == .new)
        #expect(plan.destination == fixture.destination)
        let summary = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        #expect(summary == .init(destination: fixture.destination, fileCount: 2, byteCount: fixture.sourceByteCount, updated: false))
        #expect(try fixture.installedText("SKILL.md") == fixture.sourceText("SKILL.md"))
        #expect(try fixture.installedText("references/scene-workflow.md") == fixture.sourceText("references/scene-workflow.md"))
        #expect(try fixture.scopeEntries() == ["camstudio"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.destination.path).sorted().contains(".camstudio-skill.json"))
        #expect(try fixture.outsideText() == "keep")
    }

    @Test func refusesOverwriteWithoutConfirmationAndUpdatesOnlyKnownOwnedSkill() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let installer = SkillInstaller()
        _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        try fixture.writeSource("SKILL.md", "# CamStudio fixture\nversion: 2\n")
        try fixture.writeSource("references/new-reference.md", "new reference\n")
        try FileManager.default.removeItem(at: fixture.source.appending(path: "references/scene-workflow.md"))
        #expect(throws: SkillInstaller.Issue.overwriteNotConfirmed) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(try fixture.installedText("SKILL.md") == fixture.sourceText("SKILL.md").replacingOccurrences(of: "version: 2\n", with: ""))
        #expect(try fixture.installedText("references/scene-workflow.md").isEmpty == false)
        #expect(try fixture.scopeEntries() == ["camstudio"])

        let plan = try installer.plan(source: fixture.source, destinationScope: fixture.scope)
        #expect(plan.existing == .owned)
        let summary = try installer.install(source: fixture.source, destinationScope: fixture.scope, confirmedOverwrite: true)
        #expect(summary.updated)
        #expect(try fixture.installedText("SKILL.md") == "# CamStudio fixture\nversion: 2\n")
        #expect(try fixture.installedText("references/new-reference.md") == "new reference\n")
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.appending(path: "references/scene-workflow.md").path))
        #expect(try fixture.scopeEntries() == ["camstudio"])
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.scope.path).allSatisfy { !$0.contains(".tmp") })
    }

    @Test func refusesToOverwriteUnrelatedDestinationEvenWhenConfirmed() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let installer = SkillInstaller()
        let unrelated = fixture.destination
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
        try Data("user notes\n".utf8).write(to: unrelated.appending(path: "notes.txt"))
        #expect(throws: SkillInstaller.Issue.unrelatedContent) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope, confirmedOverwrite: true)
        }
        #expect(try String(contentsOf: unrelated.appending(path: "notes.txt"), encoding: .utf8) == "user notes\n")
        #expect(try FileManager.default.contentsOfDirectory(atPath: unrelated.path) == ["notes.txt"])
        #expect(try fixture.scopeEntries() == ["camstudio"])

        let fileScope = fixture.root.appending(path: "file-scope", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: fileScope, withIntermediateDirectories: false)
        try Data("not a folder\n".utf8).write(to: fileScope.appending(path: "camstudio"))
        #expect(throws: SkillInstaller.Issue.unrelatedContent) {
            _ = try installer.install(source: fixture.source, destinationScope: fileScope, confirmedOverwrite: true)
        }
        #expect(try String(contentsOf: fileScope.appending(path: "camstudio"), encoding: .utf8) == "not a folder\n")
    }

    @Test func refusesToUpdateModifiedOwnedFolder() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let installer = SkillInstaller()
        _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        let added = fixture.destination.appending(path: "notes.txt")
        try Data("unrelated\n".utf8).write(to: added)
        try fixture.writeSource("SKILL.md", "# CamStudio fixture\nversion: 2\n")
        #expect(throws: SkillInstaller.Issue.unrelatedContent) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope, confirmedOverwrite: true)
        }
        #expect(try String(contentsOf: added, encoding: .utf8) == "unrelated\n")
        #expect(try fixture.installedText("SKILL.md") == fixture.sourceText("SKILL.md").replacingOccurrences(of: "version: 2\n", with: ""))
    }

    @Test func refusesSymlinksHardLinksAndNonRegularFiles() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let installer = SkillInstaller()
        let escape = fixture.root.appending(path: "outside-skill.txt")
        try Data("escape\n".utf8).write(to: escape)
        let symlink = fixture.source.appending(path: "escape.md")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: escape)
        #expect(throws: SkillInstaller.Issue.symlink) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
        #expect(try fixture.scopeEntries() == [])
        try FileManager.default.removeItem(at: symlink)

        let linked = fixture.source.appending(path: "hard-link.md")
        try FileManager.default.linkItem(at: fixture.source.appending(path: "SKILL.md"), to: linked)
        #expect(throws: SkillInstaller.Issue.hardLink) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
        #expect(try fixture.scopeEntries() == [])
        try FileManager.default.removeItem(at: linked)

        let fifo = fixture.source.appending(path: "pipe.md")
        #expect(mkfifo(fifo.path, 0o600) == 0)
        #expect(throws: SkillInstaller.Issue.nonRegularFile) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
        #expect(try fixture.scopeEntries() == [])
        try FileManager.default.removeItem(at: fifo)

        let symlinkSource = fixture.root.appending(path: "source-link")
        try FileManager.default.createSymbolicLink(at: symlinkSource, withDestinationURL: fixture.source)
        #expect(throws: SkillInstaller.Issue.symlink) {
            _ = try installer.plan(source: symlinkSource, destinationScope: fixture.scope)
        }
        let symlinkScope = fixture.root.appending(path: "scope-link")
        try FileManager.default.createSymbolicLink(at: symlinkScope, withDestinationURL: fixture.scope)
        #expect(throws: SkillInstaller.Issue.symlink) {
            _ = try installer.plan(source: fixture.source, destinationScope: symlinkScope)
        }
        let destinationSymlinkScope = fixture.root.appending(path: "destination-symlink-scope")
        try FileManager.default.createDirectory(at: destinationSymlinkScope, withIntermediateDirectories: false)
        let symlinkDestination = destinationSymlinkScope.appending(path: "camstudio")
        try FileManager.default.createSymbolicLink(at: symlinkDestination, withDestinationURL: fixture.root)
        #expect(throws: SkillInstaller.Issue.symlink) {
            _ = try installer.install(source: fixture.source, destinationScope: destinationSymlinkScope, confirmedOverwrite: true)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: destinationSymlinkScope.path) == ["camstudio"])
    }

    @Test func refusesPathsEscapingTheChosenFolder() throws {
        #expect(throws: SkillInstaller.Issue.pathEscape) { _ = try SkillInstaller.relativeComponents("../escape.md") }
        #expect(throws: SkillInstaller.Issue.pathEscape) { _ = try SkillInstaller.relativeComponents("references/../../escape.md") }
        #expect(throws: SkillInstaller.Issue.pathEscape) { _ = try SkillInstaller.relativeComponents("/absolute.md") }
        #expect(throws: SkillInstaller.Issue.pathEscape) { _ = try SkillInstaller.relativeComponents("references//scene.md") }
        #expect(throws: SkillInstaller.Issue.pathEscape) { _ = try SkillInstaller.relativeComponents(".") }
        #expect(throws: SkillInstaller.Issue.pathEscape) { _ = try SkillInstaller.relativeComponents("") }
        #expect(try SkillInstaller.relativeComponents("references/scene-workflow.md") == ["references", "scene-workflow.md"])
    }

    @Test func refusesOversizedTreesTooManyFilesAndTooDeepNesting() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let installer = SkillInstaller()
        try fixture.writeSource("large.bin", String(repeating: "a", count: SkillInstaller.maximumFileBytes + 1))
        #expect(throws: SkillInstaller.Issue.tooLarge) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
        #expect(try fixture.scopeEntries() == [])
        try FileManager.default.removeItem(at: fixture.source.appending(path: "large.bin"))

        let chunk = String(repeating: "a", count: 200 * 1024)
        for index in 0..<3 {
            try fixture.writeSource("chunk-\(index).bin", chunk)
        }
        #expect(throws: SkillInstaller.Issue.tooLarge) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
        for index in 0..<3 {
            try FileManager.default.removeItem(at: fixture.source.appending(path: "chunk-\(index).bin"))
        }

        for index in 0..<SkillInstaller.maximumFileCount {
            try fixture.writeSource("references/extra-\(index).md", "x")
        }
        #expect(throws: SkillInstaller.Issue.tooManyFiles) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
        for index in 0..<SkillInstaller.maximumFileCount {
            try FileManager.default.removeItem(at: fixture.source.appending(path: "references/extra-\(index).md"))
        }

        var nested = "references"
        for index in 0...SkillInstaller.maximumDepth {
            nested += "/level\(index)"
        }
        try fixture.writeSource("\(nested)/deep.md", "deep")
        #expect(throws: SkillInstaller.Issue.tooDeep) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(!FileManager.default.fileExists(atPath: fixture.destination.path))
    }

    @Test func refusesInvalidSourceAndDestinationWithoutWriting() throws {
        let fixture = try SkillFixture()
        defer { fixture.cleanup() }
        let installer = SkillInstaller()
        try FileManager.default.removeItem(at: fixture.source.appending(path: "SKILL.md"))
        #expect(throws: SkillInstaller.Issue.invalidSource) {
            _ = try installer.install(source: fixture.source, destinationScope: fixture.scope)
        }
        #expect(try fixture.scopeEntries() == [])
        try fixture.writeSource("SKILL.md", "# restored\n")
        let missingScope = fixture.root.appending(path: "missing-scope")
        #expect(throws: SkillInstaller.Issue.invalidDestination) {
            _ = try installer.install(source: fixture.source, destinationScope: missingScope)
        }
        #expect(!FileManager.default.fileExists(atPath: missingScope.path))
    }
}

private struct SkillFixture {
    let root: URL
    let source: URL
    let scope: URL
    let defaults: UserDefaults
    let defaultsSuite: String

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "CamStudioSkillTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        root = base
        source = base.appending(path: "fixture-skill", directoryHint: .isDirectory)
        scope = base.appending(path: "chosen-scope", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source.appending(path: "references", directoryHint: .isDirectory),
                                                withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: scope, withIntermediateDirectories: true)
        try Data("# CamStudio fixture\n".utf8).write(to: source.appending(path: "SKILL.md"))
        try Data("fixture scene workflow\n".utf8).write(to: source.appending(path: "references/scene-workflow.md"))
        try Data("keep".utf8).write(to: base.appending(path: "outside-skill.txt"))
        let suite = "CamStudio.SkillInstallTests.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { throw CocoaError(.fileWriteUnknown) }
        self.defaults = defaults
        self.defaultsSuite = suite
    }

    var destination: URL { scope.appending(path: "camstudio", directoryHint: .isDirectory) }

    var sourceByteCount: Int {
        sourceText("SKILL.md").utf8.count + sourceText("references/scene-workflow.md").utf8.count
    }

    func sourceText(_ relative: String) -> String {
        (try? String(contentsOf: source.appending(path: relative), encoding: .utf8)) ?? ""
    }

    func installedText(_ relative: String) throws -> String {
        try String(contentsOf: destination.appending(path: relative), encoding: .utf8)
    }

    func scopeEntries() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: scope.path).sorted()
    }

    func outsideText() throws -> String {
        try String(contentsOf: root.appending(path: "outside-skill.txt"), encoding: .utf8)
    }

    func writeSource(_ relative: String, _ text: String) throws {
        let url = source.appending(path: relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func cleanup() {
        defaults.removePersistentDomain(forName: defaultsSuite)
        let parent = root
        if FileManager.default.fileExists(atPath: parent.path) {
            chmod(parent.path, 0o700)
        }
        try? FileManager.default.removeItem(at: parent)
    }
}
