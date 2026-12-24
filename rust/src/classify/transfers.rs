use std::collections::HashSet;

use chrono::{DateTime, FixedOffset};
use rusqlite::{params, Connection, OptionalExtension};

use crate::classify::accounts::recompute_account_balance;
use crate::classify::rules::lookup_category_id;
use crate::db::Database;
use crate::error::CoreError;
use crate::sms::Direction;

const FIFTEEN_MINUTES_MS: i64 = 15 * 60 * 1000;
const TWENTY_FOUR_HOURS_MS: i64 = 24 * 60 * 60 * 1000;
const SLST_OFFSET_SECS: i32 = 5 * 3600 + 30 * 60;
const UNLINKED_TRANSFER_PAIRS_KEY: &str = "unlinked_transfer_pairs";
const TRANSFER_KEYWORDS: &[&str] = &["transfer", "cefts", "slips", "fund trf", "own account"];

struct CandidateTx {
    id: i64,
    account_id: i64,
    amount_minor: i64,
    occurred_at: i64,
    has_transfer_keyword: bool,
}

/// Pairs unpaired, non-excluded `expense` and `income` transactions of the same amount across
/// distinct accounts when within 15 minutes or on the same SLST day with a transfer keyword,
/// skipping pairs previously unlinked by the user.
pub fn detect_transfer_pairs(db: &Database) -> Result<usize, CoreError> {
    db.with_conn(|conn| {
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let expenses = load_candidates(&tx, "expense")?;
        let incomes = load_candidates(&tx, "income")?;
        let suppressed = load_unlinked_pairs(&tx)?;
        let transfer_cat_id = lookup_category_id(&tx, "Transfer")?;

        let mut used_incomes = HashSet::new();
        let mut paired_count = 0usize;

        for exp in &expenses {
            let best_inc = incomes
                .iter()
                .filter(|inc| {
                    !used_incomes.contains(&inc.id)
                        && inc.account_id != exp.account_id
                        && inc.amount_minor == exp.amount_minor
                        && !suppressed.contains(&canonical_pair_key(exp.id, inc.id))
                        && matches_transfer_window(exp, inc)
                })
                .min_by_key(|inc| ((exp.occurred_at - inc.occurred_at).abs(), inc.id));

            let Some(inc) = best_inc else {
                continue;
            };

            used_incomes.insert(inc.id);
            let pair_id = format!("trf_{}_{}", exp.id, inc.id);

            for tx_id in [exp.id, inc.id] {
                tx.execute(
                    "UPDATE transactions
                     SET direction = 'transfer',
                         category_id = ?1,
                         category_source = 'auto',
                         subscription_id = NULL,
                         transfer_pair_id = ?2
                     WHERE id = ?3",
                    params![transfer_cat_id, pair_id, tx_id],
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            }
            paired_count += 1;
        }

        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(paired_count)
    })
}

/// Unlinks a transfer pair previously created by [`detect_transfer_pairs`], restoring the exact
/// original `expense`/`income` directions, reclassifying their categories, persisting suppression
/// so future ingests do not re-pair them, and recomputing affected account balances.
pub fn unlink_transfer_pair(db: &Database, pair_id: &str) -> Result<(), CoreError> {
    db.with_conn(|conn| {
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let account_ids = unlink_transfer_pair_in_tx(&tx, pair_id)?;
        for account_id in account_ids {
            recompute_account_balance(&tx, account_id)?;
        }

        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(())
    })
}

pub(crate) fn unlink_transfer_pair_in_tx(
    conn: &Connection,
    pair_id: &str,
) -> Result<Vec<i64>, CoreError> {
    let (expense_id, income_id) = parse_transfer_pair_id(pair_id)
        .ok_or_else(|| CoreError::InvalidInput(format!("invalid transfer pair id: {pair_id}")))?;

    let rows = load_pair_rows(conn, pair_id)?;
    if rows.is_empty() {
        return Err(CoreError::NotFound(format!(
            "transfer pair {pair_id} not found"
        )));
    }

    let mut account_ids = Vec::new();
    for (tx_id, account_id, merchant, raw_merchant, amount_minor) in rows {
        let restored_dir = if tx_id == expense_id {
            Direction::Expense
        } else if tx_id == income_id {
            Direction::Income
        } else {
            return Err(CoreError::Db(format!(
                "transaction {tx_id} does not match transfer pair {pair_id}"
            )));
        };

        let classification = crate::classify::classify_transaction_with_meta(
            conn,
            &merchant,
            raw_merchant.as_deref(),
            None,
            None,
            amount_minor,
            restored_dir,
        )?;

        conn.execute(
            "UPDATE transactions
             SET direction = ?1,
                 category_id = ?2,
                 category_source = ?3,
                 subscription_id = ?4,
                 transfer_pair_id = NULL
             WHERE id = ?5",
            params![
                restored_dir.as_str(),
                classification.category_id,
                classification.category_source,
                classification.subscription_id,
                tx_id
            ],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        if !account_ids.contains(&account_id) {
            account_ids.push(account_id);
        }
    }

    record_unlinked_pair(conn, expense_id, income_id)?;
    Ok(account_ids)
}

fn canonical_pair_key(id_a: i64, id_b: i64) -> String {
    if id_a <= id_b {
        format!("{id_a}:{id_b}")
    } else {
        format!("{id_b}:{id_a}")
    }
}

fn load_unlinked_pairs(conn: &Connection) -> Result<HashSet<String>, CoreError> {
    let raw: Option<String> = conn
        .query_row(
            "SELECT value_json FROM settings WHERE key = ?1",
            params![UNLINKED_TRANSFER_PAIRS_KEY],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?;
    match raw {
        Some(json) => {
            let list: Vec<String> = serde_json::from_str(&json).map_err(|e| {
                CoreError::Parse(format!("invalid {UNLINKED_TRANSFER_PAIRS_KEY}: {e}"))
            })?;
            Ok(list.into_iter().collect())
        }
        None => Ok(HashSet::new()),
    }
}

fn record_unlinked_pair(conn: &Connection, id_a: i64, id_b: i64) -> Result<(), CoreError> {
    let mut set = load_unlinked_pairs(conn)?;
    set.insert(canonical_pair_key(id_a, id_b));
    let mut list: Vec<String> = set.into_iter().collect();
    list.sort();
    let json = serde_json::to_string(&list).map_err(|e| CoreError::Parse(e.to_string()))?;
    conn.execute(
        "INSERT OR REPLACE INTO settings (key, value_json) VALUES (?1, ?2)",
        params![UNLINKED_TRANSFER_PAIRS_KEY, json],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;
    Ok(())
}

pub(crate) fn parse_transfer_pair_id(pair_id: &str) -> Option<(i64, i64)> {
    let rest = pair_id.strip_prefix("trf_")?;
    let (exp_str, inc_str) = rest.split_once('_')?;
    let exp_id = exp_str.parse::<i64>().ok()?;
    let inc_id = inc_str.parse::<i64>().ok()?;
    if exp_id <= 0 || inc_id <= 0 || exp_id == inc_id {
        return None;
    }
    Some((exp_id, inc_id))
}

fn load_candidates(conn: &Connection, direction: &str) -> Result<Vec<CandidateTx>, CoreError> {
    let mut stmt = conn
        .prepare_cached(
            "SELECT id, account_id, amount_minor, occurred_at, merchant, raw_merchant, notes
             FROM transactions
             WHERE transfer_pair_id IS NULL
               AND is_excluded = 0
               AND direction = ?1
               AND amount_minor > 0
             ORDER BY occurred_at ASC, id ASC",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let rows = stmt
        .query_map(params![direction], |r| {
            let merchant: String = r.get(4)?;
            let raw_merchant: Option<String> = r.get(5)?;
            let notes: Option<String> = r.get(6)?;
            Ok(CandidateTx {
                id: r.get(0)?,
                account_id: r.get(1)?,
                amount_minor: r.get(2)?,
                occurred_at: r.get(3)?,
                has_transfer_keyword: contains_transfer_keyword(
                    &merchant,
                    raw_merchant.as_deref(),
                    notes.as_deref(),
                ),
            })
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| CoreError::Db(e.to_string()))
}

fn load_pair_rows(
    conn: &Connection,
    pair_id: &str,
) -> Result<Vec<(i64, i64, String, Option<String>, i64)>, CoreError> {
    let mut stmt = conn
        .prepare_cached(
            "SELECT id, account_id, merchant, raw_merchant, amount_minor
             FROM transactions
             WHERE transfer_pair_id = ?1
             ORDER BY id ASC",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let rows = stmt
        .query_map(params![pair_id], |r| {
            Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| CoreError::Db(e.to_string()))
}

fn matches_transfer_window(exp: &CandidateTx, inc: &CandidateTx) -> bool {
    let diff = (exp.occurred_at - inc.occurred_at).abs();
    if diff <= FIFTEEN_MINUTES_MS {
        return true;
    }
    if diff <= TWENTY_FOUR_HOURS_MS && (exp.has_transfer_keyword || inc.has_transfer_keyword) {
        let slst = FixedOffset::east_opt(SLST_OFFSET_SECS).expect("valid SLST timezone offset");
        let exp_day = DateTime::from_timestamp_millis(exp.occurred_at)
            .map(|dt| dt.with_timezone(&slst).date_naive());
        let inc_day = DateTime::from_timestamp_millis(inc.occurred_at)
            .map(|dt| dt.with_timezone(&slst).date_naive());
        return matches!((exp_day, inc_day), (Some(a), Some(b)) if a == b);
    }
    false
}

fn contains_transfer_keyword(
    merchant: &str,
    raw_merchant: Option<&str>,
    notes: Option<&str>,
) -> bool {
    [Some(merchant), raw_merchant, notes]
        .into_iter()
        .flatten()
        .any(|text| {
            let lower = text.to_lowercase();
            TRANSFER_KEYWORDS.iter().any(|kw| lower.contains(kw))
        })
}
