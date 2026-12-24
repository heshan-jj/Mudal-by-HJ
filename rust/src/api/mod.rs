use std::collections::HashMap;
use std::str::FromStr;
use std::sync::Mutex;

use chrono::{DateTime, Datelike, FixedOffset, NaiveDate, TimeZone};
use rusqlite::{params, OptionalExtension};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::classify;
use crate::db::{self, Database, LedgerFilter, LedgerRow};
use crate::error::CoreError;
use crate::export;
use crate::plan;
use crate::sms::{self, Direction, FieldRole, RawSms, SpanAssignment};
use crate::subs::{self, Cadence};

const SLST_OFFSET_SECS: i32 = 5 * 3600 + 30 * 60;

struct ActiveDb {
    path: String,
    key_hash: [u8; 32],
    database: Database,
}

static DB: Mutex<Option<ActiveDb>> = Mutex::new(None);

// ---------------------------------------------------------------------------
// DTOs
// ---------------------------------------------------------------------------

pub struct RawSmsDto {
    pub sender: String,
    pub body: String,
    pub received_at_ms: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct IngestReportDto {
    pub parsed: u32,
    pub queued_unparsed: u32,
    pub ignored: u32,
    pub duplicates: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct GoalSnapshotDto {
    pub name: String,
    pub current_minor: i64,
    pub target_minor: i64,
    pub percent: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct WidgetSnapshotDto {
    pub today_spent_minor: i64,
    pub today_date_slst: String,
    pub goals: Vec<GoalSnapshotDto>,
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NotificationTxDto {
    pub id: i64,
    pub direction: String,
    pub amount_minor: i64,
    pub category_name: String,
}

#[flutter_rust_bridge::frb(ignore)]
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NotificationBatchResult {
    pub skipped_not_onboarded: bool,
    pub notifications_enabled: bool,
    pub report: IngestReportDto,
    pub transactions: Vec<NotificationTxDto>,
    pub widget_snapshot: WidgetSnapshotDto,
}

pub struct UnparsedSmsDto {
    pub id: i64,
    pub sender: String,
    pub body: String,
    pub received_at_ms: i64,
    pub status: String,
}

pub struct TokenSpanDto {
    pub index: u32,
    pub start: u32,
    pub end: u32,
    pub text: String,
}

#[derive(Debug, Clone)]
pub struct SpanAssignmentDto {
    pub start: u32,
    pub end: u32,
    pub role: String,
}

pub struct AutoGuessDto {
    pub sender: String,
    pub body: String,
    pub tokens: Vec<TokenSpanDto>,
    pub direction: String,
    pub assignments: Vec<SpanAssignmentDto>,
    pub match_count: u32,
}

pub struct TemplateSaveResultDto {
    pub template_id: i64,
    pub backfilled_count: u32,
}

pub struct SmsTemplateDto {
    pub id: i64,
    pub sender_pattern: String,
    pub name: String,
    pub direction: String,
    pub anchors_json: String,
    pub regex_override: Option<String>,
    pub priority: i32,
    pub is_builtin: bool,
    pub is_enabled: bool,
    pub sample_body: String,
}

pub struct AccountDto {
    pub id: i64,
    pub bank_key: String,
    pub name: String,
    pub account_hint: Option<String>,
    pub account_type: String,
    pub balance_minor: i64,
    pub balance_updated_at_ms: Option<i64>,
    pub color_hex: Option<String>,
    pub is_archived: bool,
    pub merged_into_id: Option<i64>,
}

pub struct AccountUpsertDto {
    pub id: Option<i64>,
    pub bank_key: String,
    pub name: String,
    pub account_hint: Option<String>,
    pub account_type: String,
    pub balance_minor: i64,
    pub color_hex: Option<String>,
    pub is_archived: bool,
}

pub struct HomeSummaryDto {
    pub net_balance_minor: i64,
    pub month_spent_minor: i64,
    pub month_income_minor: i64,
    pub month_budget_limit_minor: Option<i64>,
    pub pending_unparsed_count: u32,
    pub accounts: Vec<AccountDto>,
    pub recent_transactions: Vec<LedgerRowDto>,
}

pub struct LedgerFilterDto {
    pub account_id: Option<i64>,
    pub category_id: Option<i64>,
    pub direction: Option<String>,
    pub search: Option<String>,
    pub from_ms: Option<i64>,
    pub to_ms: Option<i64>,
    pub uncategorized_only: bool,
    pub limit: Option<u32>,
    pub offset: Option<u32>,
}

pub struct LedgerRowDto {
    pub id: i64,
    pub account_id: i64,
    pub account_name: String,
    pub direction: String,
    pub amount_minor: i64,
    pub merchant: String,
    pub raw_merchant: Option<String>,
    pub category_id: Option<i64>,
    pub category_name: String,
    pub labels: Vec<String>,
    pub balance_after_minor: Option<i64>,
    pub occurred_at_ms: i64,
    pub source: String,
    pub transfer_pair_id: Option<String>,
    pub subscription_id: Option<i64>,
    pub notes: Option<String>,
    pub is_excluded: bool,
}

pub struct ManualTxInputDto {
    pub id: Option<i64>,
    pub account_id: i64,
    pub direction: String,
    pub amount_minor: i64,
    pub merchant: String,
    pub category_id: Option<i64>,
    pub labels: Vec<String>,
    pub occurred_at_ms: i64,
    pub notes: Option<String>,
    pub is_excluded: bool,
}

pub struct TxUpdateDto {
    pub id: i64,
    pub account_id: i64,
    pub direction: String,
    pub amount_minor: i64,
    pub merchant: String,
    pub category_id: Option<i64>,
    pub labels: Vec<String>,
    pub occurred_at_ms: i64,
    pub notes: Option<String>,
    pub is_excluded: bool,
    pub save_merchant_rule: bool,
}

#[derive(Debug, Clone)]
pub struct TxUpdateResultDto {
    pub updated_count: u32,
    pub blocked_by_rule_name: Option<String>,
}

#[derive(Debug, Clone)]
pub struct ApplyRuleResultDto {
    pub updated_count: u32,
    pub blocked_by_rule_name: Option<String>,
}

pub struct CategoryDto {
    pub id: i64,
    pub name: String,
    pub icon_key: Option<String>,
    pub color_hex: Option<String>,
    pub is_income: bool,
    pub is_system: bool,
}

pub struct RuleDto {
    pub id: i64,
    pub name: String,
    pub match_field: String,
    pub match_pattern: String,
    pub direction_filter: Option<String>,
    pub min_amount_minor: Option<i64>,
    pub max_amount_minor: Option<i64>,
    pub set_category_id: Option<i64>,
    pub set_merchant: Option<String>,
    pub add_labels: Vec<String>,
    pub priority: i32,
    pub is_enabled: bool,
}

pub struct RuleUpsertDto {
    pub id: Option<i64>,
    pub name: String,
    pub match_field: String,
    pub match_pattern: String,
    pub direction_filter: Option<String>,
    pub min_amount_minor: Option<i64>,
    pub max_amount_minor: Option<i64>,
    pub set_category_id: Option<i64>,
    pub set_merchant: Option<String>,
    pub add_labels: Vec<String>,
    pub priority: i32,
    pub is_enabled: bool,
}

pub struct SubscriptionDto {
    pub id: i64,
    pub merchant_key: String,
    pub display_name: String,
    pub amount_minor: i64,
    pub cadence: String,
    pub monthly_equivalent_minor: i64,
    pub next_due_at_ms: Option<i64>,
    pub account_id: Option<i64>,
    pub category_id: Option<i64>,
    pub status: String,
    pub last_paid_at_ms: Option<i64>,
}

pub struct SubscriptionUpsertDto {
    pub id: Option<i64>,
    pub merchant_key: String,
    pub display_name: String,
    pub amount_minor: i64,
    pub cadence: String,
    pub next_due_at_ms: Option<i64>,
    pub account_id: Option<i64>,
    pub category_id: Option<i64>,
    pub status: String,
    pub last_paid_at_ms: Option<i64>,
}

pub struct BudgetProgressDto {
    pub budget_id: i64,
    pub name: String,
    pub period: String,
    pub limit_minor: i64,
    pub spent_minor: i64,
    pub remaining_minor: i64,
    pub pace_ratio: f64,
    pub is_over: bool,
    pub category_ids: Vec<i64>,
    pub account_ids: Vec<i64>,
    pub start_at_ms: Option<i64>,
    pub end_at_ms: Option<i64>,
    pub is_enabled: bool,
}

pub struct BudgetUpsertDto {
    pub id: Option<i64>,
    pub name: String,
    pub period: String,
    pub limit_minor: i64,
    pub category_ids: Vec<i64>,
    pub account_ids: Vec<i64>,
    pub start_at_ms: Option<i64>,
    pub end_at_ms: Option<i64>,
    pub is_enabled: bool,
}

pub struct GoalProgressDto {
    pub goal_id: i64,
    pub name: String,
    pub target_minor: i64,
    pub current_minor: i64,
    pub percent: f64,
    pub required_monthly_minor: Option<i64>,
    pub is_completed: bool,
    pub target_date_ms: Option<i64>,
    pub linked_account_id: Option<i64>,
    pub icon_key: Option<String>,
    pub color_hex: Option<String>,
}

pub struct GoalUpsertDto {
    pub id: Option<i64>,
    pub name: String,
    pub target_minor: i64,
    pub current_minor: i64,
    pub target_date_ms: Option<i64>,
    pub linked_account_id: Option<i64>,
    pub icon_key: Option<String>,
    pub color_hex: Option<String>,
    pub is_completed: bool,
}

pub struct SettingEntryDto {
    pub key: String,
    pub value_json: String,
}

// ---------------------------------------------------------------------------
// Lifecycle
// ---------------------------------------------------------------------------

pub fn ping() -> String {
    "moneyyyy_core ok".to_string()
}

pub fn init_db(db_path: String, key: Vec<u8>) -> Result<(), String> {
    let mut guard = DB
        .lock()
        .map_err(|_| "database mutex poisoned".to_string())?;
    ensure_db_open(&mut guard, &db_path, &key).map_err(|e| e.to_string())
}

fn ensure_db_open<'a>(
    guard: &'a mut Option<ActiveDb>,
    db_path: &str,
    key: &[u8],
) -> Result<(), CoreError> {
    let key_hash = hash_key(key);
    if let Some(active) = guard.as_ref() {
        if active.path == db_path && active.key_hash == key_hash {
            return Ok(());
        }
        if active.key_hash != key_hash {
            return Err(CoreError::Crypto(
                "invalid database key for already-initialized database".to_string(),
            ));
        }
        return Err(CoreError::InvalidInput(
            "database is already initialized with a different path".to_string(),
        ));
    }
    let database = db::open_encrypted(db_path, key)?;
    database.with_conn(sms::seed_builtin_templates)?;
    *guard = Some(ActiveDb {
        path: db_path.to_string(),
        key_hash,
        database,
    });
    Ok(())
}

pub fn close_db() -> Result<(), String> {
    let mut guard = DB
        .lock()
        .map_err(|_| "database mutex poisoned".to_string())?;
    *guard = None;
    Ok(())
}

// ---------------------------------------------------------------------------
// SMS ingestion & unparsed queue
// ---------------------------------------------------------------------------

pub fn ingest_sms_batch(batch: Vec<RawSmsDto>) -> Result<IngestReportDto, String> {
    let raw: Vec<RawSms> = batch
        .into_iter()
        .map(|s| RawSms {
            sender: s.sender,
            body: s.body,
            received_at_ms: s.received_at_ms,
        })
        .collect();

    with_db(|database| {
        let report = sms::ingest_sms_batch(database, &raw)?;
        if report.parsed > 0 {
            subs::detect_subscription_candidates(database)?;
        }
        Ok(IngestReportDto {
            parsed: to_u32(report.parsed),
            queued_unparsed: to_u32(report.queued_unparsed),
            ignored: to_u32(report.ignored),
            duplicates: to_u32(report.duplicates),
        })
    })
}

const NOTIFICATION_RECENCY_WINDOW_MS: i64 = 10 * 60 * 1000;
const NOTIFICATION_FUTURE_SKEW_MS: i64 = 60 * 1000;

/// Ingests an SMS batch for background Android JNI processing: skips without mutating DB if
/// onboarding is incomplete, filters notification candidates to recent SMS (last 10 minutes),
/// and returns both qualifying notification transactions and a fresh widget snapshot.
#[flutter_rust_bridge::frb(ignore)]
pub fn ingest_sms_for_notification(
    db_path: &str,
    key: &[u8],
    batch: &[RawSms],
    now_ms: i64,
) -> Result<NotificationBatchResult, CoreError> {
    let mut guard = DB
        .lock()
        .map_err(|_| CoreError::Db("database mutex poisoned".to_string()))?;
    ensure_db_open(&mut guard, db_path, key)?;
    let database = &guard.as_ref().expect("db initialized").database;

    let (onboarding_done, notifications_enabled) = database.with_conn(|conn| {
        Ok((
            read_bool_setting(conn, "onboarding_done", false)?,
            read_bool_setting(conn, "notifications_enabled", false)?,
        ))
    })?;

    if !onboarding_done {
        let (_, _, slst_date) = slst_day_bounds(now_ms)?;
        return Ok(NotificationBatchResult {
            skipped_not_onboarded: true,
            notifications_enabled: false,
            report: IngestReportDto {
                parsed: 0,
                queued_unparsed: 0,
                ignored: 0,
                duplicates: 0,
            },
            transactions: Vec::new(),
            widget_snapshot: WidgetSnapshotDto {
                today_spent_minor: 0,
                today_date_slst: slst_date,
                goals: Vec::new(),
            },
        });
    }

    let detail = sms::ingest_sms_batch_detailed(database, batch)?;
    if detail.report.parsed > 0 {
        subs::detect_subscription_candidates(database)?;
    }

    let recent_ids: Vec<i64> = detail
        .inserted
        .iter()
        .filter(|item| {
            now_ms.saturating_sub(item.received_at_ms) <= NOTIFICATION_RECENCY_WINDOW_MS
                && item.received_at_ms <= now_ms.saturating_add(NOTIFICATION_FUTURE_SKEW_MS)
        })
        .map(|item| item.id)
        .collect();

    let transactions = if recent_ids.is_empty() {
        Vec::new()
    } else {
        database.with_conn(|conn| {
            let mut out = Vec::with_capacity(recent_ids.len());
            let mut stmt = conn
                .prepare(
                    "SELECT t.id, t.direction, t.amount_minor, COALESCE(c.name, 'Uncategorized')
                     FROM transactions t
                     LEFT JOIN categories c ON c.id = t.category_id
                     WHERE t.id = ?1",
                )
                .map_err(db_err)?;
            for tx_id in recent_ids {
                if let Some(row) = stmt
                    .query_row(params![tx_id], |r| {
                        Ok(NotificationTxDto {
                            id: r.get(0)?,
                            direction: r.get(1)?,
                            amount_minor: r.get(2)?,
                            category_name: r.get(3)?,
                        })
                    })
                    .optional()
                    .map_err(db_err)?
                {
                    out.push(row);
                }
            }
            Ok(out)
        })?
    };

    let widget_snapshot = compute_widget_snapshot(database, now_ms)?;

    Ok(NotificationBatchResult {
        skipped_not_onboarded: false,
        notifications_enabled,
        report: IngestReportDto {
            parsed: to_u32(detail.report.parsed),
            queued_unparsed: to_u32(detail.report.queued_unparsed),
            ignored: to_u32(detail.report.ignored),
            duplicates: to_u32(detail.report.duplicates),
        },
        transactions,
        widget_snapshot,
    })
}

/// Runs a JSON-returning JNI entrypoint under `catch_unwind` so Rust panics never abort the app process.
#[flutter_rust_bridge::frb(ignore)]
pub fn run_jni_safe_json<F>(f: F) -> String
where
    F: FnOnce() -> Result<String, CoreError>,
{
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(Ok(json)) => json,
        Ok(Err(err)) => serde_json::json!({ "error": err.to_string() }).to_string(),
        Err(payload) => {
            let msg = if let Some(s) = payload.downcast_ref::<&str>() {
                (*s).to_string()
            } else if let Some(s) = payload.downcast_ref::<String>() {
                s.clone()
            } else {
                "unknown panic".to_string()
            };
            serde_json::json!({ "error": format!("rust panic: {msg}") }).to_string()
        }
    }
}

pub fn get_widget_snapshot(now_ms: i64) -> Result<WidgetSnapshotDto, String> {
    with_db(|database| compute_widget_snapshot(database, now_ms))
}

fn compute_widget_snapshot(database: &Database, now_ms: i64) -> Result<WidgetSnapshotDto, CoreError> {
    let (day_start, day_end, slst_date) = slst_day_bounds(now_ms)?;
    let today_spent_minor: i64 = database.with_conn(|conn| {
        conn.query_row(
            "SELECT COALESCE(SUM(amount_minor), 0)
             FROM transactions
             WHERE direction = 'expense'
               AND is_excluded = 0
               AND occurred_at >= ?1
               AND occurred_at <= ?2",
            params![day_start, day_end],
            |r| r.get(0),
        )
        .map_err(db_err)
    })?;

    let mut goals = plan::compute_goal_progress(database, now_ms)?;
    goals.sort_by(|a, b| {
        a.is_completed
            .cmp(&b.is_completed)
            .then_with(|| b.percent.total_cmp(&a.percent))
    });
    let top_goals = goals
        .into_iter()
        .take(3)
        .map(|g| GoalSnapshotDto {
            name: g.name,
            current_minor: g.current_minor,
            target_minor: g.target_minor,
            percent: g.percent,
        })
        .collect();

    Ok(WidgetSnapshotDto {
        today_spent_minor,
        today_date_slst: slst_date,
        goals: top_goals,
    })
}

fn read_bool_setting(
    conn: &rusqlite::Connection,
    key: &str,
    default: bool,
) -> Result<bool, CoreError> {
    let raw: Option<String> = conn
        .query_row(
            "SELECT value_json FROM settings WHERE key = ?1",
            params![key],
            |r| r.get(0),
        )
        .optional()
        .map_err(db_err)?;
    Ok(raw
        .and_then(|json| serde_json::from_str::<serde_json::Value>(&json).ok())
        .and_then(|v| v.as_bool())
        .unwrap_or(default))
}

pub fn list_pending_unparsed() -> Result<Vec<UnparsedSmsDto>, String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT id, sender, body, received_at, status
                     FROM unparsed_sms
                     WHERE status = 'pending'
                     ORDER BY received_at DESC, id DESC",
                )
                .map_err(db_err)?;
            let rows = stmt
                .query_map([], |r| {
                    Ok(UnparsedSmsDto {
                        id: r.get(0)?,
                        sender: r.get(1)?,
                        body: r.get(2)?,
                        received_at_ms: r.get(3)?,
                        status: r.get(4)?,
                    })
                })
                .map_err(db_err)?;
            rows.collect::<Result<Vec<_>, _>>().map_err(db_err)
        })
    })
}

