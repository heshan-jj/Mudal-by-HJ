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
    let senders: Vec<&str> = sender.into_iter().collect();
    classify_transaction_with_senders(
        conn,
        merchant_norm,
        raw_merchant,
        raw_sms,
        &senders,
        amount_minor,
        direction,
    )
}

pub(crate) fn classify_transaction_with_senders(
    conn: &Connection,
    merchant_norm: &str,
    raw_merchant: Option<&str>,
    raw_sms: Option<&str>,
    senders: &[&str],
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
        if !rule_matches_candidates_multi_sender(
            &rule,
            &merchant_candidates,
            raw_sms,
            senders,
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

pub(crate) fn rule_matches_candidates_multi_sender(
    rule: &RuleRow,
    merchant_candidates: &[&str],
    raw_sms: Option<&str>,
    senders: &[&str],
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
        "sender" => senders
            .iter()
            .any(|s| s.to_lowercase().contains(&needle)),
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

/// Summary returned by retroactive bulk rule operations and dry-run previews.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ApplyRuleResult {
    pub updated_count: u32,
    pub blocked_by_rule_name: Option<String>,
}

/// Unsaved rule specification used to preview `"Always sort ..."` bulk matches.
#[derive(Debug, Clone)]
pub struct RulePreviewSpec<'a> {
    pub match_field: &'a str,
    pub match_pattern: &'a str,
    pub direction_filter: Option<&'a str>,
    pub set_category_id: Option<i64>,
    pub set_merchant: Option<&'a str>,
    pub priority: i32,
}

struct BulkTxRow {
    id: i64,
    direction: Direction,
    amount_minor: i64,
    merchant: String,
    raw_merchant: Option<String>,
    category_id: Option<i64>,
    category_name: Option<String>,
    category_source: String,
    labels_json: String,
    subscription_id: Option<i64>,
    subscription_status: Option<String>,
    bank_key: String,
    template_sender: Option<String>,
}

/// Applies a single enabled non-`raw_sms` rule to matching non-transfer, non-`manual`/non-`raw_sms` rows.
/// When `dry_run` is `true`, computes counts and any blocking higher-priority rule without writing to SQLite.
pub fn apply_rule_to_existing(
    conn: &Connection,
    rule_id: i64,
    exclude_tx_id: Option<i64>,
    dry_run: bool,
) -> Result<ApplyRuleResult, CoreError> {
    let (target_rule, is_enabled): (RuleRow, bool) = conn
        .query_row(
            "SELECT id, name, match_field, match_pattern, direction_filter, min_amount_minor,
                    max_amount_minor, set_category_id, set_merchant, add_labels_json, priority, is_enabled
             FROM rules
             WHERE id = ?1",
            params![rule_id],
            |r| {
                Ok((
                    RuleRow {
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
                    },
                    r.get::<_, i64>(11)? != 0,
                ))
            },
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?
        .ok_or_else(|| CoreError::NotFound(format!("rule {rule_id} not found")))?;

    if !is_enabled || target_rule.match_field.trim().eq_ignore_ascii_case("raw_sms") {
        return Ok(ApplyRuleResult::default());
    }

    let enabled_rules = load_enabled_rules(conn)?;
    apply_target_rule_against_list(conn, &target_rule, &enabled_rules, exclude_tx_id, dry_run)
}

/// Checks whether an enabled higher-priority rule overrides `rule_id`'s category on `tx_id`.
/// Used when saving a single-row `"Always sort ..."` rule so `tx_id` still detects blocking rules.
pub fn blocking_rule_name_for_tx(
    conn: &Connection,
    rule_id: i64,
    tx_id: i64,
) -> Result<Option<String>, CoreError> {
    let (target_rule, is_enabled): (RuleRow, bool) = conn
        .query_row(
            "SELECT id, name, match_field, match_pattern, direction_filter, min_amount_minor,
                    max_amount_minor, set_category_id, set_merchant, add_labels_json, priority, is_enabled
             FROM rules
             WHERE id = ?1",
            params![rule_id],
            |r| {
                Ok((
                    RuleRow {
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
                    },
                    r.get::<_, i64>(11)? != 0,
                ))
            },
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?
        .ok_or_else(|| CoreError::NotFound(format!("rule {rule_id} not found")))?;

    if !is_enabled
        || target_rule.match_field.trim().eq_ignore_ascii_case("raw_sms")
        || target_rule.set_category_id.is_none()
    {
        return Ok(None);
    }

    let Some(row) = load_bulk_candidate_by_id(conn, tx_id)? else {
        return Ok(None);
    };
    if !bulk_rule_matches(&target_rule, &row) {
        return Ok(None);
    }

    let enabled_rules = load_enabled_rules(conn)?;
    for rule in &enabled_rules {
        if !bulk_rule_matches(rule, &row) {
            continue;
        }
        if rule.set_category_id.is_some() {
            if rule.id != target_rule.id && rule.set_category_id != target_rule.set_category_id {
                return Ok(Some(rule.name.clone()));
            }
            return Ok(None);
        }
    }
    Ok(None)
}

/// Previews how many other transactions would change if `spec` were saved as an enabled rule.
pub fn preview_rule_spec_matches(
    conn: &Connection,
    spec: &RulePreviewSpec<'_>,
    exclude_tx_id: Option<i64>,
) -> Result<ApplyRuleResult, CoreError> {
    if spec.match_field.trim().eq_ignore_ascii_case("raw_sms") || spec.match_pattern.trim().is_empty() {
        return Ok(ApplyRuleResult::default());
    }

    let mut enabled_rules = load_enabled_rules(conn)?;
    let spec_field = spec.match_field.trim();
    let spec_pattern = spec.match_pattern.trim();
    let spec_dir = spec.direction_filter.map(str::trim).filter(|s| !s.is_empty());

    // Mirror update_transaction's in-place rule upsert (including disabled rules)
    // and preserve stored priority, add_labels_json, and amount bounds.
    let existing_rule: Option<RuleRow> = conn
        .query_row(
            "SELECT id, name, match_field, match_pattern, direction_filter, min_amount_minor,
                    max_amount_minor, set_category_id, set_merchant, add_labels_json, priority
             FROM rules
             WHERE LOWER(TRIM(match_field)) = LOWER(?1)
               AND LOWER(TRIM(match_pattern)) = LOWER(?2)
               AND direction_filter IS ?3
             ORDER BY priority DESC, id DESC
             LIMIT 1",
            params![spec_field, spec_pattern, spec_dir],
            |r| {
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
            },
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let target_rule = if let Some(existing) = existing_rule {
        enabled_rules.retain(|r| r.id != existing.id);
        RuleRow {
            id: existing.id,
            name: existing.name,
            match_field: existing.match_field,
            match_pattern: existing.match_pattern,
            direction_filter: existing.direction_filter,
            min_amount_minor: existing.min_amount_minor,
            max_amount_minor: existing.max_amount_minor,
            set_category_id: spec.set_category_id,
            set_merchant: spec.set_merchant.map(str::to_string),
            add_labels_json: existing.add_labels_json,
            priority: existing.priority,
        }
    } else {
        RuleRow {
            id: i64::MAX,
            name: "Preview".to_string(),
            match_field: spec_field.to_string(),
            match_pattern: spec_pattern.to_string(),
            direction_filter: spec_dir.map(str::to_string),
            min_amount_minor: None,
            max_amount_minor: None,
            set_category_id: spec.set_category_id,
            set_merchant: spec.set_merchant.map(str::to_string),
            add_labels_json: "[]".to_string(),
            priority: spec.priority,
        }
    };
    enabled_rules.push(target_rule.clone_row());
    enabled_rules.sort_by(|a, b| b.priority.cmp(&a.priority).then_with(|| b.id.cmp(&a.id)));

    apply_target_rule_against_list(conn, &target_rule, &enabled_rules, exclude_tx_id, true)
}

impl RuleRow {
    fn clone_row(&self) -> Self {
        Self {
            id: self.id,
            name: self.name.clone(),
            match_field: self.match_field.clone(),
            match_pattern: self.match_pattern.clone(),
            direction_filter: self.direction_filter.clone(),
            min_amount_minor: self.min_amount_minor,
            max_amount_minor: self.max_amount_minor,
            set_category_id: self.set_category_id,
            set_merchant: self.set_merchant.clone(),
            add_labels_json: self.add_labels_json.clone(),
            priority: self.priority,
        }
    }
}

fn apply_target_rule_against_list(
    conn: &Connection,
    target_rule: &RuleRow,
    enabled_rules: &[RuleRow],
    exclude_tx_id: Option<i64>,
    dry_run: bool,
) -> Result<ApplyRuleResult, CoreError> {
    let rows = load_bulk_candidates(conn)?;
    let mut updated_count: u32 = 0;
    let mut blocked_by_rule_name: Option<String> = None;

    for row in rows {
        if Some(row.id) == exclude_tx_id {
            continue;
        }
        if matches!(row.category_source.as_str(), "manual" | "raw_sms") {
            continue;
        }
        if !bulk_rule_matches(target_rule, &row) {
            continue;
        }

        let mut win_cat_id: Option<i64> = None;
        let mut win_cat_rule_id: Option<i64> = None;
        let mut win_cat_rule_name: Option<String> = None;
        let mut win_merchant: Option<String> = None;
        let mut merged_labels = parse_labels_json(&row.labels_json);

        for rule in enabled_rules {
            if !bulk_rule_matches(rule, &row) {
                continue;
            }
            if win_cat_id.is_none() && rule.set_category_id.is_some() {
                win_cat_id = rule.set_category_id;
                win_cat_rule_id = Some(rule.id);
                win_cat_rule_name = Some(rule.name.clone());
            }
            if win_merchant.is_none() {
                win_merchant = rule
                    .set_merchant
                    .as_deref()
                    .map(str::trim)
                    .filter(|s| !s.is_empty())
                    .map(str::to_string);
            }
            merge_labels(&mut merged_labels, &rule.add_labels_json)?;
        }

        if target_rule.set_category_id.is_some()
            && win_cat_rule_id != Some(target_rule.id)
            && win_cat_id != target_rule.set_category_id
            && blocked_by_rule_name.is_none()
        {
            blocked_by_rule_name = win_cat_rule_name;
        }

        let new_cat_id = win_cat_id.or(row.category_id);
        let new_cat_source = if win_cat_id.is_some() {
            "rule"
        } else {
            row.category_source.as_str()
        };
        let new_merchant = win_merchant.unwrap_or_else(|| row.merchant.clone());
        let new_labels_json = serde_json::to_string(&merged_labels)
            .map_err(|e| CoreError::Parse(format!("failed to serialize labels: {e}")))?;

        let changed = new_cat_id != row.category_id
            || new_cat_source != row.category_source
            || new_merchant != row.merchant
            || new_labels_json != row.labels_json;

        if changed {
            updated_count = updated_count.saturating_add(1);
            if !dry_run {
                conn.execute(
                    "UPDATE transactions
                     SET category_id = ?1, category_source = ?2, merchant = ?3, labels_json = ?4
                     WHERE id = ?5",
                    params![new_cat_id, new_cat_source, new_merchant, new_labels_json, row.id],
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            }
        }
    }

    Ok(ApplyRuleResult {
        updated_count,
        blocked_by_rule_name,
    })
}

/// Re-evaluates all enabled rules and non-dismissed subscriptions against non-transfer,
/// non-`manual`/non-`raw_sms` rows, preserving `paused` subscription links.
///
/// Updates are staged across all candidates before writing so `lookup_learned_category`
/// never observes mid-pass writes and `dry_run: true` always matches `dry_run: false`.
pub fn reapply_all_rules(conn: &Connection, dry_run: bool) -> Result<u32, CoreError> {
    struct StagedReapplyUpdate {
        tx_id: i64,
        category_id: Option<i64>,
        category_source: &'static str,
        merchant: String,
        labels_json: String,
        subscription_id: Option<i64>,
    }

    let rows = load_bulk_candidates(conn)?;
    let mut staged: Vec<StagedReapplyUpdate> = Vec::new();

    for row in rows {
        if matches!(row.category_source.as_str(), "manual" | "raw_sms") {
            continue;
        }
        let mut senders: Vec<&str> = vec![row.bank_key.as_str()];
        if let Some(tpl_sender) = row.template_sender.as_deref() {
            senders.push(tpl_sender);
        }
        let class = classify_transaction_with_senders(
            conn,
            &row.merchant,
            row.raw_merchant.as_deref(),
            None,
            &senders,
            row.amount_minor,
            row.direction,
        )?;

        let mut merged_labels = parse_labels_json(&row.labels_json);
        for lbl in class.labels {
            if !merged_labels.iter().any(|existing| existing.eq_ignore_ascii_case(&lbl)) {
                merged_labels.push(lbl);
            }
        }
        let new_labels_json = serde_json::to_string(&merged_labels)
            .map_err(|e| CoreError::Parse(format!("failed to serialize labels: {e}")))?;

        let new_sub_id = if class.subscription_id.is_some() {
            class.subscription_id
        } else if row.subscription_status.as_deref() == Some("paused") {
            row.subscription_id
        } else {
            None
        };

        let is_currently_uncat = row.category_id.is_none()
            || row
                .category_name
                .as_deref()
                .map_or(false, |n| n == "Uncategorized");
        let rule_or_sub_set_cat =
            class.matched_rule_id.is_some() || class.category_source == "subscription";

        let (new_cat_id, new_cat_source) = if rule_or_sub_set_cat {
            (class.category_id, class.category_source)
        } else if is_currently_uncat {
            (class.category_id, "auto")
        } else {
            (row.category_id, row.category_source.as_str())
        };

        let changed = new_cat_id != row.category_id
            || new_cat_source != row.category_source
            || class.merchant != row.merchant
            || new_labels_json != row.labels_json
            || new_sub_id != row.subscription_id;

        if changed {
            let static_source: &'static str = match new_cat_source {
                "manual" => "manual",
                "rule" => "rule",
                "raw_sms" => "raw_sms",
                "subscription" => "subscription",
                _ => "auto",
            };
            staged.push(StagedReapplyUpdate {
                tx_id: row.id,
                category_id: new_cat_id,
                category_source: static_source,
                merchant: class.merchant,
                labels_json: new_labels_json,
                subscription_id: new_sub_id,
            });
        }
    }

    if !dry_run {
        for update in &staged {
            conn.execute(
                "UPDATE transactions
                 SET category_id = ?1, category_source = ?2, merchant = ?3,
                     labels_json = ?4, subscription_id = ?5
                 WHERE id = ?6",
                params![
                    update.category_id,
                    update.category_source,
                    update.merchant,
                    update.labels_json,
                    update.subscription_id,
                    update.tx_id
                ],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
        }
    }

    Ok(u32::try_from(staged.len()).unwrap_or(u32::MAX))
}

fn load_bulk_candidate_by_id(
    conn: &Connection,
    tx_id: i64,
) -> Result<Option<BulkTxRow>, CoreError> {
    let raw = conn
        .query_row(
            "SELECT t.id, t.direction, t.amount_minor, t.merchant, t.raw_merchant,
                    t.category_id, c.name, t.category_source, t.labels_json,
                    t.subscription_id, s.status, a.bank_key, tpl.sender_pattern
             FROM transactions t
             JOIN accounts a ON a.id = t.account_id
             LEFT JOIN categories c ON c.id = t.category_id
             LEFT JOIN subscriptions s ON s.id = t.subscription_id
             LEFT JOIN sms_templates tpl ON tpl.id = t.template_id
             WHERE t.id = ?1
               AND t.transfer_pair_id IS NULL
               AND t.direction != 'transfer'",
            params![tx_id],
            |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, i64>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, Option<String>>(4)?,
                    r.get::<_, Option<i64>>(5)?,
                    r.get::<_, Option<String>>(6)?,
                    r.get::<_, String>(7)?,
                    r.get::<_, String>(8)?,
                    r.get::<_, Option<i64>>(9)?,
                    r.get::<_, Option<String>>(10)?,
                    r.get::<_, String>(11)?,
                    r.get::<_, Option<String>>(12)?,
                ))
            },
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?;

    raw.map(|tuple| {
        let (
            id,
            dir_str,
            amount_minor,
            merchant,
            raw_merchant,
            category_id,
            category_name,
            category_source,
            labels_json,
            subscription_id,
            subscription_status,
            bank_key,
            template_sender,
        ) = tuple;
        Ok(BulkTxRow {
            id,
            direction: dir_str.parse::<Direction>()?,
            amount_minor,
            merchant,
            raw_merchant,
            category_id,
            category_name,
            category_source,
            labels_json,
            subscription_id,
            subscription_status,
            bank_key,
            template_sender,
        })
    })
    .transpose()
}

fn load_bulk_candidates(conn: &Connection) -> Result<Vec<BulkTxRow>, CoreError> {
    let mut stmt = conn
        .prepare(
            "SELECT t.id, t.direction, t.amount_minor, t.merchant, t.raw_merchant,
                    t.category_id, c.name, t.category_source, t.labels_json,
                    t.subscription_id, s.status, a.bank_key, tpl.sender_pattern
             FROM transactions t
             JOIN accounts a ON a.id = t.account_id
             LEFT JOIN categories c ON c.id = t.category_id
             LEFT JOIN subscriptions s ON s.id = t.subscription_id
             LEFT JOIN sms_templates tpl ON tpl.id = t.template_id
             WHERE t.transfer_pair_id IS NULL
               AND t.direction != 'transfer'
             ORDER BY t.id ASC",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let rows = stmt
        .query_map([], |r| {
            let dir_str: String = r.get(1)?;
            Ok((
                r.get::<_, i64>(0)?,
                dir_str,
                r.get::<_, i64>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, Option<String>>(4)?,
                r.get::<_, Option<i64>>(5)?,
                r.get::<_, Option<String>>(6)?,
                r.get::<_, String>(7)?,
                r.get::<_, String>(8)?,
                r.get::<_, Option<i64>>(9)?,
                r.get::<_, Option<String>>(10)?,
                r.get::<_, String>(11)?,
                r.get::<_, Option<String>>(12)?,
            ))
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let mut out = Vec::new();
    for item in rows {
        let (
            id,
            dir_str,
            amount_minor,
            merchant,
            raw_merchant,
            category_id,
            category_name,
            category_source,
            labels_json,
            subscription_id,
            subscription_status,
            bank_key,
            template_sender,
        ) = item.map_err(|e| CoreError::Db(e.to_string()))?;
        let direction = dir_str.parse::<Direction>()?;
        out.push(BulkTxRow {
            id,
            direction,
            amount_minor,
            merchant,
            raw_merchant,
            category_id,
            category_name,
            category_source,
            labels_json,
            subscription_id,
            subscription_status,
            bank_key,
            template_sender,
        });
    }
    Ok(out)
}

fn bulk_rule_matches(rule: &RuleRow, row: &BulkTxRow) -> bool {
    let raw_norm = row
        .raw_merchant
        .as_deref()
        .map(normalize_merchant)
        .filter(|s| !s.trim().is_empty());
    let merchant_candidates =
        build_merchant_candidates(&row.merchant, row.raw_merchant.as_deref(), raw_norm.as_deref());
    let mut senders: Vec<&str> = vec![row.bank_key.as_str()];
    if let Some(tpl_sender) = row.template_sender.as_deref() {
        senders.push(tpl_sender);
    }
    rule_matches_candidates_multi_sender(
        rule,
        &merchant_candidates,
        None,
        &senders,
        row.amount_minor,
        row.direction,
    )
}

fn parse_labels_json(raw: &str) -> Vec<String> {
    serde_json::from_str::<Vec<String>>(raw).unwrap_or_default()
}
