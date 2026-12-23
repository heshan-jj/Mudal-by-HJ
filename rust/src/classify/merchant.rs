use std::sync::OnceLock;

use regex::Regex;

const ACRONYMS: &[&str] = &[
    "ATM", "SLT", "CEB", "LECO", "NWSDB", "HNB", "NTB", "NDB", "NSB", "BOC", "KFC", "LIOC",
    "CEFTS", "POS", "NSBM", "MMC", "ICBS",
];

fn prefix_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)^(?:pay\*|pos\*|crv\*|sq\s*\*|pos\s+|ecom\s+|vishwa\s*-\s*)")
            .expect("prefix regex")
    })
}

fn ecom_rev_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?i)^ecom/rev\s+").expect("ecom rev regex"))
}

fn tfr_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(r"(?i)^tfr\s+(?:vishwa\s+)?(.*?)(?:\s*-\s*\d{4,}\S*)?$").expect("tfr regex")
    })
}

fn terminal_id_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"(?i)(?:\btid(?:\s*[:#-]\s*|\s+)[a-z0-9-]+|\btid\d+\b|\bT\d{6,}\b|\bMASTTERM\b|#\d+)",
        )
        .expect("terminal id regex")
    })
}

fn trailing_noise_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| {
        Regex::new(
            r"(?i)(?:\s+-\s+\d{5,}\S*|\s+\(\s*[a-z]{2}\s+\d{5,}|\s+\d{6,}|\s+(?:sri\s+lanka|colombo(?:\s+\d+)?|homagama|chomagama|pitipana|kurunegala|kglk|lk|us|cash\s+set)|\s+(?:co|mo|si|ku|ma)\b(?:\s+\d{5,})?)$",
        )
        .expect("trailing noise regex")
    })
}

fn uber_digits_re() -> &'static Regex {
    static RE: OnceLock<Regex> = OnceLock::new();
    RE.get_or_init(|| Regex::new(r"(?i)^uber\s+\d+$").expect("uber digits regex"))
}

/// Normalizes noisy POS/SMS merchant descriptors into a clean Sri Lankan display name.
pub fn normalize_merchant(raw: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return String::new();
    }

    let lower = trimmed.to_ascii_lowercase();
    if lower.starts_with("ceftlv-") {
        return "CEFTS Transfer".to_string();
    }
    if lower.starts_with("trrr/") {
        return "Transfer Inward".to_string();
    }
    if lower.starts_with("vsrpmt-") {
        return "Visa Recurring Payment".to_string();
    }
    if lower.starts_with("ipay_ct-") {
        return "iPay Transfer".to_string();
    }
    if lower.starts_with("interest:") {
        return "Bank Interest".to_string();
    }

    let mut is_refund = false;
    let mut cleaned = trimmed.to_string();

    if let Some(m) = ecom_rev_re().find(&cleaned) {
        is_refund = true;
        cleaned = cleaned[m.end()..].trim_start().to_string();
    } else if let Some(caps) = tfr_re().captures(&cleaned) {
        let note = caps.get(1).map(|m| m.as_str().trim()).unwrap_or("");
        if note.is_empty() || note == "-" {
            return "Vishwa Transfer".to_string();
        }
        cleaned = note.to_string();
    } else {
        while let Some(m) = prefix_re().find(&cleaned) {
            let next = cleaned[m.end()..].trim_start();
            if next.is_empty() {
                // "Vishwa-" with no trailing note
                return "Vishwa Transfer".to_string();
            }
            cleaned = next.to_string();
        }
    }

    // Normalize underscores and asterisks into clean separators.
    cleaned = terminal_id_re().replace_all(&cleaned, " ").into_owned();
    cleaned = cleaned.replace('*', " ");
    cleaned = cleaned.replace(" _ ", " - ");
    cleaned = cleaned.replace('_', " ");
    cleaned = cleaned.split_whitespace().collect::<Vec<_>>().join(" ");

    loop {
        let stripped = trailing_noise_re().replace(&cleaned, "").into_owned();
        if stripped == cleaned {
            break;
        }
        cleaned = stripped
            .trim_end_matches(&[' ', ',', '-', '/', '('][..])
            .to_string();
    }

    cleaned = cleaned
        .trim_matches(&[' ', ',', '-', '/', '('][..])
        .to_string();
    if cleaned.is_empty() {
        return String::new();
    }

    // Well-known cleanups for common Sri Lankan SMS truncations.
    let lower_clean = cleaned.to_ascii_lowercase();
    if lower_clean.contains("google spotify") {
        cleaned = "Spotify".to_string();
    } else if lower_clean.starts_with("dialog axiata") {
        cleaned = "Dialog Axiata".to_string();
    } else if uber_digits_re().is_match(&cleaned) {
        cleaned = "Uber".to_string();
    } else if lower_clean.starts_with("pickme ride") {
        cleaned = "PickMe Ride".to_string();
    } else if lower_clean.starts_with("pickme food") {
        cleaned = "PickMe Food".to_string();
    } else if lower_clean == "pickme" {
        cleaned = "PickMe".to_string();
    } else if lower_clean.starts_with("perera - sons") {
        cleaned = cleaned.replacen(" - ", " & ", 1);
    }

    let formatted = if matches!(cleaned.as_str(), "PickMe" | "PickMe Ride" | "PickMe Food" | "Spotify" | "Dialog Axiata" | "Uber") {
        cleaned
    } else {
        cleaned
            .split_whitespace()
            .map(title_case_token)
            .collect::<Vec<_>>()
            .join(" ")
    };

    if is_refund {
        format!("{formatted} (Refund)")
    } else {
        formatted
    }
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
