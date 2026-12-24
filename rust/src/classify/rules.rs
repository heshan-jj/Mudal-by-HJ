use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};

use crate::classify::merchant::normalize_merchant;
use crate::error::CoreError;
use crate::sms::Direction;

/// Result of classifying a transaction via rules, learned habits, and built-in keywords.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ClassificationResult {
    pub category_id: Option<i64>,
    pub merchant: String,
    pub labels: Vec<String>,
}

/// Rich classification result including provenance (`category_source`), subscription link, and winning rule metadata.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DetailedClassification {
    pub category_id: Option<i64>,
    pub merchant: String,
    pub labels: Vec<String>,
    pub subscription_id: Option<i64>,
    pub category_source: &'static str,
    pub matched_rule_id: Option<i64>,
    pub matched_rule_name: Option<String>,
}

pub(crate) struct RuleRow {
    pub(crate) id: i64,
    pub(crate) name: String,
    pub(crate) match_field: String,
    pub(crate) match_pattern: String,
    pub(crate) direction_filter: Option<String>,
    pub(crate) min_amount_minor: Option<i64>,
    pub(crate) max_amount_minor: Option<i64>,
    pub(crate) set_category_id: Option<i64>,
    pub(crate) set_merchant: Option<String>,
    pub(crate) add_labels_json: String,
    pub(crate) priority: i32,
}

const EXPENSE_KEYWORDS: &[(&str, &[(&str, bool)])] = &[
    (
        "Groceries",
        &[
            ("cargills", false),
            ("keells", false),
            ("keels", true),
            ("arpico", false),
            ("glomark", false),
            ("spar", true),
            ("laughfs", false),
            ("laugfs", false),
            ("minimart", false),
            ("mini mart", false),
            ("supermarket", false),
            ("food city", false),
            ("grocery", false),
            ("finagle", false),
        ],
    ),
    (
        "Dining",
        &[
            ("pickme food", false),
            ("uber eats", false),
            ("pizza hut", false),
            ("kfc", true),
            ("mcdonald", false),
            ("domino", false),
            ("burger king", false),
            ("popeyes", false),
            ("taco bell", false),
            ("barista", false),
            ("coffee", false),
            ("cafe", false),
            ("bakery", false),
            ("bakers", false),
            ("bake", true),
            ("perera & sons", false),
            ("delifrance", false),
            ("baskin", false),
            ("serenty", false),
            ("lounge", false),
            ("restaurant", false),
            ("inn", true),
        ],
    ),
    (
        "Transport",
        &[
            ("pickme", false),
            ("uber", false),
            ("kangaroo", false),
            ("bus", true),
            ("train", true),
            ("expressway", false),
            ("highway", false),
            ("toll", true),
            ("taxi", true),
        ],
    ),
    (
        "Telecom",
        &[
            ("dialog", false),
            ("mobitel", false),
            ("hutch", false),
            ("airtel", false),
            ("slt", true),
            ("reload", false),
            ("topup", false),
            ("internet", false),
        ],
    ),
    (
        "Bills & Utilities",
        &[
            ("ceb", true),
            ("leco", true),
            ("nwsdb", true),
            ("water board", false),
            ("electricity", false),
            ("utility", false),
        ],
    ),
    (
        "Subscriptions",
        &[
            ("netflix", false),
            ("spotify", false),
            ("youtube", false),
            ("apple", false),
            ("google one", false),
            ("google", false),
            ("icloud", false),
            ("chatgpt", false),
            ("openai", false),
            ("claude", false),
            ("adobe", false),
            ("canva", false),
            ("github", false),
            ("microsoft", false),
            ("visa recurring", false),
            ("vsrpmt", false),
            ("wispr", false),
        ],
    ),
    (
        "Fuel",
        &[
            ("lanka ioc", false),
            ("lioc", true),
            ("ceypetco", false),
            ("fuel", false),
            ("petrol", false),
            ("filling station", false),
        ],
    ),
    (
        "Health",
        &[
            ("asiri", false),
            ("nawaloka", false),
            ("lanka hospital", false),
            ("hemas", false),
            ("pharmacy", false),
            ("osusala", false),
            ("healthguard", false),
            ("echanneling", false),
        ],
    ),
    (
        "Shopping",
        &[
            ("odel", true),
            ("cool planet", false),
            ("softlogic", false),
            ("mintpay", false),
            ("koko", true),
            ("daraz", false),
            ("levi", false),
            ("simplytek", false),
            ("nanotek", false),
            ("talkies", false),
            ("cinema", false),
        ],
    ),
    (
        "ATM & Cash",
        &[
            ("atm", true),
            ("cash withdrawal", false),
            ("cash set", false),
            ("withdrawal", false),
            ("cash", true),
        ],
    ),
    (
        "Transfer",
        &[
            ("cefts", false),
            ("ceft", true),
            ("vishwa transfer", false),
            ("ipay transfer", false),
            ("justpay", false),
            ("transfer inward", false),
            ("tfr", true),
        ],
    ),
];

