import Foundation

/// Immutable mapping from redaction placeholders (e.g. `"__SECRET_1__"`) back to original secrets.
public struct RedactionVault: Sendable, Equatable {
    public let entries: [String: String]

    public var isEmpty: Bool {
        entries.isEmpty
    }

    public var count: Int {
        entries.count
    }

    public init(entries: [String: String] = [:]) {
        self.entries = entries
    }
}

/// Output of ``SecretRedactor/redact(_:)`` containing sanitized text and its restoration vault.
public struct RedactionResult: Sendable, Equatable {
    public let sanitizedText: String
    public let vault: RedactionVault

    public init(sanitizedText: String, vault: RedactionVault) {
        self.sanitizedText = sanitizedText
        self.vault = vault
    }
}

private struct SecretDetectionRule: @unchecked Sendable {
    let regex: NSRegularExpression
    let captureGroup: Int
    let trimTrailingDot: Bool
    let validator: @Sendable (String) -> Bool

    init?(
        pattern: String,
        options: NSRegularExpression.Options = [],
        captureGroup: Int = 0,
        trimTrailingDot: Bool = false,
        validator: @escaping @Sendable (String) -> Bool = { _ in true }
    ) {
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        self.regex = compiled
        self.captureGroup = captureGroup
        self.trimTrailingDot = trimTrailingDot
        self.validator = validator
    }
}

private struct SecretCandidateMatch {
    let range: Range<String.Index>
    let secret: String
}

/// Deterministic, zero-I/O secret detector and restorer executed before non-localhost LLM calls.
public enum SecretRedactor {
    private static let placeholderRegex = try? NSRegularExpression(pattern: "__SECRET_\\d+__")
    private static let exactPlaceholderRegex = try? NSRegularExpression(pattern: "^__SECRET_\\d+__$")

    private static let secretKeywordsPattern =
        "(?:password|passwd|pwd|api[_-]?key|secret[_-]?key|client[_-]?secret|"
        + "access[_-]?key|private[_-]?key|signing[_-]?key|encryption[_-]?key|"
        + "auth[_-]?token|access[_-]?token|refresh[_-]?token|bearer[_-]?token|"
        + "api[_-]?token|secret|token|пароль|токен|секрет|апи_ключ|api_ключ|секретный_ключ)"

