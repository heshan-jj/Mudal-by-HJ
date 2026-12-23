use std::fmt::Write as _;
use std::sync::LazyLock;

use regex::Regex;
use sha2::{Digest, Sha256};

static OTP_FOOTER_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)\bget\s+protected\s*-\s*do\s+not\s+share\s+otp\b\.?")
        .expect("valid OTP footer regex")
});

static OTP_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(otp|one[\s-]?time[\s-]?(?:password|pin|passcode)|please\s+use\s+pin|verification\s+code|security\s+code|auth(?:entication)?\s+code|passcode|do\s+not\s+share)\b",
    )
    .expect("valid OTP regex")
});

static PROMO_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)(\*stopad|\b\d{1,3}%\s*(?:off|discount|cashback)\b|\b(?:percent\s+off|up\s+to\s+(?:rs\.?|lkr)|cashback|special\s+offer|exclusive\s+offer|promo\s*code|voucher\s*code|coupon\s*code|promotional|discount\s+up\s+to|redeem|win\s+up\s+to|apply\s+now|win\s+a|lucky\s+draw|monthly\s+draw|grand\s+draw|thagi\s+wasi|limited\s+time\s+offer|unsubscribe|reply\s+stop|sms\s+(?:stop|no|bl)\b|tca\s+sms|click\s+here|t&cs?\s*apply|terms\s*(?:&|and)\s*conditions\s*apply|flash\s+sale|successfully\s+(?:been\s+)?activated|successfully\s+recharged)\b)",
    )
    .expect("valid promo regex")
});

static FAILED_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(failed|declined|unsuccessful|rejected|cancelled|canceled|could\s+not\s+be\s+processed|insufficient\s+(?:funds|balance)|sufficient\s+funds\s+are\s+not\s+available)\b",
    )
    .expect("valid failed regex")
});

static BALANCE_PHRASE_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(available\s+balance|avail(?:able)?\s*bal\.?|avl\.?\s*bal\.?|current\s+balance|ledger\s+balance|account\s+balance|your\s+balance|bal(?:ance)?\s*(?:is|:))\b",
    )
    .expect("valid balance phrase regex")
});

static BALANCE_CLAUSE_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(?:available\s+balance|avail(?:able)?\s*bal\.?|avl\.?\s*bal\.?|current\s+balance|ledger\s+balance|account\s+balance|your\s+balance|bal(?:ance)?)\s*(?:is|:)?\s*(?:(?:lkr|rs\.?)\s*)?\d[\d,]*(?:\.\d{1,2})?",
    )
    .expect("valid balance clause regex")
});

static TX_ACTION_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(
        r"(?i)\b(debited|credited|withdrawn|withdrawal|deposited|deposit|transferred|transfer|purchased|purchase|paid|payment|spent|charged|received|sent|pos|atm|ceft|slips|fund\s+transfer|salary)\b",
    )
    .expect("valid tx action regex")
});

static FOREIGN_CURRENCY_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)(?:\b(?:USD|EUR|GBP|AUD|SGD|INR)\b|[$€£]\s*\d)")
        .expect("valid foreign currency regex")
});

static LKR_AMOUNT_RE: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r"(?i)\b(?:lkr|rs\.?)\s*(?:\d[\d,]*(?:\.\d{1,2})?|\.\d{1,2})")
        .expect("valid LKR amount regex")
});

static DECIMAL_AMOUNT_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"\b\d[\d,]*\.\d{2}\b").expect("valid decimal amount regex"));

static NUMERIC_AMOUNT_RE: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"^(\d+(?:,\d+)*)?(?:\.(\d{1,2}))?$").expect("valid numeric regex"));

/// Computes a deterministic SHA-256 hex key bucketed to 60-second windows so live capture
/// and inbox rescans of the same SMS deduplicate even when timestamps differ by a few seconds.
pub fn compute_sms_hash(sender: &str, body: &str, received_at_ms: i64) -> String {
    let norm_sender = sender.trim().to_uppercase();
    let norm_body = body.split_whitespace().collect::<Vec<_>>().join(" ");
    let bucket = received_at_ms.div_euclid(60_000);
    let payload = format!("{norm_sender}|{norm_body}|{bucket}");

    let digest = Sha256::digest(payload.as_bytes());
    let mut hex = String::with_capacity(64);
    for byte in digest.iter() {
        let _ = write!(&mut hex, "{byte:02x}");
    }
    hex
}

