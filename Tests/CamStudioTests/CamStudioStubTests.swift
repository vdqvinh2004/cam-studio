import Testing
@testable import CamStudio

@Test func camStudioDefinesStableDocumentAndReleaseIdentity() {
    #expect(CamStudioApp.projectType.identifier == "com.camstudio.project")
    #expect(CamStudioApp.identity.bundleIdentifier == "com.camstudio.CamStudio")
    #expect(CamStudioApp.identity.repository == "vdqvinh2004/cam-studio")
}