pub fn ignore_unparsed(id: i64, ignore_sender: bool) -> Result<(), String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let (sender, status): (String, String) = tx
                .query_row(
                    "SELECT sender, status FROM unparsed_sms WHERE id = ?1",
                    params![id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()
                .map_err(db_err)?
                .ok_or_else(|| CoreError::NotFound(format!("unparsed sms {id} not found")))?;
            if status != "pending" {
                return Err(CoreError::InvalidInput(format!(
                    "unparsed sms {id} is not pending (status: {status})"
                )));
            }

            tx.execute(
                "UPDATE unparsed_sms SET status = 'ignored' WHERE id = ?1",
                params![id],
            )
            .map_err(db_err)?;

            if ignore_sender {
                let normalized = sender.trim();
                if !normalized.is_empty() {
                    let raw: Option<String> = tx
                        .query_row(
                            "SELECT value_json FROM settings WHERE key = 'ignored_senders'",
                            [],
                            |r| r.get(0),
                        )
                        .optional()
                        .map_err(db_err)?;
                    let mut senders: Vec<String> = match raw {
                        Some(json) => serde_json::from_str(&json).map_err(|e| {
                            CoreError::Parse(format!("invalid ignored_senders setting: {e}"))
                        })?,
                        None => Vec::new(),
                    };
                    if !senders.iter().any(|s| s.eq_ignore_ascii_case(normalized)) {
                        senders.push(normalized.to_string());
                        let updated_json =
                            serde_json::to_string(&senders).map_err(|e| CoreError::Parse(e.to_string()))?;
                        tx.execute(
                            "INSERT OR REPLACE INTO settings (key, value_json) VALUES ('ignored_senders', ?1)",
                            params![updated_json],
                        )
                        .map_err(db_err)?;
                    }
                }
            }

            tx.commit().map_err(db_err)?;
            Ok(())
        })
    })
}

