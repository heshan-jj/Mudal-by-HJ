use std::collections::HashMap;
use std::str::FromStr;

use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};

use crate::classify::merchant::normalize_merchant;
use crate::classify::rules::{
    build_merchant_candidates, classify_transaction_with_senders, load_enabled_rules,
    lookup_category_id, rule_matches_candidates_multi_sender,
};
use crate::db::Database;
use crate::error::CoreError;
use crate::sms::Direction;

const MS_PER_DAY: i64 = 86_400_000;

/// Recurrence cadence for detected or confirmed subscriptions.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Cadence {
    Weekly,
    Monthly,
    Quarterly,
    Yearly,
}

impl Cadence {
    pub fn as_str(&self) -> &'static str {
        match self {
            Cadence::Weekly => "weekly",
            Cadence::Monthly => "monthly",
            Cadence::Quarterly => "quarterly",
            Cadence::Yearly => "yearly",
        }
    }

    pub fn interval_days(&self) -> i64 {
        match self {
            Cadence::Weekly => 7,
            Cadence::Monthly => 30,
            Cadence::Quarterly => 91,
            Cadence::Yearly => 365,
        }
    }

    fn tolerance_days(&self) -> i64 {
        match self {
            Cadence::Weekly => 2,
            Cadence::Monthly => 4,
            Cadence::Quarterly => 7,
            Cadence::Yearly => 14,
        }
    }
}

impl FromStr for Cadence {
    type Err = CoreError;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s.trim().to_ascii_lowercase().as_str() {
            "weekly" => Ok(Cadence::Weekly),
            "monthly" => Ok(Cadence::Monthly),
            "quarterly" => Ok(Cadence::Quarterly),
            "yearly" => Ok(Cadence::Yearly),
            other => Err(CoreError::Parse(format!("unknown cadence: {other}"))),
        }
    }
}

struct ExpensePoint {
    merchant: String,
    amount_minor: i64,
    occurred_at_ms: i64,
    account_id: i64,
    category_id: Option<i64>,
}

struct ExistingSub {
    id: i64,
    status: String,
    cadence: Cadence,
    last_paid_at: Option<i64>,
}

