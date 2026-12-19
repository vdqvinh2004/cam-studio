import Foundation

/// Closed ScoreV1 structured-output schema and prompt spec for text providers (T009).
///
/// Like `SceneSchema`, the JSON Schema uses only keywords the existing Claude/Codex structured-output
/// routes accept (`type`, `properties`, `required`, `additionalProperties`, `items`, `enum`). Range
/// limits and cross-field rules stay in `ScoreV1.validate()`, which is the authority.
public enum ScoreSchema {
    public static var jsonSchema: [String: Any] { makeSchema() }

    public static let specText = """
    You compose ONE ScoreV1 JSON object for a 30 s vertical product-review video. Output only UTF-8 JSON: no prose, no code fence, no duplicate keys, no extra keys, no nulls, no comments or model-authored code. All numbers are finite exact integers; ranges are inclusive unless marked otherwise.
    Top level: version=1; tempo 40..240 BPM; 1..4 tracks. Each track has only program 0..127 (integer, a General MIDI melodic program) and notes (1..255 notes). Each note has only startTick, endTick, pitch, velocity, all integers: startTick >= 0; endTick > startTick; endTick <= maxTick; pitch 0..127; velocity 1..127.
    maxTick is the largest integer tick within the 30 s cut at the chosen tempo: floor(30,000,000 * 480 / ((60,000,000 + tempo/2) / tempo)) with integer division (for example 28,800 at 120 BPM). No note may extend past maxTick.
    Use 480 ticks per beat. Notes are monophonic per track/pitch: no overlapping active note on the same channel/pitch (endTick == next startTick is allowed). Across all tracks, <=16 simultaneous active notes. Total events, sum(tracks.notes.count * 2 + 1), <=512 events.
    The encoded score must fit one canonical MIDI file of 14..8192 bytes (<=8192 bytes) with one tempo and one program per track; no sysex, lyrics, samples, external references or extra program changes.
    Use only the closed shape above; missing fields, wrong types, unknown keys and out-of-bounds values are refused.
    """

    private static func makeSchema() -> [String: Any] {
        func closedObject(_ properties: [String: Any], required: [String]) -> [String: Any] {
            ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
        }
        let integer: [String: Any] = ["type": "integer"]
        let note = closedObject([
            "startTick": integer,
            "endTick": integer,
            "pitch": integer,
            "velocity": integer,
        ], required: ["startTick", "endTick", "pitch", "velocity"])
        let track = closedObject([
            "program": integer,
            "notes": ["type": "array", "items": note],
        ], required: ["program", "notes"])
        return closedObject([
            "version": ["type": "integer", "enum": [ScoreLimits.supportedVersion]],
            "tempo": integer,
            "tracks": ["type": "array", "items": track],
        ], required: ["version", "tempo", "tracks"])
    }
}
