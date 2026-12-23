use chrono::{FixedOffset, NaiveDateTime, TimeZone};
use regex::Regex;
use serde::{Deserialize, Serialize};

use crate::error::CoreError;
use crate::sms::filter::parse_lkr_minor;
use crate::sms::{ParsedSms, SmsTemplate};

/// Named extraction slots supported by declarative anchor templates.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SlotKind {
    Amount,
    Merchant,
    Account,
    Balance,
    Date,
}

/// Building block of a declarative SMS template stored in `anchors_json`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TemplatePart {
    Literal(String),
    Slot(SlotKind),
    Wildcard,
}

/// Compiles a JSON-encoded `Vec<TemplatePart>` into a linear case-insensitive regex.
pub fn compile_anchors(anchors_json: &str) -> Result<Regex, CoreError> {
    let parts: Vec<TemplatePart> = serde_json::from_str(anchors_json)
        .map_err(|e| CoreError::Parse(format!("invalid anchors_json: {e}")))?;

    if parts.is_empty() {
        return Err(CoreError::Parse("anchors_json must not be empty".to_string()));
    }

    let mut pattern = String::from("(?i)");
    let last_idx = parts.len() - 1;
    for (idx, part) in parts.iter().enumerate() {
        match part {
            TemplatePart::Literal(lit) => {
                push_escaped_literal(&mut pattern, lit);
                if matches!(
                    parts.get(idx + 1),
                    Some(TemplatePart::Slot(SlotKind::Amount | SlotKind::Balance))
                ) && lit.trim_end().ends_with(':')
                {
                    // Allow both "Bal:Rs. 12,000" and "Bal: Rs. 15,500" regardless of sample spacing.
                    if let Some(stripped) = pattern.strip_suffix(r"\s+") {
                        pattern.truncate(stripped.len());
                    }
                    pattern.push_str(r"\s*");
                }
            }
            TemplatePart::Slot(slot) => pattern.push_str(slot_pattern(*slot, idx == last_idx)),
            TemplatePart::Wildcard => pattern.push_str(if idx == last_idx { r".*" } else { r".*?" }),
        }
    }

    Regex::new(&pattern).map_err(|e| CoreError::Parse(format!("invalid compiled template: {e}")))
}

/// Compiles `tpl.regex_override` when present and non-empty, otherwise compiles `tpl.anchors_json`.
pub(crate) fn compile_template(tpl: &SmsTemplate) -> Result<Regex, CoreError> {
    if let Some(ref override_pat) = tpl.regex_override {
        let trimmed = override_pat.trim();
        if !trimmed.is_empty() {
            return Regex::new(trimmed)
                .map_err(|e| CoreError::Parse(format!("invalid regex_override: {e}")));
        }
    }
    compile_anchors(&tpl.anchors_json)
}

/// Matches an SMS against a declarative template (or its `regex_override`).
pub fn match_template(
    tpl: &SmsTemplate,
    sender: &str,
    body: &str,
    received_at_ms: i64,
) -> Option<ParsedSms> {
    let regex = compile_template(tpl).ok()?;
    match_compiled_template(tpl, &regex, sender, body, received_at_ms)
}

pub(crate) fn match_compiled_template(
    tpl: &SmsTemplate,
    regex: &Regex,
    sender: &str,
    body: &str,
    received_at_ms: i64,
) -> Option<ParsedSms> {
    if !tpl.is_enabled || !sender_matches(&tpl.sender_pattern, sender) {
        return None;
    }

    let caps = regex.captures(body)?;
    let amount_match = caps.name("amount")?;
    if !is_valid_money_match(body, amount_match) {
        return None;
    }
    let amount_minor = parse_lkr_minor(amount_match.as_str())?;
    if amount_minor <= 0 {
        return None;
    }

    let balance_after_minor = match caps.name("balance") {
        Some(m) => {
            if !is_valid_money_match(body, m) {
                return None;
            }
            parse_lkr_minor(m.as_str())
        }
        None => None,
    };
    let account_hint = caps
        .name("account")
        .map(|m| m.as_str().trim().to_string())
        .filter(|s| !s.is_empty());
    let merchant_raw = caps
        .name("merchant")
        .map(|m| m.as_str().trim().to_string())
        .filter(|s| !s.is_empty());

    let occurred_at_ms = caps
        .name("date")
        .and_then(|m| parse_slst_sms_datetime_ms(m.as_str()))
        .unwrap_or(received_at_ms);

    Some(ParsedSms {
        direction: tpl.direction,
        amount_minor,
        account_hint,
        merchant_raw,
        balance_after_minor,
        occurred_at_ms,
        template_id: Some(tpl.id),
    })
}

fn parse_slst_sms_datetime_ms(raw: &str) -> Option<i64> {
    let trimmed = raw.trim();
    let offset = FixedOffset::east_opt(5 * 3600 + 30 * 60)?;
    for fmt in [
        "%d/%m/%Y %H:%M:%S",
        "%d/%m/%Y %H:%M",
        "%d/%m/%y %I:%M %p",
        "%d/%m/%Y %I:%M %p",
        "%d/%m/%y %I.%M %p",
        "%d/%m/%Y %I.%M %p",
        "%d/%m/%Y %H.%M.%S",
        "%d/%m/%Y %H.%M",
        "%d %b %Y %H.%M",
        "%d %b %Y %H:%M",
        "%d-%m-%Y %H:%M:%S",
        "%Y-%m-%d %H:%M:%S",
    ] {
        if let Ok(naive) = NaiveDateTime::parse_from_str(trimmed, fmt) {
            if let Some(dt) = offset.from_local_datetime(&naive).single() {
                return Some(dt.timestamp_millis());
            }
        }
    }
    None
}