pub fn auto_guess_sms(sender: String, body: String) -> Result<AutoGuessDto, String> {
    with_db(|database| {
        let guess = sms::auto_guess_sms(database, &sender, &body)?;
        Ok(AutoGuessDto {
            sender: guess.sender,
            body: guess.body,
            tokens: guess
                .tokens
                .into_iter()
                .map(|t| TokenSpanDto {
                    index: to_u32(t.index),
                    start: to_u32(t.start),
                    end: to_u32(t.end),
                    text: t.text,
                })
                .collect(),
            direction: guess.direction.as_str().to_string(),
            assignments: guess
                .assignments
                .into_iter()
                .map(|a| SpanAssignmentDto {
                    start: to_u32(a.start),
                    end: to_u32(a.end),
                    role: field_role_as_str(a.role).to_string(),
                })
                .collect(),
            match_count: to_u32(guess.match_count),
        })
    })
}

pub fn preview_template_matches(
    sender: String,
    body: String,
    direction: String,
    assignments: Vec<SpanAssignmentDto>,
    regex_override: Option<String>,
) -> Result<u32, String> {
    let dir = Direction::from_str(&direction).map_err(|e| e.to_string())?;
    let spans = parse_span_assignments(&assignments).map_err(|e| e.to_string())?;
    let override_opt = normalize_opt(regex_override.as_deref());
    with_db(|database| {
        let count = sms::preview_template_matches(
            database,
            &sender,
            &body,
            dir,
            &spans,
            override_opt,
        )?;
        Ok(to_u32(count))
    })
}

pub fn save_template_and_backfill(
    name: String,
    sender_pattern: String,
    sample_body: String,
    direction: String,
    assignments: Vec<SpanAssignmentDto>,
    regex_override: Option<String>,
) -> Result<TemplateSaveResultDto, String> {
    let dir = Direction::from_str(&direction).map_err(|e| e.to_string())?;
    let spans = parse_span_assignments(&assignments).map_err(|e| e.to_string())?;
    let override_opt = normalize_opt(regex_override.as_deref());
    with_db(|database| {
        let res = sms::save_template_and_backfill(
            database,
            &name,
            &sender_pattern,
            &sample_body,
            dir,
            &spans,
            override_opt,
        )?;
        if res.backfilled_count > 0 {
            subs::detect_subscription_candidates(database)?;
        }
        Ok(TemplateSaveResultDto {
            template_id: res.template_id,
            backfilled_count: to_u32(res.backfilled_count),
        })
    })
}

pub fn list_templates() -> Result<Vec<SmsTemplateDto>, String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT id, sender_pattern, name, direction, anchors_json, regex_override,
                            priority, is_builtin, is_enabled, COALESCE(sample_body, '')
                     FROM sms_templates
                     ORDER BY is_builtin ASC, priority DESC, id DESC",
                )
                .map_err(db_err)?;
            let rows = stmt
                .query_map([], |r| {
                    Ok(SmsTemplateDto {
                        id: r.get(0)?,
                        sender_pattern: r.get(1)?,
                        name: r.get(2)?,
                        direction: r.get(3)?,
                        anchors_json: r.get(4)?,
                        regex_override: r.get(5)?,
                        priority: r.get(6)?,
                        is_builtin: r.get::<_, i64>(7)? != 0,
                        is_enabled: r.get::<_, i64>(8)? != 0,
                        sample_body: r.get(9)?,
                    })
                })
                .map_err(db_err)?;
            rows.collect::<Result<Vec<_>, _>>().map_err(db_err)
        })
    })
}

pub fn toggle_template(id: i64, enabled: bool) -> Result<(), String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let changed = conn
                .execute(
                    "UPDATE sms_templates SET is_enabled = ?1 WHERE id = ?2",
                    params![i64::from(enabled), id],
                )
                .map_err(db_err)?;
            if changed == 0 {
                return Err(CoreError::NotFound(format!("template {id} not found")));
            }
            Ok(())
        })
    })
}

pub fn delete_template(id: i64) -> Result<(), String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let is_builtin: i64 = tx
                .query_row(
                    "SELECT is_builtin FROM sms_templates WHERE id = ?1",
                    params![id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(db_err)?
                .ok_or_else(|| CoreError::NotFound(format!("template {id} not found")))?;
            if is_builtin != 0 {
                return Err(CoreError::InvalidInput(
                    "built-in templates cannot be deleted; disable them instead".to_string(),
                ));
            }
            tx.execute(
                "UPDATE transactions SET template_id = NULL WHERE template_id = ?1",
                params![id],
            )
            .map_err(db_err)?;
            tx.execute("DELETE FROM sms_templates WHERE id = ?1", params![id])
                .map_err(db_err)?;
            tx.commit().map_err(db_err)?;
            Ok(())
        })
    })
}

// ---------------------------------------------------------------------------
// Home & Accounts
// ---------------------------------------------------------------------------

pub fn get_home_summary(now_ms: i64) -> Result<HomeSummaryDto, String> {
    let (month_start, month_end) = slst_month_bounds(now_ms).map_err(|e| e.to_string())?;
    with_db(|database| {
        let accounts = query_accounts(database, false)?;
        let net_balance_minor = accounts.iter().map(|a| a.balance_minor).sum();

        let (month_spent_minor, month_income_minor, month_budget_limit_minor, pending_unparsed_count) =
            database.with_conn(|conn| {
                let spent: i64 = conn
                    .query_row(
                        "SELECT COALESCE(SUM(amount_minor), 0)
                         FROM transactions
                         WHERE direction = 'expense'
                           AND is_excluded = 0
                           AND occurred_at >= ?1
                           AND occurred_at <= ?2",
                        params![month_start, month_end],
                        |r| r.get(0),
                    )
                    .map_err(db_err)?;
                let income: i64 = conn
                    .query_row(
                        "SELECT COALESCE(SUM(amount_minor), 0)
                         FROM transactions
                         WHERE direction = 'income'
                           AND is_excluded = 0
                           AND occurred_at >= ?1
                           AND occurred_at <= ?2",
                        params![month_start, month_end],
                        |r| r.get(0),
                    )
                    .map_err(db_err)?;

                let mut bstmt = conn
                    .prepare(
                        "SELECT id, limit_minor, category_ids_json, account_ids_json
                         FROM budgets
                         WHERE is_enabled = 1
                           AND period = 'monthly'
                           AND (start_at IS NULL OR start_at <= ?1)
                           AND (end_at IS NULL OR end_at >= ?2)",
                    )
                    .map_err(db_err)?;
                let brows = bstmt
                    .query_map(params![month_end, month_start], |r| {
                        Ok((
                            r.get::<_, i64>(0)?,
                            r.get::<_, i64>(1)?,
                            r.get::<_, String>(2)?,
                            r.get::<_, String>(3)?,
                        ))
                    })
                    .map_err(db_err)?;
                let mut overall_max: Option<i64> = None;
                let mut scoped_sum = 0i64;
                let mut has_scoped = false;
                for row in brows {
                    let (budget_id, limit, cat_json, acc_json) = row.map_err(db_err)?;
                    let cats: Vec<i64> = serde_json::from_str(&cat_json).map_err(|e| {
                        CoreError::Parse(format!(
                            "invalid category_ids_json for budget {budget_id}: {e}"
                        ))
                    })?;
                    let accs: Vec<i64> = serde_json::from_str(&acc_json).map_err(|e| {
                        CoreError::Parse(format!(
                            "invalid account_ids_json for budget {budget_id}: {e}"
                        ))
                    })?;
                    if cats.is_empty() && accs.is_empty() {
                        overall_max = Some(overall_max.map_or(limit, |prev| prev.max(limit)));
                    } else {
                        has_scoped = true;
                        scoped_sum += limit;
                    }
                }
                // shortcut: sums scoped monthly budgets without deduplicating overlapping category/account filters.
                let budget_limit = overall_max.or(if has_scoped { Some(scoped_sum) } else { None });

                let pending: i64 = conn
                    .query_row(
                        "SELECT COUNT(*) FROM unparsed_sms WHERE status = 'pending'",
                        [],
                        |r| r.get(0),
                    )
                    .map_err(db_err)?;

                Ok((spent, income, budget_limit, to_u32(pending.max(0) as usize)))
            })?;

        let recent_filter = LedgerFilter {
            limit: Some(10),
            ..LedgerFilter::default()
        };
        let recent_transactions = db::query_ledger(database, &recent_filter)?
            .into_iter()
            .map(ledger_row_to_dto)
            .collect();

        Ok(HomeSummaryDto {
            net_balance_minor,
            month_spent_minor,
            month_income_minor,
            month_budget_limit_minor,
            pending_unparsed_count,
            accounts,
            recent_transactions,
        })
    })
}

pub fn list_accounts(include_archived: bool) -> Result<Vec<AccountDto>, String> {
    with_db(|database| query_accounts(database, include_archived))
}

