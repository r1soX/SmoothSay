use crate::domain::DictionaryEntry;

/// Expands spoken dictionary snippets case-insensitively on Unicode word boundaries,
/// prioritizing longer multi-word phrases first (parity with `SnippetReplacer.swift`).
pub fn expand_snippets(input: &str, entries: &[DictionaryEntry]) -> String {
    if input.is_empty() || entries.is_empty() {
        return input.to_string();
    }

    let mut active: Vec<(&str, &str)> = entries
        .iter()
        .filter_map(|e| {
            let spoken = e.spoken.trim();
            let replacement = e.replacement.trim();
            if spoken.is_empty() || replacement.is_empty() {
                None
            } else {
                Some((spoken, replacement))
            }
        })
        .collect();

    active.sort_by(|a, b| b.0.chars().count().cmp(&a.0.chars().count()));

    let mut result = input.to_string();
    for (spoken, replacement) in active {
        result = replace_word_bounded_case_insensitive(&result, spoken, replacement);
    }
    result
}

fn is_word_char(c: char) -> bool {
    c.is_alphanumeric() || c == '_'
}

fn replace_word_bounded_case_insensitive(text: &str, needle: &str, replacement: &str) -> String {
    let text_chars: Vec<char> = text.chars().collect();
    let text_lower: Vec<char> = text_chars
        .iter()
        .flat_map(|c| c.to_lowercase())
        .collect();
    let needle_lower: Vec<char> = needle.chars().flat_map(|c| c.to_lowercase()).collect();

    // Only apply fast index-aligned replacement when 1:1 char lowercase mapping holds.
    if text_chars.len() != text_lower.len() || needle_lower.is_empty() || needle_lower.len() > text_chars.len() {
        return text.to_string();
    }

    let mut out = String::with_capacity(text.len());
    let mut i = 0;
    let n = needle_lower.len();

    while i < text_chars.len() {
        if i + n <= text_chars.len() && text_lower[i..i + n] == needle_lower[..] {
            let left_ok = i == 0 || !is_word_char(text_chars[i - 1]);
            let right_ok = i + n == text_chars.len() || !is_word_char(text_chars[i + n]);
            if left_ok && right_ok {
                out.push_str(replacement);
                i += n;
                continue;
            }
        }
        out.push(text_chars[i]);
        i += 1;
    }
    out
}
