import Foundation
import StudioCore

/// One separate, one-call character proposal over the existing text runner.
/// The model returns data only; Core's `CharacterDefinition` validation enforces the bounded choices.
public struct CharacterPropose: Sendable {
    private let process: ProviderProcess
    private let qualification: ProviderQualificationService

    public init(storage: URL) {
        process = ProviderProcess(storage: storage)
        qualification = ProviderQualificationService(storage: storage)
    }

    init(process: ProviderProcess, testExecutable: ExecutableIdentity, version: String) {
        self.process = process
        qualification = ProviderQualificationService(process: process, testExecutable: testExecutable, version: version)
    }

    /// The exact prompt shown before consent; it lists every bounded choice from the shipped base character.
    public static func prompt(base: CharacterBase = .host, request: String = "") -> String {
        let proportions = base.proportions.keys.sorted().map { key in
            let range = base.proportions[key]!
            return "\(key): \(range.lowerBound)...\(range.upperBound)"
        }.joined(separator: ", ")
        let outfit = base.outfit.keys.sorted().map { key in
            "\(key): " + (base.outfit[key] ?? []).joined(separator: ", ")
        }.joined(separator: "; ")
        let trimmed = request.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        You write ONE CamStudio character definition JSON object using only the bounded choices listed below.
        Return JSON only, with no prose or code fences.
        Base character: \(base.id)
        Name: lowercase slug [a-z0-9_-], 1-32 characters
        Proportions: \(proportions)
        Palette slots (#RRGGBB values): \(base.paletteSlots.sorted().joined(separator: ", "))
        Outfit choices: \(outfit)
        Poses (sorted non-empty subset): \(base.poses.sorted().joined(separator: ", "))
        Expressions (sorted non-empty subset): \(base.expressions.sorted().joined(separator: ", "))
        """ + (trimmed.isEmpty ? "" : "\nRequest: \(trimmed)")
    }

    /// Builds the one-call operation whose exact prompt and purpose are bound by the consent.
    public static func operation(id: UUID = UUID(), baseRevisionID: UUID, route: ProviderRoute,
                                 base: CharacterBase = .host, request: String = "") -> ProviderOperation? {
        guard route.capability == .text else { return nil }
        return ProviderOperation(id: id, baseRevisionID: baseRevisionID, route: route, purpose: .characterPropose,
                                 prompt: prompt(base: base, request: request))
    }

    /// One call only. Reusing a consent, using another operation's consent, or changing the route fails before spawn.
    public func characterPropose(_ operation: ProviderOperation, consent: ProviderConsent,
                                 authorization: ProviderAuthorization, explicitChoice: URL? = nil,
                                 progress: @escaping @Sendable (ProviderProgress) -> Void = { _ in })
        async -> Result<CharacterDefinition, ProviderFailure> {
        guard operation.purpose == .characterPropose, operation.route.capability == .text,
              operation.attachmentDigests.isEmpty else { return .failure(.denied) }
        let promptBytes = operation.prompt.utf8.count
        guard promptBytes > 0, promptBytes <= 65_536 else {
            return .failure(.invalidOutput(at: "stdin", rule: "character prompt must be 1 to 64 KiB"))
        }
        switch await qualification.authorizedInstallation(operation.route, authorization: authorization,
                                                          explicitChoice: explicitChoice) {
        case .failure(let failure):
            return .failure(failure)
        case .success(let installed):
            return await TextCLICommand.run(process, installed: installed, operation: operation, consent: consent,
                                            shape: Self.shape, progress: progress, decode: Self.decode)
        }
    }

    private static let shape: ProviderShape = makeShape(base: .host)

    private static func makeShape(base: CharacterBase) -> ProviderShape {
        let proportions = Dictionary(uniqueKeysWithValues: base.proportions.keys.sorted().map { ($0, ProviderShape.number) })
        let palette = Dictionary(uniqueKeysWithValues: base.paletteSlots.sorted().map { ($0, ProviderShape.string) })
        let outfit = Dictionary(uniqueKeysWithValues: base.outfit.keys.sorted().map { key in
            (key, ProviderShape.anyOf((base.outfit[key] ?? []).sorted().map { .literal($0) }))
        })
        let poses = ProviderShape.array(.anyOf(base.poses.sorted().map(ProviderShape.literal)))
        let expressions = ProviderShape.array(.anyOf(base.expressions.sorted().map(ProviderShape.literal)))
        return .object([
            "name": .string,
            "base": .literal(base.id),
            "proportions": .object(proportions),
            "palette": .object(palette),
            "outfit": .object(outfit),
            "poses": poses,
            "expressions": expressions,
        ])
    }

    private static func decode(_ payload: [String: Any]) -> Result<CharacterDefinition, ProviderFailure> {
        Result { () throws(ProviderFailure) -> CharacterDefinition in
            let bytes: Data
            do { bytes = try JSONSerialization.data(withJSONObject: payload) } catch {
                throw .invalidOutput(at: "$", rule: "character definition is not valid JSON")
            }
            let definition: CharacterDefinition
            do { definition = try JSONDecoder().decode(CharacterDefinition.self, from: bytes) } catch let error as DecodingError {
                throw .invalidOutput(at: "$", rule: "character definition field mismatch: \(decodingRule(error))")
            } catch {
                throw .invalidOutput(at: "$", rule: "character definition field mismatch")
            }
            do { try definition.validate() } catch {
                throw .invalidOutput(at: "$", rule: "character definition outside bounded choices")
            }
            return definition
        }
    }

    private static func decodingRule(_ error: DecodingError) -> String {
        switch error {
        case .typeMismatch(_, _): "decoded type mismatch"
        case .valueNotFound(_, _): "required decoded value missing"
        case .keyNotFound(_, _): "required decoded key missing"
        case .dataCorrupted(_): "invalid decoded value"
        @unknown default: "typed decoding failed"
        }
    }
}