const ATM_RAW_KEYWORDS: &[(&str, bool)] = &[("atm", true), ("cash withdrawal", false)];
const SALARY_KEYWORDS: &[(&str, bool)] = &[("salary", false), ("payroll", false)];

/// Classifies a transaction following strict precedence:
/// enabled user rules (`priority DESC, id DESC`) -> non-dismissed subscriptions -> learned habit -> built-in dictionary -> `Uncategorized`.
pub fn classify_transaction(
    conn: &Connection,
    merchant_norm: &str,
    raw_sms: Option<&str>,
    sender: Option<&str>,
    amount_minor: i64,
    direction: Direction,
) -> Result<ClassificationResult, CoreError> {
    let detailed = classify_transaction_with_meta(
        conn,
        merchant_norm,
        None,
        raw_sms,
        sender,
        amount_minor,
        direction,
    )?;
    Ok(ClassificationResult {
        category_id: detailed.category_id,
        merchant: detailed.merchant,
        labels: detailed.labels,
    })
}

/// Same precedence as [`classify_transaction`], returning `subscription_id`, `category_source`, and matched rule metadata.
pub fn classify_transaction_with_meta(
    conn: &Connection,
    merchant_norm: &str,
    raw_merchant: Option<&str>,
    raw_sms: Option<&str>,
    sender: Option<&str>,
    amount_minor: i64,
    direction: Direction,
) -> Result<DetailedClassification, CoreError> {
    let mut category_id: Option<i64> = None;
    let mut category_source: &'static str = "auto";
    let mut matched_rule_id: Option<i64> = None;
    let mut matched_rule_name: Option<String> = None;
    let mut merchant_override: Option<String> = None;
    let mut labels: Vec<String> = Vec::new();

    let raw_norm = raw_merchant
        .map(normalize_merchant)
        .filter(|s| !s.trim().is_empty());
    let merchant_candidates = build_merchant_candidates(merchant_norm, raw_merchant, raw_norm.as_deref());

    for rule in load_enabled_rules(conn)? {
        if !rule_matches_candidates(
            &rule,
            &merchant_candidates,
            raw_sms,
            sender,
            amount_minor,
            direction,
        ) {
            continue;
        }
        if category_id.is_none() && rule.set_category_id.is_some() {
            category_id = rule.set_category_id;
            matched_rule_id = Some(rule.id);
            matched_rule_name = Some(rule.name.clone());
            category_source = if rule.match_field.trim().eq_ignore_ascii_case("raw_sms") {
                "raw_sms"
            } else {
                "rule"
            };
        }
        if merchant_override.is_none() {
            merchant_override = rule
                .set_merchant
                .as_deref()
                .map(str::trim)
                .filter(|s| !s.is_empty())
                .map(str::to_string);
        }
        merge_labels(&mut labels, &rule.add_labels_json)?;
    }

    let effective_merchant = merchant_override
        .clone()
        .unwrap_or_else(|| merchant_norm.to_string());

    let mut subscription_id: Option<i64> = None;
    if direction == Direction::Expense {
        let sub_keys = build_subscription_keys(&effective_merchant, merchant_norm, raw_norm.as_deref());
        if let Some((sub_id, sub_cat_id)) = lookup_matching_subscription(conn, &sub_keys)? {
            subscription_id = Some(sub_id);
            if category_id.is_none() {
                category_id = match sub_cat_id {
                    Some(id) => Some(id),
                    None => lookup_category_id(conn, "Subscriptions")?,
                };
                category_source = "subscription";
            }
        }
    }

    if category_id.is_none() && !merchant_norm.trim().is_empty() {
        category_id = lookup_learned_category(conn, merchant_norm, direction)?;
        if category_id.is_none() {
            if let Some(rn) = raw_norm.as_deref() {
                category_id = lookup_learned_category(conn, rn, direction)?;
            }
        }
    }

    if category_id.is_none() {
        let builtin_name = builtin_category_name(merchant_norm, raw_sms, direction);
        category_id = lookup_category_id(conn, builtin_name)?;
    }

    if category_id.is_none() {
        category_id = lookup_category_id(conn, "Uncategorized")?;
    }

    Ok(DetailedClassification {
        category_id,
        merchant: effective_merchant,
        labels,
        subscription_id,
        category_source,
        matched_rule_id,
        matched_rule_name,
    })
}

