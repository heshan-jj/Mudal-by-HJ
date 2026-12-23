use std::str::FromStr;

use rusqlite::{params, Connection, OptionalExtension};

use crate::db::Database;
use crate::error::CoreError;
use crate::sms::builtins::seed_builtin_templates;
use crate::sms::filter::{compute_sms_hash, is_candidate_bank_sms};
use crate::sms::template::{compile_template, match_compiled_template};
use crate::sms::{Direction, IngestReport, ParsedSms, RawSms, SmsTemplate};

/// Ingests a batch of raw SMS messages: seeds built-in templates, deduplicates against
/// existing `transactions` and `unparsed_sms`, drops non-transaction noise, parses matches
/// using enabled templates (user templates first, highest priority/newest first), and queues
/// unmatched bank candidates in `unparsed_sms`.
pub fn ingest_sms_batch(db: &Database, batch: &[RawSms]) -> Result<IngestReport, CoreError> {
    db.with_conn(|conn| {
        seed_builtin_templates(conn)?;
        let ignored_senders = load_ignored_senders(conn)?;
        let compiled_templates = load_enabled_templates(conn)?;

        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let mut report = IngestReport::default();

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
                    insert_parsed_transaction(&tx, &parsed_sms, &sms.sender, &sms.body, &sms_hash)?;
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
        Ok(report)
    })
}

/// Inserts a parsed SMS transaction, creating or updating a matching default bank account.
pub(crate) fn insert_parsed_transaction(
    conn: &Connection,
    parsed: &ParsedSms,
    sender: &str,
    raw_body: &str,
    sms_hash: &str,
) -> Result<i64, CoreError> {
    let _ = raw_body;
    let normalized = sender.trim().to_ascii_uppercase();
    let bank_key = if normalized.is_empty() {
        "UNKNOWN"
    } else {
        normalized.as_str()
    };

    let account_id = ensure_default_account(
        conn,
        bank_key,
        parsed.account_hint.as_deref(),
        parsed.balance_after_minor,
        parsed.occurred_at_ms,
    )?;

    let merchant = parsed
        .merchant_raw
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .unwrap_or(bank_key);

    conn.execute(
        "INSERT INTO transactions
            (account_id, direction, amount_minor, merchant, raw_merchant, category_id,
             labels_json, balance_after_minor, occurred_at, source, sms_hash, template_id)
         VALUES (?1, ?2, ?3, ?4, ?5, NULL, '[]', ?6, ?7, 'sms', ?8, ?9)",
        params![
            account_id,
            parsed.direction.as_str(),
            parsed.amount_minor,
            merchant,
            parsed.merchant_raw.as_deref(),
            parsed.balance_after_minor,
            parsed.occurred_at_ms,
            sms_hash,
            parsed.template_id,
        ],
    )
    .map_err(|e| CoreError::Db(e.to_string()))?;

    Ok(conn.last_insert_rowid())
}

// shortcut: simple bank_key + account_hint lookup until Task 5 adds classify/accounts.rs.
fn ensure_default_account(
    conn: &Connection,
    bank_key: &str,
    account_hint: Option<&str>,
    balance_after_minor: Option<i64>,
    occurred_at_ms: i64,
) -> Result<i64, CoreError> {
    let existing: Option<(i64, Option<i64>)> = conn
        .query_row(
            "SELECT id, balance_updated_at FROM accounts
             WHERE bank_key = ?1 AND account_hint IS ?2 AND is_archived = 0
             LIMIT 1",
            params![bank_key, account_hint],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )
        .optional()
        .map_err(|e| CoreError::Db(e.to_string()))?;

    if let Some((account_id, updated_at)) = existing {
        if let Some(balance_minor) = balance_after_minor {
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
