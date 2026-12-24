use std::str::FromStr;

use rusqlite::{params, Connection, OptionalExtension};

use crate::classify::{
    classify_transaction_with_meta, detect_transfer_pairs, normalize_merchant,
    recompute_account_balance, resolve_or_create_account,
};
use crate::db::Database;
use crate::error::CoreError;
use crate::sms::builtins::seed_builtin_templates;
use crate::sms::filter::{compute_sms_hash, is_candidate_bank_sms};
use crate::sms::template::{compile_template, match_compiled_template};
use crate::sms::{
    Direction, IngestBatchDetail, IngestReport, InsertedTxInfo, ParsedSms, RawSms, SmsTemplate,
};

/// Ingests a batch of raw SMS messages: seeds built-in templates, deduplicates against
/// existing `transactions` and `unparsed_sms`, drops non-transaction noise, parses matches
/// using enabled templates (user templates first, highest priority/newest first), and queues
/// unmatched bank candidates in `unparsed_sms`.
pub fn ingest_sms_batch(db: &Database, batch: &[RawSms]) -> Result<IngestReport, CoreError> {
    Ok(ingest_sms_batch_detailed(db, batch)?.report)
}

/// Same as [`ingest_sms_batch`], also returning the inserted transaction IDs and SMS receipt timestamps.
pub fn ingest_sms_batch_detailed(
    db: &Database,
    batch: &[RawSms],
) -> Result<IngestBatchDetail, CoreError> {
    let detail = db.with_conn(|conn| {
        seed_builtin_templates(conn)?;
        let ignored_senders = load_ignored_senders(conn)?;
        let compiled_templates = load_enabled_templates(conn)?;

        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let mut report = IngestReport::default();
        let mut inserted = Vec::new();

        // Re-evaluate previously pending unparsed SMS against newly added/updated templates and filters.
        let pending_rows: Vec<(i64, String, String, i64, String)> = {
            let mut stmt = tx
                .prepare(
                    "SELECT id, sender, body, received_at, sms_hash
                     FROM unparsed_sms
                     WHERE status = 'pending'
                     ORDER BY received_at ASC, id ASC",
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            let rows = stmt
                .query_map([], |r| {
                    Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?, r.get(4)?))
                })
                .map_err(|e| CoreError::Db(e.to_string()))?;
            let mut out = Vec::new();
            for row in rows {
                out.push(row.map_err(|e| CoreError::Db(e.to_string()))?);
            }
            out
        };

        for (unparsed_id, sender, body, received_at, sms_hash) in pending_rows {
            if !is_candidate_bank_sms(&sender, &body, &ignored_senders) {
                tx.execute(
                    "UPDATE unparsed_sms SET status = 'ignored' WHERE id = ?1",
                    params![unparsed_id],
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
                continue;
            }
            if let Some(parsed_sms) = compiled_templates.iter().find_map(|(tpl, regex)| {
                match_compiled_template(tpl, regex, &sender, &body, received_at)
            }) {
                let already_tx: bool = tx
                    .query_row(
                        "SELECT 1 FROM transactions WHERE sms_hash = ?1 LIMIT 1",
                        params![sms_hash],
                        |_| Ok(()),
                    )
                    .optional()
                    .map_err(|e| CoreError::Db(e.to_string()))?
                    .is_some();
                if !already_tx {
                    let tx_id = insert_parsed_transaction(&tx, &parsed_sms, &sender, &body, &sms_hash)?;
                    inserted.push(InsertedTxInfo {
                        id: tx_id,
                        received_at_ms: received_at,
                    });
                    report.parsed += 1;
                }
                tx.execute(
                    "UPDATE unparsed_sms SET status = 'parsed' WHERE id = ?1",
                    params![unparsed_id],
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            }
        }

        for sms in batch {
            let sms_hash = compute_sms_hash(&sms.sender, &sms.body, sms.received_at_ms);
            if hash_exists(&tx, &sms_hash)? {
                report.duplicates += 1;
                continue;
            }

            if !is_candidate_bank_sms(&sms.sender, &sms.body, &ignored_senders) {
                report.ignored += 1;
                continue;
            }

            let parsed = compiled_templates.iter().find_map(|(tpl, regex)| {
                match_compiled_template(tpl, regex, &sms.sender, &sms.body, sms.received_at_ms)
            });

            match parsed {
                Some(parsed_sms) => {
                    let tx_id = insert_parsed_transaction(&tx, &parsed_sms, &sms.sender, &sms.body, &sms_hash)?;
                    inserted.push(InsertedTxInfo {
                        id: tx_id,
                        received_at_ms: sms.received_at_ms,
                    });
                    report.parsed += 1;
                }
                None => {
                    tx.execute(
                        "INSERT INTO unparsed_sms (sender, body, received_at, sms_hash, status)
                         VALUES (?1, ?2, ?3, ?4, 'pending')",
                        params![sms.sender, sms.body, sms.received_at_ms, sms_hash],
                    )
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                    report.queued_unparsed += 1;
                }
            }
        }

        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(IngestBatchDetail { report, inserted })
    })?;

    if detail.report.parsed > 0 {
        detect_transfer_pairs(db)?;
    }

    Ok(detail)
}

/// Inserts a parsed SMS transaction after resolving its account, normalizing the merchant,
/// and running rule/habit/dictionary classification.
pub(crate) fn insert_parsed_transaction(
    conn: &Connection,
    parsed: &ParsedSms,
    sender: &str,
    raw_body: &str,
    sms_hash: &str,
) -> Result<i64, CoreError> {
    let normalized = sender.trim().to_ascii_uppercase();
    let bank_key = if normalized.is_empty() {
        "UNKNOWN"
    } else {
        normalized.as_str()
    };

    let account_id = resolve_or_create_account(
        conn,
        bank_key,
        parsed.account_hint.as_deref(),
        parsed.balance_after_minor,
        parsed.occurred_at_ms,
    )?;

    let merchant_norm = parsed
        .merchant_raw
        .as_deref()
        .map(normalize_merchant)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| bank_key.to_string());

    let classification = classify_transaction_with_meta(
        conn,
        &merchant_norm,
        parsed.merchant_raw.as_deref(),
        Some(raw_body),
        Some(sender),
        parsed.amount_minor,
        parsed.direction,
    )?;
    let labels_json = serde_json::to_string(&classification.labels)
        .map_err(|e| CoreError::Parse(format!("failed to serialize labels: {e}")))?;

    conn.execute(
        "INSERT INTO transactions
            (account_id, direction, amount_minor, merchant, raw_merchant, category_id,
             category_source, subscription_id, labels_json, balance_after_minor, occurred_at,
             source, sms_hash, template_id)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, 'sms', ?12, ?13)",
        params![
            account_id,
            parsed.direction.as_str(),
            parsed.amount_minor,
            classification.merchant,
            parsed.merchant_raw.as_deref(),
            classification.category_id,
            classification.category_source,
            classification.subscription_id,
            labels_json,
            parsed.balance_after_minor,
            parsed.occurred_at_ms,
            sms_hash,
            parsed.template_id,
        ],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;

    let tx_id = conn.last_insert_rowid();
    // Keep account balance consistent with no-balance SMS, manual anchors, and out-of-order alerts.
    recompute_account_balance(conn, account_id)?;
    Ok(tx_id)
}