pub(crate) fn build_merchant_candidates<'a>(
    merchant_norm: &'a str,
    raw_merchant: Option<&'a str>,
    raw_norm: Option<&'a str>,
) -> Vec<&'a str> {
    let mut out = Vec::with_capacity(3);
    if !merchant_norm.trim().is_empty() {
        out.push(merchant_norm);
    }
    if let Some(raw) = raw_merchant {
        if !raw.trim().is_empty() {
            out.push(raw);
        }
    }
    if let Some(rn) = raw_norm {
        if !rn.trim().is_empty() {
            out.push(rn);
        }
    }
    out
}

fn build_subscription_keys(
    effective_merchant: &str,
    merchant_norm: &str,
    raw_norm: Option<&str>,
) -> Vec<String> {
    let mut keys = Vec::with_capacity(3);
    for cand in [Some(effective_merchant), Some(merchant_norm), raw_norm] {
        if let Some(val) = cand {
            let k = val.trim().to_lowercase();
            if !k.is_empty() && !keys.contains(&k) {
                keys.push(k);
            }
        }
    }
    keys
}

fn lookup_matching_subscription(
    conn: &Connection,
    keys: &[String],
) -> Result<Option<(i64, Option<i64>)>, CoreError> {
    for key in keys {
        let hit = conn
            .query_row(
                "SELECT id, category_id
                 FROM subscriptions
                 WHERE LOWER(TRIM(merchant_key)) = ?1
                   AND status IN ('candidate', 'active')
                 ORDER BY CASE status WHEN 'active' THEN 0 ELSE 1 END, id ASC
                 LIMIT 1",
                params![key],
                |r| Ok((r.get::<_, i64>(0)?, r.get::<_, Option<i64>>(1)?)),
            )
            .optional()
            .map_err(|e| CoreError::Db(e.to_string()))?;
        if hit.is_some() {
            return Ok(hit);
        }
    }
    Ok(None)
}