/// Scans non-excluded expense transactions for recurring merchants and inserts new
/// `candidate` subscriptions, returning the count of newly inserted candidates.
pub fn detect_subscription_candidates(db: &Database) -> Result<usize, CoreError> {
    db.with_conn(|conn| {
        let mut groups: HashMap<String, Vec<ExpensePoint>> = HashMap::new();
        {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT merchant, amount_minor, occurred_at, account_id, category_id
                     FROM transactions
                     WHERE direction = 'expense' AND is_excluded = 0 AND amount_minor > 0
                     ORDER BY occurred_at ASC, id ASC",
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;

            let rows = stmt
                .query_map([], |r| {
                    Ok(ExpensePoint {
                        merchant: r.get(0)?,
                        amount_minor: r.get(1)?,
                        occurred_at_ms: r.get(2)?,
                        account_id: r.get(3)?,
                        category_id: r.get(4)?,
                    })
                })
                .map_err(|e| CoreError::Db(e.to_string()))?;

            for row in rows {
                let point = row.map_err(|e| CoreError::Db(e.to_string()))?;
                let key = point.merchant.trim().to_lowercase();
                if !key.is_empty() {
                    groups.entry(key).or_default().push(point);
                }
            }
        }

        let mut existing: HashMap<String, ExistingSub> = HashMap::new();
        {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT id, merchant_key, status, cadence, last_paid_at
                     FROM subscriptions
                     ORDER BY id ASC",
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;

            let rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, String>(3)?,
                        r.get::<_, Option<i64>>(4)?,
                    ))
                })
                .map_err(|e| CoreError::Db(e.to_string()))?;

            for row in rows {
                let (id, key, status, cadence_str, last_paid_at) =
                    row.map_err(|e| CoreError::Db(e.to_string()))?;
                let cadence = Cadence::from_str(&cadence_str)?;
                existing.entry(key).or_insert(ExistingSub {
                    id,
                    status,
                    cadence,
                    last_paid_at,
                });
            }
        }

        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;
        let subs_cat_id = lookup_category_id(&tx, "Subscriptions")?;
        let mut inserted = 0usize;
        let mut active_sub_ids: Vec<i64> = existing
            .values()
            .filter(|s| matches!(s.status.as_str(), "candidate" | "active"))
            .map(|s| s.id)
            .collect();

        // Backfill missing category_id on existing candidate subscriptions.
        if let Some(cat_id) = subs_cat_id {
            tx.execute(
                "UPDATE subscriptions SET category_id = ?1 WHERE status = 'candidate' AND category_id IS NULL",
                params![cat_id],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
        }

        for (merchant_key, points) in groups {
            if points.len() < 2 {
                continue;
            }
            let Some(cadence) = match_cadence(&points) else {
                continue;
            };
            if !amounts_within_tolerance(&points) {
                continue;
            }

            let latest = &points[points.len() - 1];
            if let Some(sub) = existing.get(&merchant_key) {
                if matches!(sub.status.as_str(), "candidate" | "active")
                    && latest.occurred_at_ms > sub.last_paid_at.unwrap_or(i64::MIN)
                {
                    let next_due = latest.occurred_at_ms + sub.cadence.interval_days() * MS_PER_DAY;
                    tx.execute(
                        "UPDATE subscriptions SET last_paid_at = ?1, next_due_at = ?2 WHERE id = ?3",
                        params![latest.occurred_at_ms, next_due, sub.id],
                    )
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                }
                continue;
            }

            let next_due = latest.occurred_at_ms + cadence.interval_days() * MS_PER_DAY;
            let category_id = subs_cat_id.or(latest.category_id);
            tx.execute(
                "INSERT INTO subscriptions (
                    merchant_key, display_name, amount_minor, cadence, next_due_at,
                    account_id, category_id, status, last_paid_at
                 ) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, 'candidate', ?8)",
                params![
                    merchant_key,
                    latest.merchant.trim(),
                    latest.amount_minor,
                    cadence.as_str(),
                    next_due,
                    latest.account_id,
                    category_id,
                    latest.occurred_at_ms,
                ],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
            let new_sub_id = tx.last_insert_rowid();
            active_sub_ids.push(new_sub_id);
            inserted += 1;
        }

        for sub_id in active_sub_ids {
            sync_subscription_transactions(&tx, sub_id, false)?;
        }

        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(inserted)
    })
}