    private static let rules: [SecretDetectionRule] = {
        let keywordPrefix =
            "(?i)(?<![\\p{L}\\p{N}_])" + secretKeywordsPattern + "(?![\\p{L}\\p{N}_])\\s*(?::=|[:=])\\s*"

        let candidates: [SecretDetectionRule?] = [
            // 1. PEM private key blocks (highest priority so inner base64 is not split)
            SecretDetectionRule(
                pattern: "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\\s\\S]*?-----END [A-Z0-9 ]*PRIVATE KEY-----"
            ),
            // 2. URL credentials: scheme://user:pass@host
            SecretDetectionRule(
                pattern: "[A-Za-z][A-Za-z0-9+.-]*://([^/\\s:@]*:[^/\\s@]+)@[^\\s/@]+",
                captureGroup: 1
            ),
            // 3. JSON Web Tokens (3-part base64url starting with eyJ)
            SecretDetectionRule(
                pattern: "\\beyJ[A-Za-z0-9_-]{8,}\\.eyJ[A-Za-z0-9_-]{6,}\\.[A-Za-z0-9_-]{8,}\\b"
            ),
            // 4. Structured provider keys & tokens
            SecretDetectionRule(pattern: "\\bsk-(?:proj|ant|svcacct|admin|or)-[A-Za-z0-9_-]{12,}\\b"),
            SecretDetectionRule(pattern: "\\bsk-[A-Za-z0-9_-]{20,}\\b"),
            SecretDetectionRule(pattern: "\\b[rs]k_(?:live|test)_[A-Za-z0-9]{16,}\\b"),
            SecretDetectionRule(pattern: "\\bgithub_pat_[A-Za-z0-9_]{20,}\\b"),
            SecretDetectionRule(pattern: "\\bgh[pousr]_[A-Za-z0-9]{20,}\\b"),
            SecretDetectionRule(pattern: "\\bxox[baprs]-[A-Za-z0-9-]{10,}\\b"),
            SecretDetectionRule(pattern: "\\b(?:AKIA|ASIA|AROA|AIDA)[0-9A-Z]{16}\\b"),
            SecretDetectionRule(pattern: "\\bgsk_[A-Za-z0-9]{16,}\\b"),
            SecretDetectionRule(pattern: "\\bAIza[0-9A-Za-z_-]{20,}\\b"),
            SecretDetectionRule(pattern: "\\bhf_[A-Za-z0-9]{16,}\\b"),
            SecretDetectionRule(pattern: "\\bnpm_[A-Za-z0-9]{20,}\\b"),
            SecretDetectionRule(pattern: "\\bpypi-[A-Za-z0-9_-]{20,}\\b"),
            // 5. Authorization Bearer <token>
            SecretDetectionRule(
                pattern: "(?i)\\bbearer\\s+([A-Za-z0-9._~+/=-]{8,})",
                captureGroup: 1,
                trimTrailingDot: true,
                validator: { isLikelyBearerToken($0) }
            ),
            // 6. Keyword-adjacent secrets (quoted and unquoted, English & Russian)
            SecretDetectionRule(
                pattern: keywordPrefix + "\"([^\"\\r\\n]{4,})\"",
                captureGroup: 1,
                validator: { isLikelyKeywordSecret($0, isQuoted: true) }
            ),
            SecretDetectionRule(
                pattern: keywordPrefix + "'([^'\\r\\n]{4,})'",
                captureGroup: 1,
                validator: { isLikelyKeywordSecret($0, isQuoted: true) }
            ),
            SecretDetectionRule(
                pattern: keywordPrefix + "([^\\s\"'`,;)}\\]" + "]{6,})",
                captureGroup: 1,
                trimTrailingDot: true,
                validator: { isLikelyKeywordSecret($0, isQuoted: false) }
            ),
        ]

        return candidates.compactMap { $0 }
    }()

    /// Replaces detected secrets with indexed placeholders (`__SECRET_1__`, `__SECRET_2__`, ...)
    /// and returns the sanitized text alongside a vault for local restoration.
    public static func redact(_ text: String) -> RedactionResult {
        guard !text.isEmpty else {
            return RedactionResult(sanitizedText: text, vault: RedactionVault())
        }

        let matches = collectNonOverlappingMatches(in: text)
        guard !matches.isEmpty else {
            return RedactionResult(sanitizedText: text, vault: RedactionVault())
        }

        var output = ""
        output.reserveCapacity(text.count)

        var entries: [String: String] = [:]
        var secretToPlaceholder: [String: String] = [:]
        var nextIndex = 1
        var cursor = text.startIndex

        for match in matches {
            if cursor < match.range.lowerBound {
                output.append(contentsOf: text[cursor..<match.range.lowerBound])
            }

            let placeholder: String
            if let existing = secretToPlaceholder[match.secret] {
                placeholder = existing
            } else {
                var candidate = "__SECRET_\(nextIndex)__"
                while text.contains(candidate) || entries[candidate] != nil {
                    nextIndex += 1
                    candidate = "__SECRET_\(nextIndex)__"
                }
                nextIndex += 1
                placeholder = candidate
                entries[placeholder] = match.secret
                secretToPlaceholder[match.secret] = placeholder
            }

            output.append(placeholder)
            cursor = match.range.upperBound
        }

        if cursor < text.endIndex {
            output.append(contentsOf: text[cursor..<text.endIndex])
        }

        return RedactionResult(
            sanitizedText: output,
            vault: RedactionVault(entries: entries)
        )
    }

    /// Restores placeholders from `vault` in a single pass.
    /// Dropped or corrupted placeholders are left safely untouched without leaking secrets.
    public static func restore(_ text: String, using vault: RedactionVault) -> String {
        guard !vault.isEmpty, !text.isEmpty, let regex = placeholderRegex else {
            return text
        }

        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: fullRange)
        guard !matches.isEmpty else {
            return text
        }

        var output = ""
        output.reserveCapacity(text.count)
        var cursor = text.startIndex