/// Returns true if `sender` + `body` looks like a genuine LKR bank transaction SMS.
pub fn is_candidate_bank_sms(sender: &str, body: &str, ignored_senders: &[String]) -> bool {
    let sender = sender.trim();
    let body = body.trim();
    if sender.is_empty() || body.is_empty() {
        return false;
    }

    if ignored_senders
        .iter()
        .any(|ignored| ignored.trim().eq_ignore_ascii_case(sender))
    {
        return false;
    }

    if !is_bank_sender(sender) || sender.to_ascii_lowercase().contains("otp") {
        return false;
    }

    // Sampath Bank appends a static "Get protected -Do not Share OTP" safety footer to every real debit/credit SMS.
    let body_for_otp = OTP_FOOTER_RE.replace_all(body, "");
    if OTP_RE.is_match(&body_for_otp) || PROMO_RE.is_match(body) || FAILED_RE.is_match(body) {
        return false;
    }

    if BALANCE_PHRASE_RE.is_match(body) && !TX_ACTION_RE.is_match(body) {
        return false;
    }

    if FOREIGN_CURRENCY_RE.is_match(body) {
        // Ignore LKR balance suffixes so foreign debits like "USD 12.99 ... Avl Bal Rs. 45,200.50" drop.
        let body_without_balance = BALANCE_CLAUSE_RE.replace_all(body, "");
        if !LKR_AMOUNT_RE.is_match(&body_without_balance) {
            return false;
        }
    }

    LKR_AMOUNT_RE.is_match(body) || DECIMAL_AMOUNT_RE.is_match(body)
}

/// Parses an LKR monetary string into integer minor units (cents), returning `None` on
/// negative, empty, non-numeric, or overflowing values.
pub fn parse_lkr_minor(raw: &str) -> Option<i64> {
    let mut s = raw.trim();
    if s.is_empty() {
        return None;
    }

    if let Some(rest) = strip_prefix_ci(s, "lkr") {
        s = rest.trim_start();
    } else if let Some(rest) = strip_prefix_ci(s, "rs.") {
        s = rest.trim_start();
    } else if let Some(rest) = strip_prefix_ci(s, "rs") {
        s = rest.trim_start();
    }

    let caps = NUMERIC_AMOUNT_RE.captures(s)?;
    if caps.get(1).is_none() && caps.get(2).is_none() {
        return None;
    }
    let major: i64 = match caps.get(1) {
        Some(m) => m.as_str().replace(',', "").parse().ok()?,
        None => 0,
    };
    let minor: i64 = match caps.get(2).map(|m| m.as_str()) {
        None => 0,
        Some(frac) if frac.len() == 1 => frac.parse::<i64>().ok()?.checked_mul(10)?,
        Some(frac) => frac.parse::<i64>().ok()?,
    };

    major.checked_mul(100)?.checked_add(minor)
}

fn is_bank_sender(sender: &str) -> bool {
    let compact: String = sender
        .chars()
        .filter(|c| !matches!(c, ' ' | '-' | '(' | ')' | '.'))
        .collect();

    if compact.is_empty() {
        return false;
    }

    if let Some(rest) = compact.strip_prefix('+') {
        if !rest.is_empty() && rest.chars().all(|c| c.is_ascii_digit()) {
            return false;
        }
    }

    if compact.chars().all(|c| c.is_ascii_digit()) {
        if compact.len() >= 9 || compact.starts_with("07") || compact.starts_with("00") {
            return false;
        }
        return true;
    }

    sender.chars().any(|c| c.is_ascii_alphanumeric())
        && sender
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | ' ' | '&' | '+' | '.'))
}

fn strip_prefix_ci<'a>(input: &'a str, prefix: &str) -> Option<&'a str> {
    if input.len() < prefix.len() || !input.is_char_boundary(prefix.len()) {
        return None;
    }
    input[..prefix.len()]
        .eq_ignore_ascii_case(prefix)
        .then_some(&input[prefix.len()..])
}