fn load_ignored_senders(conn: &Connection) -> Result<Vec<String>, CoreError> {
    let raw: Option<String> = conn
        .query_row(
            "SELECT value_json FROM settings WHERE key = 'ignored_senders'",
            [],
            |r| r.get(0),
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?;

    match raw {
        Some(json) => serde_json::from_str(&json)
            .map_err(|e| CoreError::Parse(format!("invalid ignored_senders setting: {e}"))),
        None => Ok(Vec::new()),
    }
}

fn load_enabled_templates(
    conn: &Connection,
) -> Result<Vec<(SmsTemplate, regex::Regex)>, CoreError> {
    let mut stmt = conn
        .prepare(
            "SELECT id, sender_pattern, name, direction, anchors_json, regex_override,
                    priority, is_builtin, is_enabled, COALESCE(sample_body, '')
             FROM sms_templates
             WHERE is_enabled = 1
             ORDER BY is_builtin ASC, priority DESC, id DESC",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let rows = stmt
        .query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, String>(3)?,
                r.get::<_, String>(4)?,
                r.get::<_, Option<String>>(5)?,
                r.get::<_, i32>(6)?,
                r.get::<_, i64>(7)? != 0,
                r.get::<_, i64>(8)? != 0,
                r.get::<_, String>(9)?,
            ))
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let mut templates = Vec::new();
    for row in rows {
        let (
            id,
            sender_pattern,
            name,
            direction_str,
            anchors_json,
            regex_override,
            priority,
            is_builtin,
            is_enabled,
            sample_body,
        ) = row.map_err(|e| CoreError::Db(e.to_string()))?;

        let tpl = SmsTemplate {
            id,
            sender_pattern,
            name,
            direction: Direction::from_str(&direction_str)?,
            anchors_json,
            regex_override,
            priority,
            is_builtin,
            is_enabled,
            sample_body,
        };
        if let Ok(regex) = compile_template(&tpl) {
            templates.push((tpl, regex));
        }
    }

    Ok(templates)
}

fn hash_exists(conn: &Connection, sms_hash: &str) -> Result<bool, CoreError> {
    conn.query_row(
        "SELECT EXISTS(SELECT 1 FROM transactions WHERE sms_hash = ?1)
             OR EXISTS(SELECT 1 FROM unparsed_sms WHERE sms_hash = ?1)",
        params![sms_hash],
        |r| r.get::<_, i64>(0),
    )
    .map(|flag| flag != 0)
    .map_err(|e| CoreError::Db(e.to_string()))
}