        for match in matches {
            guard let swiftRange = Range(match.range, in: text) else {
                continue
            }
            if cursor < swiftRange.lowerBound {
                output.append(contentsOf: text[cursor..<swiftRange.lowerBound])
            }
            let placeholder = String(text[swiftRange])
            if let secret = vault.entries[placeholder] {
                output.append(secret)
            } else {
                output.append(placeholder)
            }
            cursor = swiftRange.upperBound
        }

        if cursor < text.endIndex {
            output.append(contentsOf: text[cursor..<text.endIndex])
        }

        return output
    }

    private static func collectNonOverlappingMatches(in text: String) -> [SecretCandidateMatch] {
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        var accepted: [SecretCandidateMatch] = []

        for rule in rules {
            let regexMatches = rule.regex.matches(in: text, options: [], range: fullRange)
            for match in regexMatches {
                guard match.numberOfRanges > rule.captureGroup else {
                    continue
                }
                let nsRange = match.range(at: rule.captureGroup)
                guard nsRange.location != NSNotFound,
                      let rawRange = Range(nsRange, in: text) else {
                    continue
                }

                let adjustedRange = rule.trimTrailingDot
                    ? trimTrailingSentenceDot(in: text, range: rawRange)
                    : rawRange
                guard adjustedRange.lowerBound < adjustedRange.upperBound else {
                    continue
                }

                let candidate = String(text[adjustedRange])
                guard !isExistingPlaceholder(candidate),
                      rule.validator(candidate) else {
                    continue
                }

                let overlapsExisting = accepted.contains { existing in
                    existing.range.overlaps(adjustedRange)
                }
                if !overlapsExisting {
                    accepted.append(SecretCandidateMatch(range: adjustedRange, secret: candidate))
                }
            }
        }

        return accepted.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func trimTrailingSentenceDot(
        in text: String,
        range: Range<String.Index>
    ) -> Range<String.Index> {
        var end = range.upperBound
        while end > range.lowerBound {
            let prev = text.index(before: end)
            if text[prev] == "." {
                end = prev
            } else {
                break
            }
        }
        return range.lowerBound..<end
    }

    private static func isExistingPlaceholder(_ candidate: String) -> Bool {
        guard let regex = exactPlaceholderRegex else {
            return false
        }
        let range = NSRange(candidate.startIndex..<candidate.endIndex, in: candidate)
        return regex.firstMatch(in: candidate, options: [], range: range) != nil
    }

    private static func isLikelyBearerToken(_ candidate: String) -> Bool {
        guard candidate.count >= 8 else {
            return false
        }

        let hasDigitOrSymbol = candidate.contains { ch in
            ch.isNumber || "._~+/=-".contains(ch)
        }
        if hasDigitOrSymbol {
            return true
        }

        // Reject plain prose words like "authentication" or "Authorization"
        let tail = candidate.dropFirst()
        let hasMixedCaseAfterFirst = candidate.contains(where: \.isLowercase) && tail.contains(where: \.isUppercase)
        return hasMixedCaseAfterFirst
    }

    private static func isLikelyKeywordSecret(_ candidate: String, isQuoted: Bool) -> Bool {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isQuoted ? trimmed.count >= 4 : trimmed.count >= 6 else {
            return false
        }

        let nonSecretLiterals: Set<String> = [
            "true", "false", "null", "nil", "none", "undefined",
            "empty", "redacted", "placeholder", "changeme",
            "your_api_key", "your_token", "пусто", "отсутствует",
        ]
        if nonSecretLiterals.contains(trimmed.lowercased()) {
            return false
        }

        // Reject repeated mask/punctuation characters like "******" or "------"
        if Set(trimmed).count == 1 && !trimmed.contains(where: \.isLetter) && !trimmed.contains(where: \.isNumber) {
            return false
        }

        if isQuoted {
            return true
        }

        // Unquoted values must be ASCII or contain at least one digit or secret symbol
        if trimmed.allSatisfy(\.isASCII) {
            return true
        }
        return trimmed.contains { ch in
            ch.isNumber || "!@#$%^&*_+-=/".contains(ch)
        }
    }
}