/// Links unlinked matching expense rows to `sub_id` and moves non-manual/non-rule/non-`raw_sms`
/// rows into the subscription's category (`Subscriptions` by default).
pub fn sync_subscription_transactions(
    conn: &Connection,
    sub_id: i64,
    resync_existing_sub_rows: bool,
) -> Result<u32, CoreError> {
    let Some((merchant_key, sub_cat_id, status)): Option<(String, Option<i64>, String)> = conn
        .query_row(
            "SELECT merchant_key, category_id, status FROM subscriptions WHERE id = ?1",
            params![sub_id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?
    else {
        return Ok(0);
    };

    if !matches!(status.as_str(), "candidate" | "active") {
        return Ok(0);
    }
    let key_norm = merchant_key.trim().to_lowercase();
    if key_norm.is_empty() {
        return Ok(0);
    }
    let target_cat = match sub_cat_id {
        Some(id) => Some(id),
        None => lookup_category_id(conn, "Subscriptions")?,
    };
    let enabled_rules = load_enabled_rules(conn)?;

    let mut stmt = conn
        .prepare(
            "SELECT t.id, t.merchant, t.raw_merchant, t.amount_minor, t.category_id,
                    t.category_source, t.subscription_id, a.bank_key, tpl.sender_pattern
             FROM transactions t
             JOIN accounts a ON a.id = t.account_id
             LEFT JOIN sms_templates tpl ON tpl.id = t.template_id
             WHERE t.direction = 'expense'
               AND t.is_excluded = 0
               AND t.transfer_pair_id IS NULL
               AND (t.subscription_id IS NULL OR (?1 = 1 AND t.subscription_id = ?2))",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let rows = stmt
        .query_map(params![i64::from(resync_existing_sub_rows), sub_id], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<String>>(2)?,
                r.get::<_, i64>(3)?,
                r.get::<_, Option<i64>>(4)?,
                r.get::<_, String>(5)?,
                r.get::<_, Option<i64>>(6)?,
                r.get::<_, String>(7)?,
                r.get::<_, Option<String>>(8)?,
            ))
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let candidates = rows
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let mut updated: u32 = 0;
    for (
        tx_id,
        merchant,
        raw_merchant,
        amount_minor,
        cur_cat,
        cur_src,
        cur_sub,
        bank_key,
        tpl_sender,
    ) in candidates
    {
        let raw_norm = raw_merchant
            .as_deref()
            .map(normalize_merchant)
            .filter(|s| !s.trim().is_empty());
        let matches_key = merchant.trim().to_lowercase() == key_norm
            || raw_norm
                .as_deref()
                .map_or(false, |rn| rn.trim().to_lowercase() == key_norm);
        if !matches_key {
            continue;
        }

        let is_unlinked = cur_sub.is_none();
        let is_protected = matches!(cur_src.as_str(), "manual" | "raw_sms" | "rule");
        let merchant_candidates =
            build_merchant_candidates(&merchant, raw_merchant.as_deref(), raw_norm.as_deref());
        let mut senders: Vec<&str> = vec![bank_key.as_str()];
        if let Some(s) = tpl_sender.as_deref() {
            senders.push(s);
        }
        let rule_overrides_category = enabled_rules.iter().any(|rule| {
            rule.set_category_id.is_some()
                && rule_matches_candidates_multi_sender(
                    rule,
                    &merchant_candidates,
                    None,
                    &senders,
                    amount_minor,
                    Direction::Expense,
                )
        });

        let should_update_cat = !is_protected
            && !rule_overrides_category
            && (is_unlinked || (resync_existing_sub_rows && cur_src == "subscription"));

        let new_sub = Some(sub_id);
        let (new_cat, new_src) = if should_update_cat {
            (target_cat, "subscription")
        } else {
            (cur_cat, cur_src.as_str())
        };

        if new_sub != cur_sub || new_cat != cur_cat || new_src != cur_src {
            conn.execute(
                "UPDATE transactions
                 SET subscription_id = ?1, category_id = ?2, category_source = ?3
                 WHERE id = ?4",
                params![new_sub, new_cat, new_src, tx_id],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
            updated = updated.saturating_add(1);
        }
    }

    Ok(updated)
}

/// Unlinks all transactions from `sub_id` first, then reclassifies formerly `subscription`-sourced
/// rows so sibling rows never leak `"Subscriptions"` back via learned habits.
pub fn dismiss_subscription_transactions(conn: &Connection, sub_id: i64) -> Result<u32, CoreError> {
    let mut stmt = conn
        .prepare(
            "SELECT t.id, t.merchant, t.raw_merchant, t.amount_minor, t.direction,
                    a.bank_key, tpl.sender_pattern, t.category_source, t.transfer_pair_id
             FROM transactions t
             JOIN accounts a ON a.id = t.account_id
             LEFT JOIN sms_templates tpl ON tpl.id = t.template_id
             WHERE t.subscription_id = ?1",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let rows = stmt
        .query_map(params![sub_id], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, Option<String>>(2)?,
                r.get::<_, i64>(3)?,
                r.get::<_, String>(4)?,
                r.get::<_, String>(5)?,
                r.get::<_, Option<String>>(6)?,
                r.get::<_, String>(7)?,
                r.get::<_, Option<String>>(8)?,
            ))
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let affected = rows
        .collect::<Result<Vec<_>, _>>()
        .map_err(|e| CoreError::Db(e.to_string()))?;
    if affected.is_empty() {
        return Ok(0);
    }

    // Phase 1: clear ALL linked non-transfer rows before reclassifying any.
    conn.execute(
        "UPDATE transactions
         SET subscription_id = NULL, category_id = NULL, category_source = 'auto'
         WHERE subscription_id = ?1
           AND category_source = 'subscription'
           AND transfer_pair_id IS NULL
           AND direction != 'transfer'",
        params![sub_id],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;
    conn.execute(
        "UPDATE transactions
         SET subscription_id = NULL
         WHERE subscription_id = ?1",
        params![sub_id],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;

    // Phase 2: restore natural category on cleared subscription-sourced rows.
    for (tx_id, merchant, raw_merchant, amount_minor, dir_str, bank_key, tpl_sender, src, pair_id) in
        &affected
    {
        if src != "subscription" || pair_id.is_some() || dir_str == "transfer" {
            continue;
        }
        let direction = dir_str.parse::<Direction>()?;
        let mut senders: Vec<&str> = vec![bank_key.as_str()];
        if let Some(s) = tpl_sender.as_deref() {
            senders.push(s);
        }
        let class = classify_transaction_with_senders(
            conn,
            merchant,
            raw_merchant.as_deref(),
            None,
            &senders,
            *amount_minor,
            direction,
        )?;
        conn.execute(
            "UPDATE transactions
             SET category_id = ?1, category_source = ?2, subscription_id = ?3
             WHERE id = ?4",
            params![class.category_id, class.category_source, class.subscription_id, tx_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
    }

    Ok(u32::try_from(affected.len()).unwrap_or(u32::MAX))
}

/// Converts a recurring subscription amount in minor units to its rounded monthly equivalent.
pub fn monthly_equivalent_minor(amount_minor: i64, cadence: Cadence) -> i64 {
    let amount = i128::from(amount_minor);
    match cadence {
        Cadence::Weekly => div_round_i128(amount * 52, 12) as i64,
        Cadence::Monthly => amount_minor,
        Cadence::Quarterly => div_round_i128(amount, 3) as i64,
        Cadence::Yearly => div_round_i128(amount, 12) as i64,
    }
}

fn match_cadence(points: &[ExpensePoint]) -> Option<Cadence> {
    const ALL: [Cadence; 4] = [
        Cadence::Weekly,
        Cadence::Monthly,
        Cadence::Quarterly,
        Cadence::Yearly,
    ];
    ALL.into_iter().find(|cadence| {
        let min_ms = (cadence.interval_days() - cadence.tolerance_days()) * MS_PER_DAY;
        let max_ms = (cadence.interval_days() + cadence.tolerance_days()) * MS_PER_DAY;
        points.windows(2).all(|pair| {
            let delta = pair[1].occurred_at_ms - pair[0].occurred_at_ms;
            delta >= min_ms && delta <= max_ms
        })
    })
}

fn amounts_within_tolerance(points: &[ExpensePoint]) -> bool {
    let mut amounts: Vec<i64> = points.iter().map(|p| p.amount_minor).collect();
    amounts.sort_unstable();
    let mid = amounts.len() / 2;
    let median = if amounts.len() % 2 == 1 {
        i128::from(amounts[mid])
    } else {
        (i128::from(amounts[mid - 1]) + i128::from(amounts[mid])) / 2
    };
    if median <= 0 {
        return false;
    }
    // Integer check for ±10% FX drift without floating-point rounding error.
    amounts
        .iter()
        .all(|&a| (i128::from(a) - median).abs() * 10 <= median)
}

fn div_round_i128(num: i128, den: i128) -> i128 {
    let q = num / den;
    let r = num % den;
    if r.abs() * 2 >= den.abs() {
        if (num >= 0) == (den >= 0) {
            q + 1
        } else {
            q - 1
        }
    } else {
        q
    }
}
