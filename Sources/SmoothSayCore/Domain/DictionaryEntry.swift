import Foundation

/// A user-defined vocabulary entry used to guide STT recognition and post-processing normalization.
public struct DictionaryEntry: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public let term: String
    public let replacement: String?

    /// Creates a validated dictionary entry, trimming surrounding whitespace and rejecting empty terms.
    public init?(id: UUID = UUID(), term: String, replacement: String? = nil) {
        let normalizedTerm = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTerm.isEmpty else {
            return nil
        }

        let normalizedReplacement = replacement?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedReplacement: String? = if let normalizedReplacement, !normalizedReplacement.isEmpty {
            normalizedReplacement
        } else {
            nil
        }

        self.id = id
        self.term = normalizedTerm
        self.replacement = resolvedReplacement
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case term
        case replacement
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let id = try container.decode(UUID.self, forKey: .id)
        let term = try container.decode(String.self, forKey: .term)
        let replacement = try container.decodeIfPresent(String.self, forKey: .replacement)

        guard let entry = Self(id: id, term: term, replacement: replacement) else {
            throw DecodingError.dataCorruptedError(
                forKey: .term,
                in: container,
                debugDescription: "DictionaryEntry term must not be empty."
            )
        }

        self = entry
    }
}
