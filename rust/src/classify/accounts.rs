use std::collections::{BTreeMap, HashSet};

use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};

use crate::classify::transfers::parse_transfer_pair_id;
use crate::db::Database;
use crate::error::CoreError;

const MANUAL_BALANCE_ANCHORS_KEY: &str = "manual_balance_anchors";

#[derive(Debug, Clone, Copy, Serialize, Deserialize)]
pub(crate) struct ManualBalanceAnchor {
    pub balance_minor: i64,
    pub anchored_at_ms: i64,
}

fn canonical_bank_key_and_label(raw: &str) -> (String, String) {
    let upper = raw.trim().to_ascii_uppercase();
    if upper.is_empty() {
        return ("UNKNOWN".to_string(), "Unknown Bank".to_string());
    }
    if upper.contains("SAMPATH") || upper.contains("SAMPCCTXN") || upper.contains("VISHWA") {
        return ("SAMPATH".to_string(), "Sampath Bank".to_string());
    }
    if upper.contains("COMBANK") || upper.contains("COMBNK") || upper == "COMB" || upper == "CBC" {
        return ("COMBANK".to_string(), "Commercial Bank".to_string());
    }
    if upper.starts_with("HNB") {
        return ("HNB".to_string(), "HNB".to_string());
    }
    if upper.starts_with("BOC") {
        return ("BOC".to_string(), "Bank of Ceylon".to_string());
    }
    if upper == "NTB" || upper.contains("NATIONS") {
        return ("NTB".to_string(), "Nations Trust".to_string());
    }
    if upper == "NDB" || upper.contains("NDBBANK") {
        return ("NDB".to_string(), "NDB Bank".to_string());
    }
    if upper == "NSB" {
        return ("NSB".to_string(), "NSB".to_string());
    }
    (upper.clone(), upper)
}

fn clean_account_hint(raw: Option<&str>) -> Option<String> {
    let s = raw?.trim();
    if s.is_empty() {
        return None;
    }
    // Clean "#4101" / "**7700" / "*4567" -> "4101" / "7700" / "4567", and long numeric accounts -> last 4 digits.
    let stripped = s.trim_start_matches(&['#', '*'][..]);
    if !stripped.is_empty() && stripped.chars().all(|c| c.is_ascii_digit()) {
        if stripped.len() >= 4 {
            return Some(stripped[stripped.len() - 4..].to_string());
        }
        return Some(stripped.to_string());
    }
    Some(s.to_string())
}

