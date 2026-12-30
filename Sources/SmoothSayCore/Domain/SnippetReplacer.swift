import Foundation

/// Deterministically expands user-defined dictionary replacements (voice snippets)
/// in transcribed text using Unicode-aware, case-insensitive word-boundary matching.
public enum SnippetReplacer {
    /// Replaces occurrences of every dictionary entry that specifies a non-empty `replacement`.
    /// Longer phrases are matched first so multi-word snippets take precedence over shorter ones.
    public static func apply(to text: String, entries: [DictionaryEntry]) -> String {
        guard !text.isEmpty else { return text }

        let snippets = entries
            .compactMap { entry -> (term: String, replacement: String)? in
                guard let replacement = entry.replacement, !replacement.isEmpty else {
                    return nil
                }
                return (entry.term, replacement)
            }
            .sorted { $0.term.count > $1.term.count }

        guard !snippets.isEmpty else { return text }

        var result = text
        for snippet in snippets {
            let escapedTerm = NSRegularExpression.escapedPattern(for: snippet.term)
            let pattern = "(?<![\\p{L}\\p{N}_])\(escapedTerm)(?![\\p{L}\\p{N}_])"
            guard let regex = try? NSRegularExpression(
                pattern: pattern,
                options: [.caseInsensitive, .useUnicodeWordBoundaries]
            ) else {
                continue
            }

            let escapedReplacement = NSRegularExpression.escapedTemplate(for: snippet.replacement)
            let fullRange = NSRange(result.startIndex..<result.endIndex, in: result)
            result = regex.stringByReplacingMatches(
                in: result,
                options: [],
                range: fullRange,
                withTemplate: escapedReplacement
            )
        }

        return result
    }
}
