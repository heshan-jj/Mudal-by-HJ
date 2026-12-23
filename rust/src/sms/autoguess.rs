use std::sync::LazyLock;

use regex::Regex;
use serde::{Deserialize, Serialize};

use crate::db::Database;
use crate::error::CoreError;
use crate::sms::compiler::preview_template_matches;
use crate::sms::filter::parse_lkr_minor;
use crate::sms::template::is_valid_money_match;
use crate::sms::Direction;

static LKR_AMOUNT_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)\b(?:lkr|rs\.?)\s*\d[\d,]*(?:\.\d{1,2})?").expect("valid LKR amount regex")
});

static DECIMAL_AMOUNT_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\b\d[\d,]*\.\d{2}\b").expect("valid decimal amount regex"));

static VERB_AMOUNT_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(?:debited|credited|paid|purchase|withdrawn|spent|sent|transferred|received|deposit(?:ed)?|refund(?:ed)?)(?:\s+(?:of|with|for|by))?\s+(\d[\d,]*(?:\.\d{1,2})?)\b",
    )
    .expect("valid verb amount regex")
});

static BAL_PREFIX_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(?:bal(?:ance)?|avl\.?|avail(?:able)?)(?:\s+bal(?:ance)?)?\s*(?:is|:|=|-)?\s*$",
    )
    .expect("valid balance prefix regex")
});

static BAL_NUMBER_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(?:bal(?:ance)?|avl\.?|avail(?:able)?)(?:\s+bal(?:ance)?)?\s*(?:is|:|=|-)?\s*(\d[\d,]*(?:\.\d{1,2})?)\b",
    )
    .expect("valid balance number regex")
});

static MASKED_ACCOUNT_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?:^|[\s,(])((?:\*{1,}\d{2,}|\d{0,6}[xX*]{2,}\d{2,}))(?:$|[\s.,;:)])")
        .expect("valid masked account regex")
});

static LABELED_ACCOUNT_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(?:a/c|acct?\.?|account)\s*(?:no\.?|number|ending)?\s*[:#]?\s*([*xX\d][*xX\d-]{2,})",
    )
    .expect("valid labeled account regex")
});

static DATE_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"\b(?:\d{4}-\d{2}-\d{2}|\d{1,2}/\d{1,2}/\d{2,4}|\d{1,2}-\d{1,2}-\d{2,4}|\d{1,2}/\d{1,2})\b",
    )
    .expect("valid date regex")
});

/// Role assigned to a byte span in an SMS sample when building a template.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FieldRole {
    Amount,
    Merchant,
    Account,
    Balance,
    Date,
    Ignore,
}

/// Whitespace-delimited token with exact UTF-8 byte offsets into the SMS body.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TokenSpan {
    pub index: usize,
    pub start: usize,
    pub end: usize,
    pub text: String,
}

/// User- or auto-guessed role assignment for a UTF-8 byte range in an SMS body.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct SpanAssignment {
    pub start: usize,
    pub end: usize,
    pub role: FieldRole,
}

/// Best-effort field extraction result used to pre-populate the SMS template builder.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AutoGuessResult {
    pub sender: String,
    pub body: String,
    pub tokens: Vec<TokenSpan>,
    pub direction: Direction,
    pub assignments: Vec<SpanAssignment>,
    pub match_count: usize,
}

/// Splits an SMS body into whitespace-separated tokens preserving exact UTF-8 byte offsets.
pub fn tokenize_sms(body: &str) -> Vec<TokenSpan> {
    let mut tokens = Vec::new();
    let mut start: Option<usize> = None;

    for (idx, ch) in body.char_indices() {
        if ch.is_whitespace() {
            if let Some(s) = start.take() {
                tokens.push(TokenSpan {
                    index: tokens.len(),
                    start: s,
                    end: idx,
                    text: body[s..idx].to_string(),
                });
            }
        } else if start.is_none() {
            start = Some(idx);
        }
    }

    if let Some(s) = start {
        tokens.push(TokenSpan {
            index: tokens.len(),
            start: s,
            end: body.len(),
            text: body[s..].to_string(),
        });
    }

    tokens
}