/// Finds an active or merged account matching `(bank_key, account_hint)` (following `merged_into_id`
/// chains), or creates a new `savings` account if none exists. Updates `balance_minor` when a
/// fresher or equal-timestamp balance snapshot is provided.
pub fn resolve_or_create_account(
    conn: &Connection,
    bank_key: &str,
    account_hint: Option<&str>,
    balance_after_minor: Option<i64>,
    occurred_at_ms: i64,
) -> Result<i64, CoreError> {
    let (canonical_key, display_bank) = canonical_bank_key_and_label(bank_key);
    let bank_key = canonical_key.as_str();
    let cleaned_hint = clean_account_hint(account_hint);
    let account_hint = cleaned_hint.as_deref();

    let matched_id: Option<i64> = conn
        .query_row(
            "SELECT id FROM accounts
             WHERE bank_key = ?1 AND account_hint IS ?2
               AND (is_archived = 0 OR merged_into_id IS NOT NULL)
             ORDER BY (is_archived = 0 AND merged_into_id IS NULL) DESC,
                      (merged_into_id IS NOT NULL) DESC,
                      id ASC
             LIMIT 1",
            params![bank_key, account_hint],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?;

    if let Some(start_id) = matched_id {
        let account_id = follow_merge_chain(conn, start_id)?;
        if let Some(balance_minor) = balance_after_minor {
            let updated_at: Option<i64> = conn
                .query_row(
                    "SELECT balance_updated_at FROM accounts WHERE id = ?1",
                    params![account_id],
                    |r| r.get(0),
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;

            if updated_at.map_or(true, |prev| occurred_at_ms >= prev) {
                conn.execute(
                    "UPDATE accounts SET balance_minor = ?1, balance_updated_at = ?2 WHERE id = ?3",
                    params![balance_minor, occurred_at_ms, account_id],
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            }
        }
        return Ok(account_id);
    }

    let name = match account_hint {
        Some(hint) => format!("{display_bank} ••{hint}"),
        None => display_bank,
    };
    let balance_minor = balance_after_minor.unwrap_or(0);
    let balance_updated_at = balance_after_minor.map(|_| occurred_at_ms);

    conn.execute(
        "INSERT INTO accounts (bank_key, name, account_hint, account_type, balance_minor, balance_updated_at)
         VALUES (?1, ?2, ?3, 'savings', ?4, ?5)",
        params![bank_key, name, account_hint, balance_minor, balance_updated_at],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;

    Ok(conn.last_insert_rowid())
}

/// Recomputes an account's balance from the newer of its latest non-excluded
/// `balance_after_minor` SMS snapshot and its manual balance anchor (stored in `settings`),
/// plus signed deltas of subsequent non-excluded transactions. When neither anchor exists,
/// sums all non-excluded transaction deltas on the account.
pub fn recompute_account_balance(conn: &Connection, account_id: i64) -> Result<i64, CoreError> {
    ensure_account_exists(conn, account_id)?;

    let snap: Option<(i64, i64, i64)> = conn
        .query_row(
            "SELECT id, balance_after_minor, occurred_at
             FROM transactions
             WHERE account_id = ?1 AND is_excluded = 0 AND balance_after_minor IS NOT NULL
             ORDER BY occurred_at DESC, id DESC
             LIMIT 1",
            params![account_id],
            |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let anchors = load_manual_anchors(conn)?;
    let manual = anchors.get(&account_id.to_string()).copied();

    let (mut balance, balance_updated_at, delta_rows) = match (manual, snap) {
        (Some(m), Some((_, _, snap_time))) if m.anchored_at_ms >= snap_time => (
            m.balance_minor,
            Some(m.anchored_at_ms),
            load_delta_rows(conn, account_id, Some((m.anchored_at_ms, None)))?,
        ),
        (Some(m), None) => (
            m.balance_minor,
            Some(m.anchored_at_ms),
            load_delta_rows(conn, account_id, Some((m.anchored_at_ms, None)))?,
        ),
        (_, Some((snap_id, snap_balance, snap_time))) => (
            snap_balance,
            Some(snap_time),
            load_delta_rows(conn, account_id, Some((snap_time, Some(snap_id))))?,
        ),
        (None, None) => (0, None, load_delta_rows(conn, account_id, None)?),
    };

    for (tx_id, direction, amount_minor, transfer_pair_id) in delta_rows {
        balance += signed_tx_delta(tx_id, &direction, amount_minor, transfer_pair_id.as_deref());
    }

    conn.execute(
        "UPDATE accounts SET balance_minor = ?1, balance_updated_at = ?2 WHERE id = ?3",
        params![balance, balance_updated_at, account_id],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;

    Ok(balance)
}

pub(crate) fn set_manual_balance_anchor(
    conn: &Connection,
    account_id: i64,
    balance_minor: i64,
    anchored_at_ms: i64,
) -> Result<(), CoreError> {
    let mut anchors = load_manual_anchors(conn)?;
    anchors.insert(
        account_id.to_string(),
        ManualBalanceAnchor {
            balance_minor,
            anchored_at_ms,
        },
    );
    save_manual_anchors(conn, &anchors)
}

fn load_manual_anchors(
    conn: &Connection,
) -> Result<BTreeMap<String, ManualBalanceAnchor>, CoreError> {
    let raw: Option<String> = conn
        .query_row(
            "SELECT value_json FROM settings WHERE key = ?1",
            params![MANUAL_BALANCE_ANCHORS_KEY],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?;
    match raw {
        Some(json) => serde_json::from_str(&json)
            .map_err(|e| CoreError::Parse(format!("invalid {MANUAL_BALANCE_ANCHORS_KEY}: {e}"))),
        None => Ok(BTreeMap::new()),
    }
}

fn save_manual_anchors(
    conn: &Connection,
    anchors: &BTreeMap<String, ManualBalanceAnchor>,
) -> Result<(), CoreError> {
    let json = serde_json::to_string(anchors).map_err(|e| CoreError::Parse(e.to_string()))?;
    conn.execute(
        "INSERT OR REPLACE INTO settings (key, value_json) VALUES (?1, ?2)",
        params![MANUAL_BALANCE_ANCHORS_KEY, json],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;
    Ok(())
}

fn load_delta_rows(
    conn: &Connection,
    account_id: i64,
    after: Option<(i64, Option<i64>)>,
) -> Result<Vec<(i64, String, i64, Option<String>)>, CoreError> {
    let map_row = |r: &rusqlite::Row<'_>| {
        Ok((
            r.get::<_, i64>(0)?,
            r.get::<_, String>(1)?,
            r.get::<_, i64>(2)?,
            r.get::<_, Option<String>>(3)?,
        ))
    };
    match after {
        Some((anchor_time, Some(snap_id))) => {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT id, direction, amount_minor, transfer_pair_id
                     FROM transactions
                     WHERE account_id = ?1 AND is_excluded = 0
                       AND (occurred_at > ?2 OR (occurred_at = ?2 AND id > ?3))
                     ORDER BY occurred_at ASC, id ASC",
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            let rows = stmt
                .query_map(params![account_id, anchor_time, snap_id], map_row)
                .map_err(|e| CoreError::Db(e.to_string()))?;
            rows.collect::<Result<Vec<_>, _>>()
                .map_err(|e| CoreError::Db(e.to_string()))
        }
        Some((anchor_time, None)) => {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT id, direction, amount_minor, transfer_pair_id
                     FROM transactions
                     WHERE account_id = ?1 AND is_excluded = 0 AND occurred_at > ?2
                     ORDER BY occurred_at ASC, id ASC",
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            let rows = stmt
                .query_map(params![account_id, anchor_time], map_row)
                .map_err(|e| CoreError::Db(e.to_string()))?;
            rows.collect::<Result<Vec<_>, _>>()
                .map_err(|e| CoreError::Db(e.to_string()))
        }
        None => {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT id, direction, amount_minor, transfer_pair_id
                     FROM transactions
                     WHERE account_id = ?1 AND is_excluded = 0
                     ORDER BY occurred_at ASC, id ASC",
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            let rows = stmt
                .query_map(params![account_id], map_row)
                .map_err(|e| CoreError::Db(e.to_string()))?;
            rows.collect::<Result<Vec<_>, _>>()
                .map_err(|e| CoreError::Db(e.to_string()))
        }
    }
}

fn signed_tx_delta(
    tx_id: i64,
    direction: &str,
    amount_minor: i64,
    transfer_pair_id: Option<&str>,
) -> i64 {
    match direction {
        "expense" => -amount_minor,
        "income" => amount_minor,
        "transfer" => match transfer_pair_id.and_then(parse_transfer_pair_id) {
            Some((exp_id, _)) if tx_id == exp_id => -amount_minor,
            Some((_, inc_id)) if tx_id == inc_id => amount_minor,
            _ => 0,
        },
        _ => 0,
    }
}

/// Merges `source_id` into `target_id` atomically, repointing transactions, subscriptions,
/// goals, and prior merge pointers, archiving `source_id`, and recomputing `target_id`'s balance.
pub fn merge_accounts(db: &Database, source_id: i64, target_id: i64) -> Result<(), CoreError> {
    if source_id == target_id {
        return Err(CoreError::InvalidInput(
            "cannot merge an account into itself".to_string(),
        ));
    }

    db.with_conn(|conn| {
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;

        ensure_account_exists(&tx, source_id)?;
        ensure_account_exists(&tx, target_id)?;

        let effective_target_id = follow_merge_chain(&tx, target_id)?;
        if effective_target_id == source_id {
            return Err(CoreError::InvalidInput(
                "cannot merge accounts: operation would create a merge cycle".to_string(),
            ));
        }

        let target_archived: i64 = tx
            .query_row(
                "SELECT is_archived FROM accounts WHERE id = ?1",
                params![effective_target_id],
                |r| r.get(0),
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
        if target_archived != 0 {
            return Err(CoreError::InvalidInput(format!(
                "cannot merge into archived account {effective_target_id}"
            )));
        }

        let mut anchors = load_manual_anchors(&tx)?;
        if let Some(src_anchor) = anchors.remove(&source_id.to_string()) {
            let has_snapshot: i64 = tx
                .query_row(
                    "SELECT EXISTS(
                         SELECT 1 FROM transactions
                         WHERE account_id IN (?1, ?2)
                           AND is_excluded = 0
                           AND balance_after_minor IS NOT NULL
                     )",
                    params![source_id, effective_target_id],
                    |r| r.get(0),
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            if has_snapshot == 0 {
                let src_bal = recompute_account_balance(&tx, source_id)?;
                let tgt_bal = recompute_account_balance(&tx, effective_target_id)?;
                let tgt_anchor_ts = anchors
                    .get(&effective_target_id.to_string())
                    .map_or(i64::MIN, |a| a.anchored_at_ms);
                let max_tx_ts: i64 = tx
                    .query_row(
                        "SELECT COALESCE(MAX(occurred_at), ?3)
                         FROM transactions
                         WHERE account_id IN (?1, ?2) AND is_excluded = 0",
                        params![source_id, effective_target_id, src_anchor.anchored_at_ms],
                        |r| r.get(0),
                    )
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                // Combine both snapshot-less manual balances at the newest included timestamp.
                anchors.insert(
                    effective_target_id.to_string(),
                    ManualBalanceAnchor {
                        balance_minor: tgt_bal + src_bal,
                        anchored_at_ms: src_anchor.anchored_at_ms.max(tgt_anchor_ts).max(max_tx_ts),
                    },
                );
            }
            save_manual_anchors(&tx, &anchors)?;
        }

        tx.execute(
            "UPDATE transactions SET account_id = ?1 WHERE account_id = ?2",
            params![effective_target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.execute(
            "UPDATE subscriptions SET account_id = ?1 WHERE account_id = ?2",
            params![effective_target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.execute(
            "UPDATE goals SET linked_account_id = ?1 WHERE linked_account_id = ?2",
            params![effective_target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.execute(
            "UPDATE accounts SET merged_into_id = ?1 WHERE merged_into_id = ?2",
            params![effective_target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.execute(
            "UPDATE accounts SET merged_into_id = ?1, is_archived = 1 WHERE id = ?2",
            params![effective_target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

        recompute_account_balance(&tx, effective_target_id)?;
        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(())
    })
}

fn ensure_account_exists(conn: &Connection, account_id: i64) -> Result<(), CoreError> {
    let exists: i64 = conn
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM accounts WHERE id = ?1)",
            params![account_id],
            |r| r.get(0),
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
    if exists == 0 {
        return Err(CoreError::NotFound(format!(
            "account {account_id} not found"
        )));
    }
    Ok(())
}

fn follow_merge_chain(conn: &Connection, start_id: i64) -> Result<i64, CoreError> {
    let mut current = start_id;
    let mut visited = HashSet::new();
    loop {
        if !visited.insert(current) {
            return Err(CoreError::Db(format!(
                "account merge cycle detected at id {current}"
            )));
        }
        let next: Option<i64> = conn
            .query_row(
                "SELECT merged_into_id FROM accounts WHERE id = ?1",
                params![current],
                |r| r.get(0),
            )
            .optional()
            .map_err(|e| CoreError::Db(e.to_string()))?
            .flatten();
        match next {
            Some(target_id) => current = target_id,
            None => return Ok(current),
        }
    }
}
