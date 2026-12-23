use std::collections::HashSet;

use rusqlite::{params, Connection, OptionalExtension};

use crate::classify::transfers::parse_transfer_pair_id;
use crate::db::Database;
use crate::error::CoreError;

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
    let normalized_bank = bank_key.trim().to_ascii_uppercase();
    let bank_key = if normalized_bank.is_empty() {
        "UNKNOWN"
    } else {
        normalized_bank.as_str()
    };
    let account_hint = account_hint.map(str::trim).filter(|s| !s.is_empty());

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
        Some(hint) => format!("{bank_key} ({hint})"),
        None => bank_key.to_string(),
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

/// Recomputes an account's balance from its latest non-excluded `balance_after_minor` snapshot
/// plus deltas of subsequent non-excluded transactions lacking a balance snapshot.
pub fn recompute_account_balance(conn: &Connection, account_id: i64) -> Result<i64, CoreError> {
    let existing_balance: i64 = conn
        .query_row(
            "SELECT balance_minor FROM accounts WHERE id = ?1",
            params![account_id],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?
        .ok_or_else(|| CoreError::NotFound(format!("account {account_id} not found")))?;

    let anchor: Option<(i64, i64, i64)> = conn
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

    let Some((anchor_id, anchor_balance, anchor_time)) = anchor else {
        return Ok(existing_balance);
    };

    let mut stmt = conn
        .prepare_cached(
            "SELECT id, direction, amount_minor, transfer_pair_id
             FROM transactions
             WHERE account_id = ?1 AND is_excluded = 0 AND balance_after_minor IS NULL
               AND (occurred_at > ?2 OR (occurred_at = ?2 AND id > ?3))
             ORDER BY occurred_at ASC, id ASC",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let subsequent = stmt
        .query_map(params![account_id, anchor_time, anchor_id], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, i64>(2)?,
                r.get::<_, Option<String>>(3)?,
            ))
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let mut balance = anchor_balance;
    for row in subsequent {
        let (tx_id, direction, amount_minor, transfer_pair_id) =
            row.map_err(|e| CoreError::Db(e.to_string()))?;
        let delta = match direction.as_str() {
            "expense" => -amount_minor,
            "income" => amount_minor,
            "transfer" => match transfer_pair_id.as_deref().and_then(parse_transfer_pair_id) {
                Some((exp_id, _)) if tx_id == exp_id => -amount_minor,
                Some((_, inc_id)) if tx_id == inc_id => amount_minor,
                _ => 0,
            },
            _ => 0,
        };
        balance += delta;
    }

    conn.execute(
        "UPDATE accounts SET balance_minor = ?1, balance_updated_at = ?2 WHERE id = ?3",
        params![balance, anchor_time, account_id],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;

    Ok(balance)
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

        let mut cursor = Some(target_id);
        let mut visited = HashSet::new();
        while let Some(id) = cursor {
            if id == source_id {
                return Err(CoreError::InvalidInput(
                    "cannot merge accounts: operation would create a merge cycle".to_string(),
                ));
            }
            if !visited.insert(id) {
                return Err(CoreError::Db(format!(
                    "account merge cycle detected at id {id}"
                )));
            }
            cursor = tx
                .query_row(
                    "SELECT merged_into_id FROM accounts WHERE id = ?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(|e| CoreError::Db(e.to_string()))?
                .flatten();
        }

        tx.execute(
            "UPDATE transactions SET account_id = ?1 WHERE account_id = ?2",
            params![target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.execute(
            "UPDATE subscriptions SET account_id = ?1 WHERE account_id = ?2",
            params![target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.execute(
            "UPDATE goals SET linked_account_id = ?1 WHERE linked_account_id = ?2",
            params![target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.execute(
            "UPDATE accounts SET merged_into_id = ?1 WHERE merged_into_id = ?2",
            params![target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;
        tx.execute(
            "UPDATE accounts SET merged_into_id = ?1, is_archived = 1 WHERE id = ?2",
            params![target_id, source_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

        recompute_account_balance(&tx, target_id)?;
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