pub(crate) fn sender_matches(pattern: &str, sender: &str) -> bool {
    let sender = sender.trim();
    pattern
        .split('|')
        .any(|alt| wildcard_match_ci(alt.trim(), sender))
}

fn slot_pattern(slot: SlotKind, is_last: bool) -> &'static str {
    match slot {
        SlotKind::Amount => {
            r"(?P<amount>(?:(?:LKR|Rs\.?)\s*)?(?:\d[\d,]*(?:\.\d{1,2})?|\.\d{1,2}))"
        }
        SlotKind::Balance => {
            r"(?P<balance>(?:(?:LKR|Rs\.?)\s*)?(?:\d[\d,]*(?:\.\d{1,2})?|\.\d{1,2}))"
        }
        SlotKind::Account => r"(?P<account>[^\s.,;:()]+)",
        // Trailing unanchored lazy `.+?` would stop after one character.
        SlotKind::Merchant if is_last => r"(?P<merchant>[^\n.]+)",
        SlotKind::Merchant => r"(?P<merchant>.+?)",
        SlotKind::Date => {
            r"(?P<date>(?:(?:\d{1,4}[/\-.]\d{1,2}(?:[/\-.]\d{2,4})?|\d{1,2}\s+[A-Za-z]{3}\s+\d{4})(?:\s+(?:at\s+)?\d{1,2}[:.]\d{2}(?:[:.]\d{2})?(?:\s*[AP]M)?)?|\d{1,2}[:.]\d{2}(?:[:.]\d{2})?(?:\s*[AP]M)?))"
        }
    }
}

fn push_escaped_literal(out: &mut String, literal: &str) {
    let mut in_ws = false;
    let mut buf = [0u8; 4];
    for ch in literal.chars() {
        if ch.is_whitespace() {
            if !in_ws {
                out.push_str(r"\s+");
                in_ws = true;
            }
        } else {
            in_ws = false;
            let s = ch.encode_utf8(&mut buf);
            out.push_str(&regex::escape(s));
        }
    }
}

pub(crate) fn is_valid_money_match(body: &str, m: regex::Match<'_>) -> bool {
    let prefix = &body[..m.start()];
    let trimmed = prefix.trim_end();

    if has_trailing_foreign_currency(trimmed) {
        return false;
    }

    // Reject mid-token captures (e.g. "USD12.99", "REF1234"), while allowing explicit LKR/Rs.
    // prefixes immediately before a regex_override bare-digit group.
    if let Some(prev) = prefix.chars().next_back() {
        if prev.is_ascii_alphanumeric() && !ends_with_lkr_prefix(prefix) {
            return false;
        }
    }

    true
}

fn has_trailing_foreign_currency(trimmed: &str) -> bool {
    if matches!(trimmed.chars().next_back(), Some('$' | '€' | '£')) {
        return true;
    }

    let s = trimmed.strip_suffix('.').unwrap_or(trimmed);
    const CODES: &[&str] = &["USD", "EUR", "GBP", "AUD", "SGD", "INR"];
    CODES.iter().any(|code| ends_with_word_ci(s, code))
}

fn ends_with_lkr_prefix(prefix: &str) -> bool {
    let s = prefix.strip_suffix('.').unwrap_or(prefix);
    ends_with_word_ci(s, "LKR") || ends_with_word_ci(s, "RS")
}

fn ends_with_word_ci(s: &str, word: &str) -> bool {
    if s.len() < word.len() {
        return false;
    }
    let split = s.len() - word.len();
    if !s.is_char_boundary(split) || !s[split..].eq_ignore_ascii_case(word) {
        return false;
    }
    s[..split]
        .chars()
        .next_back()
        .map_or(true, |c| !c.is_ascii_alphanumeric())
}

fn wildcard_match_ci(pattern: &str, text: &str) -> bool {
    let pat: Vec<char> = pattern.chars().flat_map(char::to_lowercase).collect();
    let txt: Vec<char> = text.chars().flat_map(char::to_lowercase).collect();
    let (mut pi, mut ti) = (0usize, 0usize);
    let mut star_pi: Option<usize> = None;
    let mut star_ti = 0usize;

    while ti < txt.len() {
        if pi < pat.len() && pat[pi] == txt[ti] {
            pi += 1;
            ti += 1;
        } else if pi < pat.len() && pat[pi] == '*' {
            star_pi = Some(pi);
            pi += 1;
            star_ti = ti;
        } else if let Some(sp) = star_pi {
            pi = sp + 1;
            star_ti += 1;
            ti = star_ti;
        } else {
            return false;
        }
    }

    while pi < pat.len() && pat[pi] == '*' {
        pi += 1;
    }

    pi == pat.len()
}