pub fn upsert_account(input: AccountUpsertDto) -> Result<i64, String> {
    let bank_key = input.bank_key.trim().to_ascii_uppercase();
    let name = input.name.trim();
    let account_type = validate_account_type(&input.account_type).map_err(|e| e.to_string())?;
    if bank_key.is_empty() {
        return Err("bank_key must not be empty".to_string());
    }
    if name.is_empty() {
        return Err("account name must not be empty".to_string());
    }
    let hint = normalize_opt(input.account_hint.as_deref());
    let color = normalize_opt(input.color_hex.as_deref());
    let now_ms = chrono::Utc::now().timestamp_millis();

    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let account_id = match input.id {
                Some(id) => {
                    let (prev_balance, merged_into_id): (i64, Option<i64>) = tx
                        .query_row(
                            "SELECT balance_minor, merged_into_id FROM accounts WHERE id = ?1",
                            params![id],
                            |r| Ok((r.get(0)?, r.get(1)?)),
                        )
                        .optional()
                        .map_err(db_err)?
                        .ok_or_else(|| CoreError::NotFound(format!("account {id} not found")))?;
                    if merged_into_id.is_some() {
                        return Err(CoreError::InvalidInput(
                            "cannot edit a merged account".to_string(),
                        ));
                    }
                    if prev_balance != input.balance_minor {
                        tx.execute(
                            "UPDATE accounts
                             SET bank_key = ?1, name = ?2, account_hint = ?3, account_type = ?4,
                                 balance_minor = ?5, balance_updated_at = ?6, color_hex = ?7, is_archived = ?8
                             WHERE id = ?9",
                            params![
                                bank_key,
                                name,
                                hint,
                                account_type,
                                input.balance_minor,
                                now_ms,
                                color,
                                i64::from(input.is_archived),
                                id
                            ],
                        )
                        .map_err(db_err)?;
                        classify::accounts::set_manual_balance_anchor(
                            &tx,
                            id,
                            input.balance_minor,
                            now_ms,
                        )?;
                    } else {
                        tx.execute(
                            "UPDATE accounts
                             SET bank_key = ?1, name = ?2, account_hint = ?3, account_type = ?4,
                                 color_hex = ?5, is_archived = ?6
                             WHERE id = ?7",
                            params![
                                bank_key,
                                name,
                                hint,
                                account_type,
                                color,
                                i64::from(input.is_archived),
                                id
                            ],
                        )
                        .map_err(db_err)?;
                    }
                    id
                }
                None => {
                    tx.execute(
                        "INSERT INTO accounts
                            (bank_key, name, account_hint, account_type, balance_minor, balance_updated_at, color_hex, is_archived)
                         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                        params![
                            bank_key,
                            name,
                            hint,
                            account_type,
                            input.balance_minor,
                            now_ms,
                            color,
                            i64::from(input.is_archived)
                        ],
                    )
                    .map_err(db_err)?;
                    let new_id = tx.last_insert_rowid();
                    if input.balance_minor != 0 {
                        classify::accounts::set_manual_balance_anchor(
                            &tx,
                            new_id,
                            input.balance_minor,
                            now_ms,
                        )?;
                    }
                    new_id
                }
            };
            tx.commit().map_err(db_err)?;
            Ok(account_id)
        })
    })
}

pub fn merge_accounts(source_id: i64, target_id: i64) -> Result<(), String> {
    with_db(|database| classify::merge_accounts(database, source_id, target_id))
}

// ---------------------------------------------------------------------------
// Transactions & CSV
// ---------------------------------------------------------------------------

pub fn query_transactions(filter: LedgerFilterDto) -> Result<Vec<LedgerRowDto>, String> {
    let f = filter_from_dto(filter).map_err(|e| e.to_string())?;
    with_db(|database| {
        Ok(db::query_ledger(database, &f)?
            .into_iter()
            .map(ledger_row_to_dto)
            .collect())
    })
}

pub fn upsert_manual_transaction(input: ManualTxInputDto) -> Result<i64, String> {
    let direction = Direction::from_str(&input.direction).map_err(|e| e.to_string())?;
    if direction == Direction::Transfer {
        return Err(
            "manual transactions cannot use direction 'transfer'; transfers are paired automatically"
                .to_string(),
        );
    }
    if input.amount_minor <= 0 {
        return Err("amount_minor must be positive".to_string());
    }
    let merchant = input.merchant.trim();
    if merchant.is_empty() {
        return Err("merchant must not be empty".to_string());
    }
    let labels_json = serde_json::to_string(&input.labels).map_err(|e| e.to_string())?;
    let notes = normalize_opt(input.notes.as_deref());

    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let tx_id = match input.id {
                Some(id) => {
                    let (old_account_id, source): (i64, String) = tx
                        .query_row(
                            "SELECT account_id, source FROM transactions WHERE id = ?1",
                            params![id],
                            |r| Ok((r.get(0)?, r.get(1)?)),
                        )
                        .optional()
                        .map_err(db_err)?
                        .ok_or_else(|| CoreError::NotFound(format!("transaction {id} not found")))?;
                    if source != "manual" {
                        return Err(CoreError::InvalidInput(format!(
                            "transaction {id} has source '{source}' and cannot be edited as manual"
                        )));
                    }
                    let new_cat_source = category_source_for_manual(&tx, input.category_id)?;
                    tx.execute(
                        "UPDATE transactions
                         SET account_id = ?1, direction = ?2, amount_minor = ?3, merchant = ?4,
                             category_id = ?5, category_source = ?6, labels_json = ?7, occurred_at = ?8,
                             notes = ?9, is_excluded = ?10
                         WHERE id = ?11",
                        params![
                            input.account_id,
                            direction.as_str(),
                            input.amount_minor,
                            merchant,
                            input.category_id,
                            new_cat_source,
                            labels_json,
                            input.occurred_at_ms,
                            notes,
                            i64::from(input.is_excluded),
                            id
                        ],
                    )
                    .map_err(db_err)?;
                    classify::recompute_account_balance(&tx, old_account_id)?;
                    if old_account_id != input.account_id {
                        classify::recompute_account_balance(&tx, input.account_id)?;
                    }
                    id
                }
                None => {
                    let new_cat_source = category_source_for_manual(&tx, input.category_id)?;
                    tx.execute(
                        "INSERT INTO transactions
                            (account_id, direction, amount_minor, merchant, category_id,
                             category_source, labels_json, occurred_at, source, notes, is_excluded)
                         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, 'manual', ?9, ?10)",
                        params![
                            input.account_id,
                            direction.as_str(),
                            input.amount_minor,
                            merchant,
                            input.category_id,
                            new_cat_source,
                            labels_json,
                            input.occurred_at_ms,
                            notes,
                            i64::from(input.is_excluded)
                        ],
                    )
                    .map_err(db_err)?;
                    let new_id = tx.last_insert_rowid();
                    classify::recompute_account_balance(&tx, input.account_id)?;
                    new_id
                }
            };
            tx.commit().map_err(db_err)?;
            Ok(tx_id)
        })
    })
}

pub fn update_transaction(input: TxUpdateDto) -> Result<TxUpdateResultDto, String> {
    let direction = Direction::from_str(&input.direction).map_err(|e| e.to_string())?;
    if input.amount_minor <= 0 {
        return Err("amount_minor must be positive".to_string());
    }
    let merchant = input.merchant.trim();
    if merchant.is_empty() {
        return Err("merchant must not be empty".to_string());
    }
    if input.save_merchant_rule && input.category_id.is_none() {
        return Err("category_id is required when save_merchant_rule is true".to_string());
    }
    let labels_json = serde_json::to_string(&input.labels).map_err(|e| e.to_string())?;
    let notes = normalize_opt(input.notes.as_deref());

    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let uncat_id = lookup_uncategorized_id(&tx)?;
            if input.save_merchant_rule && is_uncategorized(input.category_id, uncat_id) {
                return Err(CoreError::InvalidInput(
                    "cannot create an 'Always sort' rule for Uncategorized".to_string(),
                ));
            }
            let (
                old_account_id,
                old_direction,
                old_amount_minor,
                raw_merchant,
                source,
                transfer_pair_id,
                old_category_id,
                old_category_source,
            ): (
                i64,
                String,
                i64,
                Option<String>,
                String,
                Option<String>,
                Option<i64>,
                String,
            ) = tx
                .query_row(
                    "SELECT account_id, direction, amount_minor, raw_merchant, source,
                            transfer_pair_id, category_id, category_source
                     FROM transactions
                     WHERE id = ?1",
                    params![input.id],
                    |r| {
                        Ok((
                            r.get(0)?,
                            r.get(1)?,
                            r.get(2)?,
                            r.get(3)?,
                            r.get(4)?,
                            r.get(5)?,
                            r.get(6)?,
                            r.get(7)?,
                        ))
                    },
                )
                .optional()
                .map_err(db_err)?
                .ok_or_else(|| CoreError::NotFound(format!("transaction {} not found", input.id)))?;

            if direction == Direction::Transfer && transfer_pair_id.is_none() {
                return Err(CoreError::InvalidInput(
                    "cannot set unlinked transaction direction to 'transfer'".to_string(),
                ));
            }
            if transfer_pair_id.is_some() && direction != Direction::Transfer {
                return Err(CoreError::InvalidInput(
                    "unlink transfer pair before changing transaction direction".to_string(),
                ));
            }

            let new_category_source: &str = if input.save_merchant_rule {
                "rule"
            } else if input.category_id != old_category_id {
                if is_uncategorized(input.category_id, uncat_id) {
                    "auto"
                } else {
                    "manual"
                }
            } else {
                old_category_source.as_str()
            };

            let clear_sms_balance = source == "sms"
                && (old_account_id != input.account_id
                    || old_direction != direction.as_str()
                    || old_amount_minor != input.amount_minor);

            if clear_sms_balance {
                tx.execute(
                    "UPDATE transactions
                     SET account_id = ?1, direction = ?2, amount_minor = ?3, merchant = ?4,
                         category_id = ?5, category_source = ?6, labels_json = ?7, occurred_at = ?8,
                         notes = ?9, is_excluded = ?10, balance_after_minor = NULL
                     WHERE id = ?11",
                    params![
                        input.account_id,
                        direction.as_str(),
                        input.amount_minor,
                        merchant,
                        input.category_id,
                        new_category_source,
                        labels_json,
                        input.occurred_at_ms,
                        notes,
                        i64::from(input.is_excluded),
                        input.id
                    ],
                )
                .map_err(db_err)?;
            } else {
                tx.execute(
                    "UPDATE transactions
                     SET account_id = ?1, direction = ?2, amount_minor = ?3, merchant = ?4,
                         category_id = ?5, category_source = ?6, labels_json = ?7, occurred_at = ?8,
                         notes = ?9, is_excluded = ?10
                     WHERE id = ?11",
                    params![
                        input.account_id,
                        direction.as_str(),
                        input.amount_minor,
                        merchant,
                        input.category_id,
                        new_category_source,
                        labels_json,
                        input.occurred_at_ms,
                        notes,
                        i64::from(input.is_excluded),
                        input.id
                    ],
                )
                .map_err(db_err)?;
            }

            classify::recompute_account_balance(&tx, old_account_id)?;
            if old_account_id != input.account_id {
                classify::recompute_account_balance(&tx, input.account_id)?;
            }

            let mut bulk_result = classify::ApplyRuleResult::default();
            if input.save_merchant_rule {
                let match_pattern = merchant_rule_pattern(raw_merchant.as_deref(), merchant);
                let rule_name = format!("Always categorize {match_pattern}");
                let existing_id: Option<i64> = tx
                    .query_row(
                        "SELECT id FROM rules
                         WHERE match_field = 'merchant'
                           AND LOWER(match_pattern) = LOWER(?1)
                           AND direction_filter IS ?2
                         ORDER BY priority DESC, id DESC
                         LIMIT 1",
                        params![match_pattern, direction.as_str()],
                        |r| r.get(0),
                    )
                    .optional()
                    .map_err(db_err)?;

                let rule_id = match existing_id {
                    Some(rule_id) => {
                        tx.execute(
                            "UPDATE rules
                             SET set_category_id = ?1, set_merchant = ?2, is_enabled = 1
                             WHERE id = ?3",
                            params![input.category_id, merchant, rule_id],
                        )
                        .map_err(db_err)?;
                        rule_id
                    }
                    None => {
                        tx.execute(
                            "INSERT INTO rules
                                (name, match_field, match_pattern, direction_filter,
                                 set_category_id, set_merchant, add_labels_json, priority, is_enabled)
                             VALUES (?1, 'merchant', ?2, ?3, ?4, ?5, '[]', 50, 1)",
                            params![
                                rule_name,
                                match_pattern,
                                direction.as_str(),
                                input.category_id,
                                merchant
                            ],
                        )
                        .map_err(db_err)?;
                        tx.last_insert_rowid()
                    }
                };
                bulk_result = classify::apply_rule_to_existing(&tx, rule_id, Some(input.id), false)?;
                let tx_blocked_by =
                    classify::blocking_rule_name_for_tx(&tx, rule_id, input.id)?;
                if bulk_result.blocked_by_rule_name.is_none() {
                    bulk_result.blocked_by_rule_name = tx_blocked_by.clone();
                }
                if tx_blocked_by.is_some() || bulk_result.blocked_by_rule_name.is_some() {
                    // Protect the edited row from being reverted by the higher-priority rule later.
                    tx.execute(
                        "UPDATE transactions SET category_source = 'manual' WHERE id = ?1",
                        params![input.id],
                    )
                    .map_err(db_err)?;
                }
            }

            tx.commit().map_err(db_err)?;
            Ok(TxUpdateResultDto {
                updated_count: bulk_result.updated_count,
                blocked_by_rule_name: bulk_result.blocked_by_rule_name,
            })
        })
    })
}

