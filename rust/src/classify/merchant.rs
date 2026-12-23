use std::sync::OnceLock;

use regex::Regex;

const ACRONYMS: &[&str] = &[
    "ATM", "SLT", "CEB", "LECO", "NWSDB", "HNB", "NTB", "NDB", "NSB", "BOC", "KFC", "LIOC",
];

fn prefix_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?i)^(?:pay\*|pos\*|crv\*|sq\s*\*|pos\s+)").expect("prefix regex"))
}

fn terminal_id_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)(?:\btid(?:\s*[:#-]\s*|\s+)[a-z0-9-]+|\btid\d+\b|#\d+)")
            .expect("terminal id regex")
    })
}

fn trailing_location_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)\s+(?:sri\s+lanka|colombo(?:\s+\d+)?|lk)$").expect("location regex")
    })
}

/// Normalizes noisy POS/SMS merchant descriptors into a clean display name.
pub fn normalize_merchant(raw: &str) -> String {
    let mut cleaned = raw.trim().to_string();

    while let Some(m) = prefix_re().find(&cleaned) {
        cleaned = cleaned[m.end()..].trim_start().to_string();
    }

    cleaned = terminal_id_re().replace_all(&cleaned, " ").into_owned();
    cleaned = cleaned.replace('*', " ");
    cleaned = cleaned.split_whitespace().collect::<Vec<_>>().join(" ");

    loop {
        let stripped = trailing_location_re().replace(&cleaned, "").into_owned();
        if stripped == cleaned {
            break;
        }
        cleaned = stripped.trim_end_matches(&[' ', ',', '-', '/'][..]).to_string();
    }

    cleaned = cleaned.trim_matches(&[' ', ',', '-', '/'][..]).to_string();
    if cleaned.is_empty() {
        return String::new();
    }

    cleaned
        .split_whitespace()
        .map(title_case_token)
        .collect::<Vec<_>>()
        .join(" ")
}

fn title_case_token(token: &str) -> String {
    let mut out = String::with_capacity(token.len());
    let mut start = 0;

    for (idx, ch) in token.char_indices() {
        if ch == '-' || ch == '/' {
            out.push_str(&title_case_segment(&token[start..idx]));
            out.push(ch);
            start = idx + ch.len_utf8();
        }
    }
    out.push_str(&title_case_segment(&token[start..]));
    out
}

fn title_case_segment(segment: &str) -> String {
    let core = segment.trim_matches(|c: char| !c.is_alphanumeric());
    if !core.is_empty() && ACRONYMS.iter().any(|acr| acr.eq_ignore_ascii_case(core)) {
        return segment.to_uppercase();
    }

    let mut seen_alpha = false;
    let mut out = String::with_capacity(segment.len());
    for ch in segment.chars() {
        if !seen_alpha && ch.is_alphabetic() {
            out.extend(ch.to_uppercase());
            seen_alpha = true;
        } else {
            out.extend(ch.to_lowercase());
        }
    }
    out
}
