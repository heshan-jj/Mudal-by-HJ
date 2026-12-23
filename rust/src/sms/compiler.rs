use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};

use crate::db::Database;
use crate::error::CoreError;
use crate::sms::autoguess::{FieldRole, SpanAssignment};
use crate::sms::insert_parsed_transaction;
use crate::sms::template::{compile_template, match_compiled_template, SlotKind, TemplatePart};
use crate::sms::{Direction, SmsTemplate};

/// Result returned after saving a user SMS template and backfilling matching `unparsed_sms` rows.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TemplateSaveResult {
    pub template_id: i64,
    pub backfilled_count: usize,
}

/// Validates user span assignments and compiles them into alternating literal anchors,
/// extraction slots, and wildcards for interior `FieldRole::Ignore` spans.
pub fn compile_template_from_spans(
    body: &str,
    assignments: &[SpanAssignment],
) -> Result<Vec<TemplatePart>, CoreError> {
    let mut sorted: Vec<SpanAssignment> = assignments.to_vec();
    sorted.sort_by_key(|a| (a.start, a.end));

    let mut seen_amount = false;
    let mut seen_merchant = false;
    let mut seen_account = false;
    let mut seen_balance = false;
    let mut seen_date = false;
    let mut prev_end: Option<usize> = None;

    for span in &sorted {
        if span.start >= span.end
            || span.end > body.len()
            || !body.is_char_boundary(span.start)
            || !body.is_char_boundary(span.end)
        {
            return Err(CoreError::InvalidInput(format!(
                "invalid span range {}..{} for body length {}",
                span.start,
                span.end,
                body.len()
            )));
        }

        if let Some(end) = prev_end {
            if span.start < end {
                return Err(CoreError::InvalidInput(
                    "span assignments must not overlap".to_string(),
                ));
            }
        }
        prev_end = Some(span.end);

        let seen = match span.role {
            FieldRole::Amount => &mut seen_amount,
            FieldRole::Merchant => &mut seen_merchant,
            FieldRole::Account => &mut seen_account,
            FieldRole::Balance => &mut seen_balance,
            FieldRole::Date => &mut seen_date,
            FieldRole::Ignore => continue,
        };
        if *seen {
            return Err(CoreError::InvalidInput(format!(
                "duplicate assignment for role {:?}",
                span.role
            )));
        }
        *seen = true;
    }

    if !seen_amount {
        return Err(CoreError::InvalidInput(
            "template must include an Amount span".to_string(),
        ));
    }

    let mut parts: Vec<TemplatePart> = Vec::new();
    let mut cursor = 0usize;
    let mut has_slot = false;

    for span in &sorted {
        let gap = &body[cursor..span.start];
        if !has_slot && matches!(span.role, FieldRole::Ignore) {
            // Skip leading ignored spans (and any empty prefix) rather than emitting a leading wildcard.
            if !gap.trim().is_empty() {
                push_literal(&mut parts, gap.trim_start());
                push_wildcard(&mut parts);
            }
            cursor = span.end;
            continue;
        }

        if !gap.is_empty() {
            let lit = if parts.is_empty() {
                gap.trim_start()
            } else {
                gap
            };
            if !lit.is_empty() {
                push_literal(&mut parts, lit);
            }
        }

        match span.role {
            FieldRole::Amount => {
                parts.push(TemplatePart::Slot(SlotKind::Amount));
                has_slot = true;
            }
            FieldRole::Merchant => {
                parts.push(TemplatePart::Slot(SlotKind::Merchant));
                has_slot = true;
            }
            FieldRole::Account => {
                parts.push(TemplatePart::Slot(SlotKind::Account));
                has_slot = true;
            }
            FieldRole::Balance => {
                parts.push(TemplatePart::Slot(SlotKind::Balance));
                has_slot = true;
            }
            FieldRole::Date => {
                parts.push(TemplatePart::Slot(SlotKind::Date));
                has_slot = true;
            }
            FieldRole::Ignore => push_wildcard(&mut parts),
        }

        cursor = span.end;
    }

    let tail = body[cursor..].trim_end();
    if !tail.is_empty() {
        push_literal(&mut parts, tail);
    }

    Ok(parts)
}