/// Guesses transaction direction, key field spans, and matching pending `unparsed_sms` count.
pub fn auto_guess_sms(
    db: &Database,
    sender: &str,
    body: &str,
) -> Result<AutoGuessResult, CoreError> {
    let tokens = tokenize_sms(body);
    let direction = detect_direction(&tokens);
    let mut assignments = Vec::new();

    detect_amounts(body, &mut assignments);
    detect_account(body, &mut assignments);
    detect_date(body, &mut assignments);
    detect_merchant(body, &tokens, &mut assignments);

    assignments.sort_by_key(|a| a.start);

    let match_count = if assignments.iter().any(|a| a.role == FieldRole::Amount) {
        preview_template_matches(db, sender, body, direction, &assignments, None)?
    } else {
        0
    };

    Ok(AutoGuessResult {
        sender: sender.to_string(),
        body: body.to_string(),
        tokens,
        direction,
        assignments,
        match_count,
    })
}

fn detect_direction(tokens: &[TokenSpan]) -> Direction {
    let words: Vec<String> = tokens.iter().map(|t| normalize_word(&t.text)).collect();

    if words
        .iter()
        .any(|w| matches!(w.as_str(), "transfer" | "transferred" | "cefts" | "ceft" | "slips"))
    {
        return Direction::Transfer;
    }

    if words.iter().any(|w| {
        matches!(
            w.as_str(),
            "credited" | "received" | "deposit" | "deposited" | "refund" | "refunded"
        )
    }) {
        return Direction::Income;
    }

    Direction::Expense
}

fn detect_amounts(body: &str, assignments: &mut Vec<SpanAssignment>) {
    let mut amount_span: Option<(usize, usize)> = None;
    let mut balance_span: Option<(usize, usize)> = None;

    for m in LKR_AMOUNT_RE.find_iter(body) {
        if !is_valid_money_match(body, m) {
            continue;
        }
        let Some(minor) = parse_lkr_minor(m.as_str()) else {
            continue;
        };
        if BAL_PREFIX_RE.is_match(&body[..m.start()]) {
            if balance_span.is_none() {
                balance_span = Some((m.start(), m.end()));
            }
        } else if amount_span.is_none() && minor > 0 {
            amount_span = Some((m.start(), m.end()));
        }
    }

    if amount_span.is_none() {
        for m in DECIMAL_AMOUNT_RE.find_iter(body) {
            if overlaps_any(m.start(), m.end(), assignments)
                || range_overlaps(m.start(), m.end(), balance_span)
                || !is_valid_money_match(body, m)
            {
                continue;
            }
            let Some(minor) = parse_lkr_minor(m.as_str()) else {
                continue;
            };
            if BAL_PREFIX_RE.is_match(&body[..m.start()]) {
                if balance_span.is_none() {
                    balance_span = Some((m.start(), m.end()));
                }
            } else if minor > 0 {
                amount_span = Some((m.start(), m.end()));
                break;
            }
        }
    }

    if amount_span.is_none() {
        for caps in VERB_AMOUNT_RE.captures_iter(body) {
            let Some(m) = caps.get(1) else {
                continue;
            };
            if range_overlaps(m.start(), m.end(), balance_span)
                || !is_valid_money_match(body, m)
                || BAL_PREFIX_RE.is_match(&body[..m.start()])
            {
                continue;
            }
            if matches!(parse_lkr_minor(m.as_str()), Some(v) if v > 0) {
                amount_span = Some((m.start(), m.end()));
                break;
            }
        }
    }

    if balance_span.is_none() {
        for caps in BAL_NUMBER_RE.captures_iter(body) {
            let Some(m) = caps.get(1) else {
                continue;
            };
            if range_overlaps(m.start(), m.end(), amount_span) || !is_valid_money_match(body, m) {
                continue;
            }
            if parse_lkr_minor(m.as_str()).is_some() {
                balance_span = Some((m.start(), m.end()));
                break;
            }
        }
    }

    if let Some((start, end)) = amount_span {
        assignments.push(SpanAssignment {
            start,
            end,
            role: FieldRole::Amount,
        });
    }
    if let Some((start, end)) = balance_span {
        assignments.push(SpanAssignment {
            start,
            end,
            role: FieldRole::Balance,
        });
    }
}

