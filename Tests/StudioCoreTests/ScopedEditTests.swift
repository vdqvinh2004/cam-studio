import Foundation
import StudioCore
import Testing

@Test func editIntentRoundTripsOnlyTheProposedOperationAndBase() throws {
    let intent = EditIntent(baseRevisionID: UUID(), episodeID: UUID(),
                            operation: .gradeScene(shotID: UUID(), grade: .darker))
    let bytes = try JSONEncoder().encode(intent)
    #expect(try JSONDecoder().decode(EditIntent.self, from: bytes) == intent)
    let json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
    #expect(Set(json.keys) == ["baseRevisionID", "episodeID", "operation"])
}