/// Counts pending `unparsed_sms` rows matched by the candidate template without mutating the DB.
pub fn preview_template_matches(
    db: &Database,
    sender: &str,
    body: &str,
    direction: Direction,
    assignments: &[SpanAssignment],
    regex_override: Option<&str>,
) -> Result<usize, CoreError> {
    let tpl = build_candidate_template(0, "", sender, body, direction, assignments, regex_override)?;
    let regex = compile_template(&tpl)?;

    db.with_conn(|conn| {
        let mut stmt = conn
            .prepare(
                "SELECT sender, body, received_at FROM unparsed_sms WHERE status = 'pending'",
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let rows = stmt
            .query_map([], |r| {
                Ok((
                    r.get::<_, String>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, i64>(2)?,
                ))
            })
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let mut count = 0usize;
        for row in rows {
            let (row_sender, row_body, received_at) =
                row.map_err(|e| CoreError::Db(e.to_string()))?;
            if match_compiled_template(&tpl, &regex, &row_sender, &row_body, received_at).is_some()
            {
                count += 1;
            }
        }
        Ok(count)
    })
}

/// Saves a user template (`is_builtin = 0`, `is_enabled = 1`, `priority = 100`) and backfills
/// all matching `unparsed_sms` rows in a single transaction.
pub fn save_template_and_backfill(
    db: &Database,
    name: &str,
    sender_pattern: &str,
    sample_body: &str,
    direction: Direction,
    assignments: &[SpanAssignment],
    regex_override: Option<&str>,
) -> Result<TemplateSaveResult, CoreError> {
    let name = name.trim();
    let sender_pattern = sender_pattern.trim();
    if name.is_empty() {
        return Err(CoreError::InvalidInput(
            "template name must not be empty".to_string(),
        ));
    }
    if sender_pattern.is_empty() {
        return Err(CoreError::InvalidInput(
            "sender pattern must not be empty".to_string(),
        ));
    }

    let mut tpl = build_candidate_template(
        0,
        name,
        sender_pattern,
        sample_body,
        direction,
        assignments,
        regex_override,
    )?;
    let regex = compile_template(&tpl)?;
    let created_at = chrono::Utc::now().timestamp_millis();

    let result = db.with_conn(|conn| {
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;

        tx.execute(
            "INSERT INTO sms_templates
                (sender_pattern, name, direction, anchors_json, regex_override,
                 priority, is_builtin, is_enabled, sample_body, created_at)
             VALUES (?1, ?2, ?3, ?4, ?5, 100, 0, 1, ?6, ?7)",
            params![
                tpl.sender_pattern,
                tpl.name,
                tpl.direction.as_str(),
                tpl.anchors_json,
                tpl.regex_override.as_deref(),
                tpl.sample_body,
                created_at,
            ],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

        let template_id = tx.last_insert_rowid();
        tpl.id = template_id;

        let pending = load_pending_unparsed(&tx)?;
        let mut backfilled_count = 0usize;

        for (row_id, row_sender, row_body, received_at, sms_hash) in pending {
            let Some(parsed) =
                match_compiled_template(&tpl, &regex, &row_sender, &row_body, received_at)
            else {
                continue;
            };

            let exists: i64 = tx
                .query_row(
                    "SELECT EXISTS(SELECT 1 FROM transactions WHERE sms_hash = ?1)",
                    params![sms_hash],
                    |r| r.get(0),
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;

            if exists == 0 {
                insert_parsed_transaction(&tx, &parsed, &row_sender, &row_body, &sms_hash)?;
                backfilled_count += 1;
            }

            tx.execute(
                "UPDATE unparsed_sms SET status = 'parsed' WHERE id = ?1",
                params![row_id],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
        }

        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;

        Ok(TemplateSaveResult {
            template_id,
            backfilled_count,
        })
    })?;

    if result.backfilled_count > 0 {
        crate::classify::transfers::detect_transfer_pairs(db)?;
    }

    Ok(result)
}

fn build_candidate_template(
    id: i64,
    name: &str,
    sender_pattern: &str,
    sample_body: &str,
    direction: Direction,
    assignments: &[SpanAssignment],
    regex_override: Option<&str>,
) -> Result<SmsTemplate, CoreError> {
    let normalized_override = regex_override
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_string);

    let anchors_json = if normalized_override.is_some() && assignments.is_empty() {
        "[]".to_string()
    } else {
        let parts = compile_template_from_spans(sample_body, assignments)?;
        serde_json::to_string(&parts).map_err(|e| CoreError::Parse(e.to_string()))?
    };

    Ok(SmsTemplate {
        id,
        sender_pattern: sender_pattern.to_string(),
        name: name.to_string(),
        direction,
        anchors_json,
        regex_override: normalized_override,
        priority: 100,
        is_builtin: false,
        is_enabled: true,
        sample_body: sample_body.to_string(),
    })
}

fn load_pending_unparsed(
    conn: &Connection,
) -> Result<Vec<(i64, String, String, i64, String)>, CoreError> {
    let mut stmt = conn
        .prepare(
            "SELECT id, sender, body, received_at, sms_hash
             FROM unparsed_sms
             WHERE status = 'pending'
             ORDER BY id ASC",
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

    let rows = stmt
        .query_map([], |r| {
            Ok((
                r.get::<_, i64>(0)?,
                r.get::<_, String>(1)?,
                r.get::<_, String>(2)?,
                r.get::<_, i64>(3)?,
                r.get::<_, String>(4)?,
            ))
        })
        .map_err(|e| CoreError::Db(e.to_string()))?;

    rows.collect::<Result<Vec<_>, _>>()
        .map_err(|e| CoreError::Db(e.to_string()))
}

fn push_literal(parts: &mut Vec<TemplatePart>, text: &str) {
    if let Some(TemplatePart::Literal(existing)) = parts.last_mut() {
        existing.push_str(text);
    } else {
        parts.push(TemplatePart::Literal(text.to_string()));
    }
}

fn push_wildcard(parts: &mut Vec<TemplatePart>) {
    if !matches!(parts.last(), Some(TemplatePart::Wildcard)) {
        parts.push(TemplatePart::Wildcard);
    }
}
