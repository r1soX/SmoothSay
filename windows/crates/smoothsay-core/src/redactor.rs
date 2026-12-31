use std::collections::HashMap;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RedactionResult {
    pub redacted: String,
    pub mapping: HashMap<String, String>,
}

/// Redacts common API tokens (`sk-...`, `ghp_...`, `AKIA...`) before sending text to external LLMs,
/// and restores them deterministically afterward.
pub fn redact_secrets(input: &str) -> RedactionResult {
    let prefixes = ["sk-", "ghp_", "gho_", "glpat-", "AKIA", "xoxb-", "xoxp-"];
    let mut mapping = HashMap::new();
    let mut out = String::with_capacity(input.len());
    let mut counter = 1usize;

    for (idx, token) in input.split_inclusive(|c: char| c.is_whitespace()).enumerate() {
        let _ = idx;
        let trimmed = token.trim_end_matches(|c: char| c.is_whitespace() || matches!(c, ',' | '.' | ';' | ')' | '"' | '\''));
        let suffix = &token[trimmed.len()..];
        let matched = prefixes.iter().any(|p| trimmed.starts_with(p)) && trimmed.len() >= 12;

        if matched {
            let placeholder = format!("__SMOOTHSAY_SECRET_{counter}__");
            counter += 1;
            mapping.insert(placeholder.clone(), trimmed.to_string());
            out.push_str(&placeholder);
            out.push_str(suffix);
        } else {
            out.push_str(token);
        }
    }

    RedactionResult {
        redacted: out,
        mapping,
    }
}

pub fn restore_secrets(text: &str, mapping: &HashMap<String, String>) -> String {
    let mut restored = text.to_string();
    for (placeholder, original) in mapping {
        restored = restored.replace(placeholder, original);
    }
    restored
}