fn detect_account(body: &str, assignments: &mut Vec<SpanAssignment>) {
    for caps in MASKED_ACCOUNT_RE.captures_iter(body) {
        let Some(m) = caps.get(1) else {
            continue;
        };
        if !overlaps_any(m.start(), m.end(), assignments) {
            assignments.push(SpanAssignment {
                start: m.start(),
                end: m.end(),
                role: FieldRole::Account,
            });
            return;
        }
    }

    for caps in LABELED_ACCOUNT_RE.captures_iter(body) {
        let Some(m) = caps.get(1) else {
            continue;
        };
        let trimmed = m.as_str().trim_end_matches('-');
        let end = m.start() + trimmed.len();
        if trimmed.chars().any(|c| c.is_ascii_digit())
            && !overlaps_any(m.start(), end, assignments)
        {
            assignments.push(SpanAssignment {
                start: m.start(),
                end,
                role: FieldRole::Account,
            });
            return;
        }
    }
}

fn detect_date(body: &str, assignments: &mut Vec<SpanAssignment>) {
    for m in DATE_RE.find_iter(body) {
        if !overlaps_any(m.start(), m.end(), assignments) && is_plausible_date(m.as_str()) {
            assignments.push(SpanAssignment {
                start: m.start(),
                end: m.end(),
                role: FieldRole::Date,
            });
            return;
        }
    }
}

fn is_plausible_date(s: &str) -> bool {
    let sep = if s.contains('/') { '/' } else { '-' };
    let parts: Vec<u32> = s.split(sep).filter_map(|p| p.parse().ok()).collect();
    match parts.as_slice() {
        [y, m, d] if *y >= 1900 => (1..=12).contains(m) && (1..=31).contains(d),
        [d, m, _] | [d, m] => (1..=31).contains(d) && (1..=12).contains(m),
        _ => false,
    }
}

fn detect_merchant(body: &str, tokens: &[TokenSpan], assignments: &mut Vec<SpanAssignment>) {
    let found = find_merchant_after_triggers(body, tokens, assignments, &["at", "merchant"])
        .or_else(|| find_merchant_after_triggers(body, tokens, assignments, &["to", "from"]));

    if let Some((start, end)) = found {
        assignments.push(SpanAssignment {
            start,
            end,
            role: FieldRole::Merchant,
        });
    }
}

fn find_merchant_after_triggers(
    body: &str,
    tokens: &[TokenSpan],
    assignments: &[SpanAssignment],
    triggers: &[&str],
) -> Option<(usize, usize)> {
    for (i, tok) in tokens.iter().enumerate() {
        let word = normalize_word(&tok.text);
        if !triggers.contains(&word.as_str()) {
            continue;
        }

        let start_idx = i + 1;
        if start_idx >= tokens.len() {
            continue;
        }

        let first_word = normalize_word(&tokens[start_idx].text);
        if is_merchant_stop_word(&first_word)
            || overlaps_any(tokens[start_idx].start, tokens[start_idx].end, assignments)
        {
            continue;
        }

        let span_start = tokens[start_idx].start;
        let mut span_end = tokens[start_idx].end;

        for next_tok in &tokens[start_idx..] {
            let next_word = normalize_word(&next_tok.text);
            if is_merchant_stop_word(&next_word)
                || overlaps_any(next_tok.start, next_tok.end, assignments)
            {
                break;
            }
            span_end = next_tok.end;
            if next_tok.text.ends_with(['.', ';']) {
                break;
            }
        }

        let trimmed = body[span_start..span_end].trim_end_matches(|c: char| {
            c.is_whitespace() || matches!(c, '.' | ',' | ';' | ':')
        });
        let final_end = span_start + trimmed.len();
        if final_end > span_start {
            return Some((span_start, final_end));
        }
    }

    None
}

fn is_merchant_stop_word(word: &str) -> bool {
    let head = word.split(':').next().unwrap_or(word);
    matches!(
        head,
        "on" | "using"
            | "via"
            | "ref"
            | "reference"
            | "bal"
            | "balance"
            | "avl"
            | "avail"
            | "available"
            | "card"
            | "a/c"
            | "acc"
            | "acct"
            | "account"
    )
}

fn normalize_word(raw: &str) -> String {
    raw.trim_matches(|c: char| !c.is_ascii_alphanumeric() && c != '/')
        .to_ascii_lowercase()
}

fn overlaps_any(start: usize, end: usize, assignments: &[SpanAssignment]) -> bool {
    assignments.iter().any(|a| start < a.end && a.start < end)
}

fn range_overlaps(start: usize, end: usize, other: Option<(usize, usize)>) -> bool {
    other.map_or(false, |(os, oe)| start < oe && os < end)
}