pub fn preview_merchant_rule_matches(
    tx_id: i64,
    direction: String,
    category_id: Option<i64>,
    merchant: String,
) -> Result<ApplyRuleResultDto, String> {
    let dir = Direction::from_str(&direction).map_err(|e| e.to_string())?;
    let trimmed = merchant.trim();
    if trimmed.is_empty() {
        return Ok(ApplyRuleResultDto {
            updated_count: 0,
            blocked_by_rule_name: None,
        });
    }
    with_db(|database| {
        database.with_conn(|conn| {
            let uncat_id = lookup_uncategorized_id(conn)?;
            if is_uncategorized(category_id, uncat_id) {
                return Ok(ApplyRuleResultDto {
                    updated_count: 0,
                    blocked_by_rule_name: None,
                });
            }
            let raw_merchant: Option<String> = conn
                .query_row(
                    "SELECT raw_merchant FROM transactions WHERE id = ?1",
                    params![tx_id],
                    |r| r.get(0),
                )
                .optional()
                .map_err(db_err)?
                .flatten();
            let pattern = merchant_rule_pattern(raw_merchant.as_deref(), trimmed);
            let spec = classify::RulePreviewSpec {
                match_field: "merchant",
                match_pattern: &pattern,
                direction_filter: Some(dir.as_str()),
                set_category_id: category_id,
                set_merchant: Some(trimmed),
                priority: 50,
            };
            let res = classify::preview_rule_spec_matches(conn, &spec, Some(tx_id))?;
            Ok(ApplyRuleResultDto {
                updated_count: res.updated_count,
                blocked_by_rule_name: res.blocked_by_rule_name,
            })
        })
    })
}

pub fn apply_rule_to_existing(rule_id: i64, dry_run: bool) -> Result<ApplyRuleResultDto, String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let res = classify::apply_rule_to_existing(&tx, rule_id, None, dry_run)?;
            if !dry_run {
                tx.commit().map_err(db_err)?;
            }
            Ok(ApplyRuleResultDto {
                updated_count: res.updated_count,
                blocked_by_rule_name: res.blocked_by_rule_name,
            })
        })
    })
}

pub fn reapply_all_rules(dry_run: bool) -> Result<u32, String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let count = classify::reapply_all_rules(&tx, dry_run)?;
            if !dry_run {
                tx.commit().map_err(db_err)?;
            }
            Ok(count)
        })
    })
}

fn merchant_rule_pattern(raw_merchant: Option<&str>, merchant: &str) -> String {
    let pattern_source = raw_merchant.unwrap_or(merchant);
    let normalized = classify::normalize_merchant(pattern_source);
    if normalized.trim().is_empty() {
        merchant.to_string()
    } else {
        normalized
    }
}

fn lookup_uncategorized_id(conn: &rusqlite::Connection) -> Result<Option<i64>, CoreError> {
    classify::rules::lookup_category_id(conn, "Uncategorized")
}

fn is_uncategorized(category_id: Option<i64>, uncat_id: Option<i64>) -> bool {
    category_id.is_none() || category_id == uncat_id
}

fn category_source_for_manual(
    conn: &rusqlite::Connection,
    category_id: Option<i64>,
) -> Result<&'static str, CoreError> {
    let uncat_id = lookup_uncategorized_id(conn)?;
    if is_uncategorized(category_id, uncat_id) {
        Ok("auto")
    } else {
        Ok("manual")
    }
}

pub fn delete_transaction(id: i64) -> Result<(), String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let (account_id, transfer_pair_id): (i64, Option<String>) = tx
                .query_row(
                    "SELECT account_id, transfer_pair_id FROM transactions WHERE id = ?1",
                    params![id],
                    |r| Ok((r.get(0)?, r.get(1)?)),
                )
                .optional()
                .map_err(db_err)?
                .ok_or_else(|| CoreError::NotFound(format!("transaction {id} not found")))?;
            let mut affected_accounts = vec![account_id];
            if let Some(pair_id) = transfer_pair_id {
                for aid in classify::transfers::unlink_transfer_pair_in_tx(&tx, &pair_id)? {
                    if !affected_accounts.contains(&aid) {
                        affected_accounts.push(aid);
                    }
                }
            }
            tx.execute("DELETE FROM transactions WHERE id = ?1", params![id])
                .map_err(db_err)?;
            for aid in affected_accounts {
                classify::recompute_account_balance(&tx, aid)?;
            }
            tx.commit().map_err(db_err)?;
            Ok(())
        })
    })
}

pub fn unlink_transfer(pair_id: String) -> Result<(), String> {
    with_db(|database| classify::unlink_transfer_pair(database, &pair_id))
}

pub fn export_csv(filter: LedgerFilterDto) -> Result<String, String> {
    let f = filter_from_dto(filter).map_err(|e| e.to_string())?;
    with_db(|database| export::export_transactions_csv(database, &f))
}

// ---------------------------------------------------------------------------
// Rules & Categories
// ---------------------------------------------------------------------------

pub fn list_categories() -> Result<Vec<CategoryDto>, String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT id, name, icon_key, color_hex, is_income, is_system
                     FROM categories
                     ORDER BY is_income ASC, id ASC",
                )
                .map_err(db_err)?;
            let rows = stmt
                .query_map([], |r| {
                    Ok(CategoryDto {
                        id: r.get(0)?,
                        name: r.get(1)?,
                        icon_key: r.get(2)?,
                        color_hex: r.get(3)?,
                        is_income: r.get::<_, i64>(4)? != 0,
                        is_system: r.get::<_, i64>(5)? != 0,
                    })
                })
                .map_err(db_err)?;
            rows.collect::<Result<Vec<_>, _>>().map_err(db_err)
        })
    })
}

pub fn list_rules() -> Result<Vec<RuleDto>, String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT id, name, match_field, match_pattern, direction_filter,
                            min_amount_minor, max_amount_minor, set_category_id,
                            set_merchant, add_labels_json, priority, is_enabled
                     FROM rules
                     ORDER BY priority DESC, id DESC",
                )
                .map_err(db_err)?;
            let raw_rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, String>(3)?,
                        r.get::<_, Option<String>>(4)?,
                        r.get::<_, Option<i64>>(5)?,
                        r.get::<_, Option<i64>>(6)?,
                        r.get::<_, Option<i64>>(7)?,
                        r.get::<_, Option<String>>(8)?,
                        r.get::<_, String>(9)?,
                        r.get::<_, i32>(10)?,
                        r.get::<_, i64>(11)? != 0,
                    ))
                })
                .map_err(db_err)?;

            let mut out = Vec::new();
            for row in raw_rows {
                let (
                    id,
                    name,
                    match_field,
                    match_pattern,
                    direction_filter,
                    min_amount_minor,
                    max_amount_minor,
                    set_category_id,
                    set_merchant,
                    add_labels_json,
                    priority,
                    is_enabled,
                ) = row.map_err(db_err)?;
                let add_labels: Vec<String> = serde_json::from_str(&add_labels_json)
                    .map_err(|e| CoreError::Parse(format!("invalid add_labels_json for rule {id}: {e}")))?;
                out.push(RuleDto {
                    id,
                    name,
                    match_field,
                    match_pattern,
                    direction_filter,
                    min_amount_minor,
                    max_amount_minor,
                    set_category_id,
                    set_merchant,
                    add_labels,
                    priority,
                    is_enabled,
                });
            }
            Ok(out)
        })
    })
}

