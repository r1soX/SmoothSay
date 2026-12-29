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
}