pub(crate) fn load_enabled_rules(conn: &Connection) -> Result<Vec<RuleRow>, CoreError> {
    let mut stmt = conn
        .prepare_cached(
            "SELECT id, name, match_field, match_pattern, direction_filter, min_amount_minor,
                    max_amount_minor, set_category_id, set_merchant, add_labels_json, priority
             FROM rules
             WHERE is_enabled = 1
             ORDER BY priority DESC, id DESC",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let rows = stmt
        .query_map([], |r| {
            Ok(RuleRow {
                id: r.get(0)?,
                name: r.get(1)?,
                match_field: r.get(2)?,
                match_pattern: r.get(3)?,
                direction_filter: r.get(4)?,
                min_amount_minor: r.get(5)?,
                max_amount_minor: r.get(6)?,
                set_category_id: r.get(7)?,
                set_merchant: r.get(8)?,
                add_labels_json: r.get(9)?,
                priority: r.get(10)?,
            })
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| CoreError::Db(e.to_string()))
}

pub(crate) fn rule_matches_candidates(
    rule: &RuleRow,
    merchant_candidates: &[&str],
    raw_sms: Option<&str>,
    sender: Option<&str>,
    amount_minor: i64,
    direction: Direction,
) -> bool {
    let pattern = rule.match_pattern.trim();
    if pattern.is_empty() {
        return false;
    }

    if let Some(dir_filter) = rule.direction_filter.as_deref().map(str::trim) {
        if !dir_filter.is_empty() && !dir_filter.eq_ignore_ascii_case(direction.as_str()) {
            return false;
        }
    }

    if let Some(min) = rule.min_amount_minor {
        if amount_minor < min {
            return false;
        }
    }
    if let Some(max) = rule.max_amount_minor {
        if amount_minor > max {
            return false;
        }
    }

    let needle = pattern.to_lowercase();
    match rule.match_field.trim().to_ascii_lowercase().as_str() {
        "merchant" => merchant_candidates
            .iter()
            .any(|cand| cand.to_lowercase().contains(&needle)),
        "raw_sms" => raw_sms.unwrap_or("").to_lowercase().contains(&needle),
        "sender" => sender.unwrap_or("").to_lowercase().contains(&needle),
        _ => false,
    }
}

pub(crate) fn merge_labels(labels: &mut Vec<String>, add_labels_json: &str) -> Result<(), CoreError> {
    let raw = add_labels_json.trim();
    if raw.is_empty() {
        return Ok(());
    }

    let parsed: Vec<String> = serde_json::from_str(raw)
        .map_err(|e| CoreError::Parse(format!("invalid rule add_labels_json: {e}")))?;

    for item in parsed {
        let trimmed = item.trim();
        if trimmed.is_empty() {
            continue;
        }
        if !labels.iter().any(|existing| existing.eq_ignore_ascii_case(trimmed)) {
            labels.push(trimmed.to_string());
        }
    }
    Ok(())
}

fn lookup_learned_category(
    conn: &Connection,
    merchant_norm: &str,
    direction: Direction,
) -> Result<Option<i64>, CoreError> {
    conn.query_row(
        "SELECT t.category_id
         FROM transactions t
         JOIN categories c ON c.id = t.category_id
         WHERE LOWER(TRIM(t.merchant)) = LOWER(TRIM(?1))
           AND t.direction = ?2
           AND c.name != 'Uncategorized'
         ORDER BY t.occurred_at DESC, t.id DESC
         LIMIT 1",
        params![merchant_norm, direction.as_str()],
        |r| r.get(0),
    )
    .optional()
    .map_err(|e| CoreError::Db(e.to_string()))
}

fn builtin_category_name(
    merchant_norm: &str,
    raw_sms: Option<&str>,
    direction: Direction,
) -> &'static str {
    match direction {
        Direction::Transfer => "Transfer",
        Direction::Income => {
            let merchant_lower = merchant_norm.to_lowercase();
            let matches_salary = any_keyword_matches(&merchant_lower, SALARY_KEYWORDS)
                || (merchant_lower.trim().is_empty()
                    && raw_sms.map_or(false, |s| {
                        any_keyword_matches(&s.to_lowercase(), SALARY_KEYWORDS)
                    }));
            if matches_salary {
                "Salary"
            } else {
                "Income"
            }
        }
        Direction::Expense => {
            let merchant_lower = merchant_norm.to_lowercase();
            if let Some(cat) = match_expense_category(&merchant_lower) {
                return cat;
            }
            if let Some(sms) = raw_sms {
                let sms_lower = sms.to_lowercase();
                if merchant_lower.trim().is_empty() {
                    if let Some(cat) = match_expense_category(&sms_lower) {
                        return cat;
                    }
                } else if any_keyword_matches(&sms_lower, ATM_RAW_KEYWORDS) {
                    // Preserve ATM detection when bank alerts strip "ATM" out of the merchant slot.
                    return "ATM & Cash";
                }
            }
            "Uncategorized"
        }
    }
}

fn match_expense_category(haystack_lower: &str) -> Option<&'static str> {
    EXPENSE_KEYWORDS
        .iter()
        .find(|(_, kws)| any_keyword_matches(haystack_lower, kws))
        .map(|(category, _)| *category)
}

fn any_keyword_matches(haystack_lower: &str, keywords: &[(&str, bool)]) -> bool {
    keywords
        .iter()
        .any(|(kw, end_boundary)| keyword_matches(haystack_lower, kw, *end_boundary))
}

fn keyword_matches(haystack_lower: &str, keyword: &str, require_end_boundary: bool) -> bool {
    let mut offset = 0;
    while let Some(rel) = haystack_lower[offset..].find(keyword) {
        let start = offset + rel;
        let end = start + keyword.len();
        let start_ok = haystack_lower[..start]
            .chars()
            .next_back()
            .map_or(true, |c| !c.is_ascii_alphanumeric());
        let end_ok = !require_end_boundary
            || haystack_lower[end..]
                .chars()
                .next()
                .map_or(true, |c| !c.is_ascii_alphanumeric());
        if start_ok && end_ok {
            return true;
        }
        let step = haystack_lower[start..]
            .chars()
            .next()
            .map_or(1, char::len_utf8);
        offset = start + step;
    }
    false
}

pub(crate) fn lookup_category_id(conn: &Connection, name: &str) -> Result<Option<i64>, CoreError> {
    conn.query_row(
        "SELECT id FROM categories WHERE name = ?1 LIMIT 1",
        params![name],
        |r| r.get(0),
    )
    .optional()
    .map_err(|e| CoreError::Db(e.to_string()))
}