pub fn upsert_rule(input: RuleUpsertDto) -> Result<i64, String> {
    let name = input.name.trim();
    if name.is_empty() {
        return Err("rule name must not be empty".to_string());
    }
    let match_field = input.match_field.trim().to_ascii_lowercase();
    if !matches!(match_field.as_str(), "merchant" | "raw_sms" | "sender") {
        return Err(format!("invalid match_field: {}", input.match_field));
    }
    let match_pattern = input.match_pattern.trim();
    if match_pattern.is_empty() {
        return Err("match_pattern must not be empty".to_string());
    }
    let direction_filter = match normalize_opt(input.direction_filter.as_deref()) {
        Some(raw) => Some(
            Direction::from_str(raw)
                .map_err(|e| e.to_string())?
                .as_str()
                .to_string(),
        ),
        None => None,
    };
    if matches!(input.min_amount_minor, Some(min) if min < 0) {
        return Err("min_amount_minor cannot be negative".to_string());
    }
    if matches!(input.max_amount_minor, Some(max) if max < 0) {
        return Err("max_amount_minor cannot be negative".to_string());
    }
    if let (Some(min), Some(max)) = (input.min_amount_minor, input.max_amount_minor) {
        if min > max {
            return Err("min_amount_minor cannot exceed max_amount_minor".to_string());
        }
    }
    let set_merchant = normalize_opt(input.set_merchant.as_deref());
    let labels_json = serde_json::to_string(&input.add_labels).map_err(|e| e.to_string())?;

    with_db(|database| {
        database.with_conn(|conn| match input.id {
            Some(id) => {
                let changed = conn
                    .execute(
                        "UPDATE rules
                         SET name = ?1, match_field = ?2, match_pattern = ?3,
                             direction_filter = ?4, min_amount_minor = ?5, max_amount_minor = ?6,
                             set_category_id = ?7, set_merchant = ?8, add_labels_json = ?9,
                             priority = ?10, is_enabled = ?11
                         WHERE id = ?12",
                        params![
                            name,
                            match_field,
                            match_pattern,
                            direction_filter,
                            input.min_amount_minor,
                            input.max_amount_minor,
                            input.set_category_id,
                            set_merchant,
                            labels_json,
                            input.priority,
                            i64::from(input.is_enabled),
                            id
                        ],
                    )
                    .map_err(db_err)?;
                if changed == 0 {
                    return Err(CoreError::NotFound(format!("rule {id} not found")));
                }
                Ok(id)
            }
            None => {
                conn.execute(
                    "INSERT INTO rules
                        (name, match_field, match_pattern, direction_filter,
                         min_amount_minor, max_amount_minor, set_category_id,
                         set_merchant, add_labels_json, priority, is_enabled)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)",
                    params![
                        name,
                        match_field,
                        match_pattern,
                        direction_filter,
                        input.min_amount_minor,
                        input.max_amount_minor,
                        input.set_category_id,
                        set_merchant,
                        labels_json,
                        input.priority,
                        i64::from(input.is_enabled)
                    ],
                )
                .map_err(db_err)?;
                Ok(conn.last_insert_rowid())
            }
        })
    })
}

pub fn delete_rule(id: i64) -> Result<(), String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let changed = conn
                .execute("DELETE FROM rules WHERE id = ?1", params![id])
                .map_err(db_err)?;
            if changed == 0 {
                return Err(CoreError::NotFound(format!("rule {id} not found")));
            }
            Ok(())
        })
    })
}

// ---------------------------------------------------------------------------
// Plan (Subscriptions, Budgets, Goals)
// ---------------------------------------------------------------------------

pub fn list_subscriptions() -> Result<Vec<SubscriptionDto>, String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT id, merchant_key, display_name, amount_minor, cadence,
                            next_due_at, account_id, category_id, status, last_paid_at
                     FROM subscriptions
                     ORDER BY CASE status
                         WHEN 'active' THEN 0
                         WHEN 'candidate' THEN 1
                         WHEN 'paused' THEN 2
                         ELSE 3
                     END, COALESCE(next_due_at, 9223372036854775807) ASC, id ASC",
                )
                .map_err(db_err)?;
            let raw_rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, i64>(3)?,
                        r.get::<_, String>(4)?,
                        r.get::<_, Option<i64>>(5)?,
                        r.get::<_, Option<i64>>(6)?,
                        r.get::<_, Option<i64>>(7)?,
                        r.get::<_, String>(8)?,
                        r.get::<_, Option<i64>>(9)?,
                    ))
                })
                .map_err(db_err)?;
            let mut out = Vec::new();
            for row in raw_rows {
                let (
                    id,
                    merchant_key,
                    display_name,
                    amount_minor,
                    cadence_str,
                    next_due_at_ms,
                    account_id,
                    category_id,
                    status,
                    last_paid_at_ms,
                ) = row.map_err(db_err)?;
                let cadence = Cadence::from_str(&cadence_str)?;
                let monthly_eq = subs::monthly_equivalent_minor(amount_minor, cadence);
                out.push(SubscriptionDto {
                    id,
                    merchant_key,
                    display_name,
                    amount_minor,
                    cadence: cadence.as_str().to_string(),
                    monthly_equivalent_minor: monthly_eq,
                    next_due_at_ms,
                    account_id,
                    category_id,
                    status,
                    last_paid_at_ms,
                });
            }
            Ok(out)
        })
    })
}

pub fn refresh_subscriptions() -> Result<u32, String> {
    with_db(|database| Ok(to_u32(subs::detect_subscription_candidates(database)?)))
}

pub fn upsert_subscription(input: SubscriptionUpsertDto) -> Result<i64, String> {
    let merchant_key = input.merchant_key.trim().to_lowercase();
    let display_name = input.display_name.trim();
    if merchant_key.is_empty() {
        return Err("merchant_key must not be empty".to_string());
    }
    if display_name.is_empty() {
        return Err("display_name must not be empty".to_string());
    }
    if input.amount_minor <= 0 {
        return Err("amount_minor must be positive".to_string());
    }
    let cadence = Cadence::from_str(&input.cadence).map_err(|e| e.to_string())?;
    let status = validate_subscription_status(&input.status).map_err(|e| e.to_string())?;

    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let default_subs_cat = classify::rules::lookup_category_id(&tx, "Subscriptions")?;
            let category_id = if status == "dismissed" {
                input.category_id
            } else {
                input.category_id.or(default_subs_cat)
            };
            let sub_id = match input.id {
                Some(id) => {
                    let changed = tx
                        .execute(
                            "UPDATE subscriptions
                             SET merchant_key = ?1, display_name = ?2, amount_minor = ?3,
                                 cadence = ?4, next_due_at = ?5, account_id = ?6,
                                 category_id = ?7, status = ?8, last_paid_at = ?9
                             WHERE id = ?10",
                            params![
                                merchant_key,
                                display_name,
                                input.amount_minor,
                                cadence.as_str(),
                                input.next_due_at_ms,
                                input.account_id,
                                category_id,
                                status,
                                input.last_paid_at_ms,
                                id
                            ],
                        )
                        .map_err(db_err)?;
                    if changed == 0 {
                        return Err(CoreError::NotFound(format!("subscription {id} not found")));
                    }
                    id
                }
                None => {
                    tx.execute(
                        "INSERT INTO subscriptions
                            (merchant_key, display_name, amount_minor, cadence,
                             next_due_at, account_id, category_id, status, last_paid_at)
                         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)",
                        params![
                            merchant_key,
                            display_name,
                            input.amount_minor,
                            cadence.as_str(),
                            input.next_due_at_ms,
                            input.account_id,
                            category_id,
                            status,
                            input.last_paid_at_ms
                        ],
                    )
                    .map_err(db_err)?;
                    tx.last_insert_rowid()
                }
            };
            if status == "dismissed" {
                subs::dismiss_subscription_transactions(&tx, sub_id)?;
            } else if matches!(status, "candidate" | "active") {
                subs::sync_subscription_transactions(&tx, sub_id, true)?;
            }
            tx.commit().map_err(db_err)?;
            Ok(sub_id)
        })
    })
}

pub fn set_subscription_status(id: i64, status: String) -> Result<(), String> {
    let valid_status = validate_subscription_status(&status).map_err(|e| e.to_string())?;
    with_db(|database| {
        database.with_conn(|conn| {
            let tx = conn.unchecked_transaction().map_err(db_err)?;
            let changed = tx
                .execute(
                    "UPDATE subscriptions SET status = ?1 WHERE id = ?2",
                    params![valid_status, id],
                )
                .map_err(db_err)?;
            if changed == 0 {
                return Err(CoreError::NotFound(format!("subscription {id} not found")));
            }
            if valid_status == "active" {
                if let Some(subs_cat) = classify::rules::lookup_category_id(&tx, "Subscriptions")? {
                    tx.execute(
                        "UPDATE subscriptions SET category_id = ?1 WHERE id = ?2 AND category_id IS NULL",
                        params![subs_cat, id],
                    )
                    .map_err(db_err)?;
                }
                subs::sync_subscription_transactions(&tx, id, false)?;
            } else if valid_status == "dismissed" {
                subs::dismiss_subscription_transactions(&tx, id)?;
            }
            tx.commit().map_err(db_err)?;
            Ok(())
        })
    })
}

pub fn list_budgets(now_ms: i64) -> Result<Vec<BudgetProgressDto>, String> {
    with_db(|database| {
        let progress = plan::compute_budget_progress(database, now_ms)?;
        let meta = database.with_conn(|conn| {
            let mut stmt = conn
                .prepare(
                    "SELECT id, category_ids_json, account_ids_json, start_at, end_at, is_enabled
                     FROM budgets",
                )
                .map_err(db_err)?;
            let rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, String>(1)?,
                        r.get::<_, String>(2)?,
                        r.get::<_, Option<i64>>(3)?,
                        r.get::<_, Option<i64>>(4)?,
                        r.get::<_, i64>(5)? != 0,
                    ))
                })
                .map_err(db_err)?;
            let mut map: HashMap<i64, (Vec<i64>, Vec<i64>, Option<i64>, Option<i64>, bool)> =
                HashMap::new();
            for row in rows {
                let (id, cats_json, accs_json, start_at, end_at, is_enabled) = row.map_err(db_err)?;
                let cats: Vec<i64> = serde_json::from_str(&cats_json).map_err(|e| {
                    CoreError::Parse(format!("invalid category_ids_json for budget {id}: {e}"))
                })?;
                let accs: Vec<i64> = serde_json::from_str(&accs_json).map_err(|e| {
                    CoreError::Parse(format!("invalid account_ids_json for budget {id}: {e}"))
                })?;
                map.insert(id, (cats, accs, start_at, end_at, is_enabled));
            }
            Ok(map)
        })?;

        Ok(progress
            .into_iter()
            .map(|p| {
                let (category_ids, account_ids, start_at_ms, end_at_ms, is_enabled) =
                    meta.get(&p.budget_id).cloned().unwrap_or_default();
                BudgetProgressDto {
                    budget_id: p.budget_id,
                    name: p.name,
                    period: p.period,
                    limit_minor: p.limit_minor,
                    spent_minor: p.spent_minor,
                    remaining_minor: p.remaining_minor,
                    pace_ratio: p.pace_ratio,
                    is_over: p.is_over,
                    category_ids,
                    account_ids,
                    start_at_ms,
                    end_at_ms,
                    is_enabled,
                }
            })
            .collect())
    })
}

pub fn upsert_budget(input: BudgetUpsertDto) -> Result<i64, String> {
    let name = input.name.trim();
    if name.is_empty() {
        return Err("budget name must not be empty".to_string());
    }
    let period = validate_budget_period(&input.period).map_err(|e| e.to_string())?;
    if input.limit_minor <= 0 {
        return Err("limit_minor must be positive".to_string());
    }
    if period == "one_off" && (input.start_at_ms.is_none() || input.end_at_ms.is_none()) {
        return Err("one_off budgets require both start_at_ms and end_at_ms".to_string());
    }
    if let (Some(start), Some(end)) = (input.start_at_ms, input.end_at_ms) {
        if start > end {
            return Err("start_at_ms cannot exceed end_at_ms".to_string());
        }
    }
    let cats_json = serde_json::to_string(&input.category_ids).map_err(|e| e.to_string())?;
    let accs_json = serde_json::to_string(&input.account_ids).map_err(|e| e.to_string())?;

    with_db(|database| {
        database.with_conn(|conn| match input.id {
            Some(id) => {
                let changed = conn
                    .execute(
                        "UPDATE budgets
                         SET name = ?1, period = ?2, limit_minor = ?3,
                             category_ids_json = ?4, account_ids_json = ?5,
                             start_at = ?6, end_at = ?7, is_enabled = ?8
                         WHERE id = ?9",
                        params![
                            name,
                            period,
                            input.limit_minor,
                            cats_json,
                            accs_json,
                            input.start_at_ms,
                            input.end_at_ms,
                            i64::from(input.is_enabled),
                            id
                        ],
                    )
                    .map_err(db_err)?;
                if changed == 0 {
                    return Err(CoreError::NotFound(format!("budget {id} not found")));
                }
                Ok(id)
            }
            None => {
                conn.execute(
                    "INSERT INTO budgets
                        (name, period, limit_minor, category_ids_json, account_ids_json,
                         start_at, end_at, is_enabled)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                    params![
                        name,
                        period,
                        input.limit_minor,
                        cats_json,
                        accs_json,
                        input.start_at_ms,
                        input.end_at_ms,
                        i64::from(input.is_enabled)
                    ],
                )
                .map_err(db_err)?;
                Ok(conn.last_insert_rowid())
            }
        })
    })
}

pub fn delete_budget(id: i64) -> Result<(), String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let changed = conn
                .execute("DELETE FROM budgets WHERE id = ?1", params![id])
                .map_err(db_err)?;
            if changed == 0 {
                return Err(CoreError::NotFound(format!("budget {id} not found")));
            }
            Ok(())
        })
    })
}

pub fn list_goals(now_ms: i64) -> Result<Vec<GoalProgressDto>, String> {
    with_db(|database| {
        let progress = plan::compute_goal_progress(database, now_ms)?;
        let meta = database.with_conn(|conn| {
            let mut stmt = conn
                .prepare("SELECT id, target_date, linked_account_id, icon_key, color_hex FROM goals")
                .map_err(db_err)?;
            let rows = stmt
                .query_map([], |r| {
                    Ok((
                        r.get::<_, i64>(0)?,
                        r.get::<_, Option<i64>>(1)?,
                        r.get::<_, Option<i64>>(2)?,
                        r.get::<_, Option<String>>(3)?,
                        r.get::<_, Option<String>>(4)?,
                    ))
                })
                .map_err(db_err)?;
            let mut map: HashMap<i64, (Option<i64>, Option<i64>, Option<String>, Option<String>)> =
                HashMap::new();
            for row in rows {
                let (id, target_date, linked_account_id, icon_key, color_hex) =
                    row.map_err(db_err)?;
                map.insert(id, (target_date, linked_account_id, icon_key, color_hex));
            }
            Ok(map)
        })?;

        Ok(progress
            .into_iter()
            .map(|g| {
                let (target_date_ms, linked_account_id, icon_key, color_hex) =
                    meta.get(&g.goal_id).cloned().unwrap_or_default();
                GoalProgressDto {
                    goal_id: g.goal_id,
                    name: g.name,
                    target_minor: g.target_minor,
                    current_minor: g.current_minor,
                    percent: g.percent,
                    required_monthly_minor: g.required_monthly_minor,
                    is_completed: g.is_completed,
                    target_date_ms,
                    linked_account_id,
                    icon_key,
                    color_hex,
                }
            })
            .collect())
    })
}

pub fn upsert_goal(input: GoalUpsertDto) -> Result<i64, String> {
    let name = input.name.trim();
    if name.is_empty() {
        return Err("goal name must not be empty".to_string());
    }
    if input.target_minor <= 0 {
        return Err("target_minor must be positive".to_string());
    }
    if input.current_minor < 0 {
        return Err("current_minor cannot be negative".to_string());
    }
    let icon_key = normalize_opt(input.icon_key.as_deref());
    let color_hex = normalize_opt(input.color_hex.as_deref());

    with_db(|database| {
        database.with_conn(|conn| match input.id {
            Some(id) => {
                let changed = conn
                    .execute(
                        "UPDATE goals
                         SET name = ?1, target_minor = ?2, current_minor = ?3,
                             target_date = ?4, linked_account_id = ?5,
                             icon_key = ?6, color_hex = ?7, is_completed = ?8
                         WHERE id = ?9",
                        params![
                            name,
                            input.target_minor,
                            input.current_minor,
                            input.target_date_ms,
                            input.linked_account_id,
                            icon_key,
                            color_hex,
                            i64::from(input.is_completed),
                            id
                        ],
                    )
                    .map_err(db_err)?;
                if changed == 0 {
                    return Err(CoreError::NotFound(format!("goal {id} not found")));
                }
                Ok(id)
            }
            None => {
                conn.execute(
                    "INSERT INTO goals
                        (name, target_minor, current_minor, target_date,
                         linked_account_id, icon_key, color_hex, is_completed)
                     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                    params![
                        name,
                        input.target_minor,
                        input.current_minor,
                        input.target_date_ms,
                        input.linked_account_id,
                        icon_key,
                        color_hex,
                        i64::from(input.is_completed)
                    ],
                )
                .map_err(db_err)?;
                Ok(conn.last_insert_rowid())
            }
        })
    })
}

pub fn add_goal_contribution(
    goal_id: i64,
    amount_minor: i64,
    note: Option<String>,
    created_at_ms: i64,
) -> Result<(), String> {
    with_db(|database| {
        plan::add_goal_contribution(
            database,
            goal_id,
            amount_minor,
            normalize_opt(note.as_deref()),
            created_at_ms,
        )
    })
}

pub fn delete_goal(id: i64) -> Result<(), String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let changed = conn
                .execute("DELETE FROM goals WHERE id = ?1", params![id])
                .map_err(db_err)?;
            if changed == 0 {
                return Err(CoreError::NotFound(format!("goal {id} not found")));
            }
            Ok(())
        })
    })
}

// ---------------------------------------------------------------------------
// Settings
// ---------------------------------------------------------------------------

pub fn get_settings() -> Result<Vec<SettingEntryDto>, String> {
    with_db(|database| {
        database.with_conn(|conn| {
            let mut stmt = conn
                .prepare("SELECT key, value_json FROM settings ORDER BY key ASC")
                .map_err(db_err)?;
            let rows = stmt
                .query_map([], |r| {
                    Ok(SettingEntryDto {
                        key: r.get(0)?,
                        value_json: r.get(1)?,
                    })
                })
                .map_err(db_err)?;
            rows.collect::<Result<Vec<_>, _>>().map_err(db_err)
        })
    })
}

pub fn set_setting(key: String, value_json: String) -> Result<(), String> {
    let trimmed_key = key.trim();
    if trimmed_key.is_empty() {
        return Err("setting key must not be empty".to_string());
    }
    if trimmed_key == "ignored_senders" {
        serde_json::from_str::<Vec<String>>(&value_json)
            .map_err(|e| format!("ignored_senders must be a JSON array of strings: {e}"))?;
    } else {
        serde_json::from_str::<serde_json::Value>(&value_json)
            .map_err(|e| format!("value_json is not valid JSON: {e}"))?;
    }
    with_db(|database| {
        database.with_conn(|conn| {
            conn.execute(
                "INSERT OR REPLACE INTO settings (key, value_json) VALUES (?1, ?2)",
                params![trimmed_key, value_json],
            )
            .map_err(db_err)?;
            Ok(())
        })
    })
}

// ---------------------------------------------------------------------------
// Internal helpers
// ---------------------------------------------------------------------------

fn hash_key(key: &[u8]) -> [u8; 32] {
    let mut hasher = Sha256::new();
    hasher.update(key);
    hasher.finalize().into()
}

fn with_db<T>(f: impl FnOnce(&Database) -> Result<T, CoreError>) -> Result<T, String> {
    let guard = DB
        .lock()
        .map_err(|_| "database mutex poisoned".to_string())?;
    let active = guard
        .as_ref()
        .ok_or_else(|| "database is not initialized".to_string())?;
    f(&active.database).map_err(|e| e.to_string())
}

fn db_err(e: rusqlite::Error) -> CoreError {
    CoreError::Db(e.to_string())
}

fn to_u32(val: usize) -> u32 {
    u32::try_from(val).unwrap_or(u32::MAX)
}

fn normalize_opt(s: Option<&str>) -> Option<&str> {
    s.map(str::trim).filter(|v| !v.is_empty())
}

fn query_accounts(database: &Database, include_archived: bool) -> Result<Vec<AccountDto>, CoreError> {
    database.with_conn(|conn| {
        let sql = if include_archived {
            "SELECT id, bank_key, name, account_hint, account_type, balance_minor,
                    balance_updated_at, color_hex, is_archived, merged_into_id
             FROM accounts
             ORDER BY is_archived ASC, id ASC"
        } else {
            "SELECT id, bank_key, name, account_hint, account_type, balance_minor,
                    balance_updated_at, color_hex, is_archived, merged_into_id
             FROM accounts
             WHERE is_archived = 0
             ORDER BY id ASC"
        };
        let mut stmt = conn.prepare(sql).map_err(db_err)?;
        let rows = stmt
            .query_map([], |r| {
                Ok(AccountDto {
                    id: r.get(0)?,
                    bank_key: r.get(1)?,
                    name: r.get(2)?,
                    account_hint: r.get(3)?,
                    account_type: r.get(4)?,
                    balance_minor: r.get(5)?,
                    balance_updated_at_ms: r.get(6)?,
                    color_hex: r.get(7)?,
                    is_archived: r.get::<_, i64>(8)? != 0,
                    merged_into_id: r.get(9)?,
                })
            })
            .map_err(db_err)?;
        rows.collect::<Result<Vec<_>, _>>().map_err(db_err)
    })
}

fn ledger_row_to_dto(row: LedgerRow) -> LedgerRowDto {
    LedgerRowDto {
        id: row.id,
        account_id: row.account_id,
        account_name: row.account_name,
        direction: row.direction.as_str().to_string(),
        amount_minor: row.amount_minor,
        merchant: row.merchant,
        raw_merchant: row.raw_merchant,
        category_id: row.category_id,
        category_name: row.category_name,
        labels: row.labels,
        balance_after_minor: row.balance_after_minor,
        occurred_at_ms: row.occurred_at_ms,
        source: row.source,
        transfer_pair_id: row.transfer_pair_id,
        subscription_id: row.subscription_id,
        notes: row.notes,
        is_excluded: row.is_excluded,
    }
}

fn filter_from_dto(dto: LedgerFilterDto) -> Result<LedgerFilter, CoreError> {
    let direction = match normalize_opt(dto.direction.as_deref()) {
        Some(raw) => Some(Direction::from_str(raw)?),
        None => None,
    };
    Ok(LedgerFilter {
        account_id: dto.account_id,
        category_id: dto.category_id,
        direction,
        search: dto.search,
        from_ms: dto.from_ms,
        to_ms: dto.to_ms,
        uncategorized_only: dto.uncategorized_only,
        limit: dto.limit,
        offset: dto.offset,
    })
}

fn parse_span_assignments(dtos: &[SpanAssignmentDto]) -> Result<Vec<SpanAssignment>, CoreError> {
    dtos.iter()
        .map(|s| {
            let role = match s.role.trim().to_ascii_lowercase().as_str() {
                "amount" => FieldRole::Amount,
                "merchant" => FieldRole::Merchant,
                "account" => FieldRole::Account,
                "balance" => FieldRole::Balance,
                "date" => FieldRole::Date,
                "ignore" => FieldRole::Ignore,
                other => return Err(CoreError::Parse(format!("unknown field role: {other}"))),
            };
            Ok(SpanAssignment {
                start: s.start as usize,
                end: s.end as usize,
                role,
            })
        })
        .collect()
}

fn field_role_as_str(role: FieldRole) -> &'static str {
    match role {
        FieldRole::Amount => "amount",
        FieldRole::Merchant => "merchant",
        FieldRole::Account => "account",
        FieldRole::Balance => "balance",
        FieldRole::Date => "date",
        FieldRole::Ignore => "ignore",
    }
}

fn validate_account_type(raw: &str) -> Result<&'static str, CoreError> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "savings" => Ok("savings"),
        "current" => Ok("current"),
        "cash" => Ok("cash"),
        other => Err(CoreError::InvalidInput(format!(
            "invalid account_type '{other}': expected savings, current, or cash"
        ))),
    }
}

fn validate_subscription_status(raw: &str) -> Result<&'static str, CoreError> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "candidate" => Ok("candidate"),
        "active" => Ok("active"),
        "paused" => Ok("paused"),
        "dismissed" => Ok("dismissed"),
        other => Err(CoreError::InvalidInput(format!(
            "invalid subscription status '{other}'"
        ))),
    }
}

fn validate_budget_period(raw: &str) -> Result<&'static str, CoreError> {
    match raw.trim().to_ascii_lowercase().as_str() {
        "weekly" => Ok("weekly"),
        "monthly" => Ok("monthly"),
        "one_off" => Ok("one_off"),
        other => Err(CoreError::InvalidInput(format!(
            "invalid budget period '{other}'"
        ))),
    }
}

fn slst_day_bounds(now_ms: i64) -> Result<(i64, i64, String), CoreError> {
    let slst = FixedOffset::east_opt(SLST_OFFSET_SECS)
        .ok_or_else(|| CoreError::Db("invalid SLST timezone offset".to_string()))?;
    let dt = DateTime::from_timestamp_millis(now_ms)
        .ok_or_else(|| CoreError::InvalidInput(format!("invalid timestamp ms: {now_ms}")))?
        .with_timezone(&slst);
    let today = dt.date_naive();
    let start_ms = slst
        .from_local_datetime(&today.and_hms_opt(0, 0, 0).unwrap())
        .single()
        .map(|d| d.timestamp_millis())
        .ok_or_else(|| CoreError::Db("failed to convert SLST day start".to_string()))?;
    let end_ms = start_ms + 86_400_000 - 1;
    let slst_date = format!("{:04}-{:02}-{:02}", today.year(), today.month(), today.day());
    Ok((start_ms, end_ms, slst_date))
}

fn slst_month_bounds(now_ms: i64) -> Result<(i64, i64), CoreError> {
    let slst = FixedOffset::east_opt(SLST_OFFSET_SECS)
        .ok_or_else(|| CoreError::Db("invalid SLST timezone offset".to_string()))?;
    let dt = DateTime::from_timestamp_millis(now_ms)
        .ok_or_else(|| CoreError::InvalidInput(format!("invalid timestamp ms: {now_ms}")))?
        .with_timezone(&slst);
    let today = dt.date_naive();
    let start = NaiveDate::from_ymd_opt(today.year(), today.month(), 1)
        .ok_or_else(|| CoreError::Db("invalid month start date".to_string()))?;
    let (ny, nm) = if today.month() == 12 {
        (today.year() + 1, 1)
    } else {
        (today.year(), today.month() + 1)
    };
    let end_excl = NaiveDate::from_ymd_opt(ny, nm, 1)
        .ok_or_else(|| CoreError::Db("invalid next month start date".to_string()))?;
    let start_ms = slst
        .from_local_datetime(&start.and_hms_opt(0, 0, 0).unwrap())
        .single()
        .map(|d| d.timestamp_millis())
        .ok_or_else(|| CoreError::Db("failed to convert SLST month start".to_string()))?;
    let end_ms = slst
        .from_local_datetime(&end_excl.and_hms_opt(0, 0, 0).unwrap())
        .single()
        .map(|d| d.timestamp_millis() - 1)
        .ok_or_else(|| CoreError::Db("failed to convert SLST month end".to_string()))?;
    Ok((start_ms, end_ms))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ping_returns_ok() {
        assert_eq!(ping(), "moneyyyy_core ok");
    }

    #[test]
    fn sqlite3mc_cipher_and_key_active() {
        let path = std::env::temp_dir().join(format!("moneyyyy_mc_{}.db", std::process::id()));
        let _ = std::fs::remove_file(&path);
        {
            let conn = rusqlite::Connection::open(&path).unwrap();
            let cipher: String = conn
                .query_row("PRAGMA cipher;", [], |row| row.get(0))
                .unwrap();
            assert!(!cipher.is_empty(), "expected active sqlite3mc cipher");
            conn.execute_batch(
                "PRAGMA key = \"x'00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff'\";
                 CREATE TABLE t(x INTEGER);
                 INSERT INTO t VALUES (42);",
            )
            .unwrap();
        }
        {
            let wrong = rusqlite::Connection::open(&path).unwrap();
            wrong
                .execute_batch(
                    "PRAGMA key = \"x'ffeeddccbbaa99887766554433221100ffeeddccbbaa99887766554433221100'\";",
                )
                .unwrap();
            assert!(wrong.query_row("SELECT x FROM t;", [], |r| r.get::<_, i64>(0)).is_err());
        }
        {
            let right = rusqlite::Connection::open(&path).unwrap();
            right
                .execute_batch(
                    "PRAGMA key = \"x'00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff'\";",
                )
                .unwrap();
            let v: i64 = right.query_row("SELECT x FROM t;", [], |r| r.get(0)).unwrap();
            assert_eq!(v, 42);
        }
        let _ = std::fs::remove_file(&path);
    }
}
