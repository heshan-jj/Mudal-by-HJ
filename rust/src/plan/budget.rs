use chrono::{DateTime, Datelike, Duration, FixedOffset, NaiveDate, TimeZone};
use rusqlite::params_from_iter;
use rusqlite::types::Value;

use crate::db::Database;
use crate::error::CoreError;

const SLST_OFFSET_SECS: i32 = 5 * 3600 + 30 * 60;

/// Computed spending progress for an enabled budget at a given timestamp.
#[derive(Debug, Clone, PartialEq)]
pub struct BudgetProgress {
    pub budget_id: i64,
    pub name: String,
    pub period: String,
    pub limit_minor: i64,
    pub spent_minor: i64,
    pub remaining_minor: i64,
    pub pace_ratio: f64,
    pub is_over: bool,
}

struct BudgetRow {
    id: i64,
    name: String,
    period: String,
    limit_minor: i64,
    category_ids_json: String,
    account_ids_json: String,
    start_at: Option<i64>,
    end_at: Option<i64>,
}

/// Evaluates all enabled budgets for the period containing `now_ms`.
/// Sums non-excluded expense transactions only (excluding income and transfers).
pub fn compute_budget_progress(
    db: &Database,
    now_ms: i64,
) -> Result<Vec<BudgetProgress>, CoreError> {
    let slst = FixedOffset::east_opt(SLST_OFFSET_SECS)
        .ok_or_else(|| CoreError::Db("invalid SLST timezone offset".to_string()))?;
    let now_dt = DateTime::from_timestamp_millis(now_ms)
        .ok_or_else(|| CoreError::InvalidInput(format!("invalid timestamp ms: {now_ms}")))?
        .with_timezone(&slst);
    let today = now_dt.date_naive();

    db.with_conn(|conn| {
        let budgets: Vec<BudgetRow> = {
            let mut stmt = conn
                .prepare_cached(
                    "SELECT id, name, period, limit_minor, category_ids_json, account_ids_json, start_at, end_at
                     FROM budgets
                     WHERE is_enabled = 1
                     ORDER BY id ASC",
                )
                .map_err(|e| CoreError::Db(e.to_string()))?;
            let rows = stmt
                .query_map([], |r| {
                    Ok(BudgetRow {
                        id: r.get(0)?,
                        name: r.get(1)?,
                        period: r.get(2)?,
                        limit_minor: r.get(3)?,
                        category_ids_json: r.get(4)?,
                        account_ids_json: r.get(5)?,
                        start_at: r.get(6)?,
                        end_at: r.get(7)?,
                    })
                })
                .map_err(|e| CoreError::Db(e.to_string()))?;
            rows.collect::<Result<Vec<_>, _>>()
                .map_err(|e| CoreError::Db(e.to_string()))?
        };

        let mut results = Vec::with_capacity(budgets.len());
        for budget in budgets {
            let (start_ms, end_ms) =
                period_bounds(&budget.period, today, slst, budget.start_at, budget.end_at)?;
            let category_ids: Vec<i64> = serde_json::from_str(&budget.category_ids_json)
                .map_err(|e| CoreError::Db(format!("invalid category_ids_json for budget {}: {e}", budget.id)))?;
            let account_ids: Vec<i64> = serde_json::from_str(&budget.account_ids_json)
                .map_err(|e| CoreError::Db(format!("invalid account_ids_json for budget {}: {e}", budget.id)))?;

            let mut sql = String::from(
                "SELECT COALESCE(SUM(amount_minor), 0)
                 FROM transactions
                 WHERE direction = 'expense'
                   AND is_excluded = 0
                   AND occurred_at >= ?
                   AND occurred_at <= ?",
            );
            let mut params = vec![Value::Integer(start_ms), Value::Integer(end_ms)];
            append_in_clause(&mut sql, &mut params, "category_id", &category_ids);
            append_in_clause(&mut sql, &mut params, "account_id", &account_ids);

            let spent_minor: i64 = conn
                .query_row(&sql, params_from_iter(params.iter()), |r| r.get(0))
                .map_err(|e| CoreError::Db(e.to_string()))?;

            let remaining_minor = budget.limit_minor - spent_minor;
            let is_over = spent_minor > budget.limit_minor;
            let pace_ratio = compute_pace_ratio(budget.limit_minor, spent_minor, start_ms, end_ms, now_ms);

            results.push(BudgetProgress {
                budget_id: budget.id,
                name: budget.name,
                period: budget.period,
                limit_minor: budget.limit_minor,
                spent_minor,
                remaining_minor,
                pace_ratio,
                is_over,
            });
        }
        Ok(results)
    })
}

fn period_bounds(
    period: &str,
    today: NaiveDate,
    offset: FixedOffset,
    start_at: Option<i64>,
    end_at: Option<i64>,
) -> Result<(i64, i64), CoreError> {
    match period {
        "weekly" => {
            let days_from_mon = i64::from(today.weekday().num_days_from_monday());
            let start = today - Duration::days(days_from_mon);
            let end_excl = start + Duration::days(7);
            Ok((
                start_of_day_ms(start, offset)?,
                start_of_day_ms(end_excl, offset)? - 1,
            ))
        }
        "monthly" => {
            let start = NaiveDate::from_ymd_opt(today.year(), today.month(), 1)
                .ok_or_else(|| CoreError::Db("invalid month start date".to_string()))?;
            let (next_year, next_month) = if today.month() == 12 {
                (today.year() + 1, 1)
            } else {
                (today.year(), today.month() + 1)
            };
            let end_excl = NaiveDate::from_ymd_opt(next_year, next_month, 1)
                .ok_or_else(|| CoreError::Db("invalid next month start date".to_string()))?;
            Ok((
                start_of_day_ms(start, offset)?,
                start_of_day_ms(end_excl, offset)? - 1,
            ))
        }
        "one_off" => Ok((start_at.unwrap_or(i64::MIN), end_at.unwrap_or(i64::MAX))),
        other => Err(CoreError::Parse(format!("unknown budget period: {other}"))),
    }
}

fn start_of_day_ms(date: NaiveDate, offset: FixedOffset) -> Result<i64, CoreError> {
    let naive = date
        .and_hms_opt(0, 0, 0)
        .ok_or_else(|| CoreError::Db("failed to construct start-of-day timestamp".to_string()))?;
    offset
        .from_local_datetime(&naive)
        .single()
        .map(|dt| dt.timestamp_millis())
        .ok_or_else(|| CoreError::Db("failed to apply SLST offset to budget date".to_string()))
}

fn append_in_clause(sql: &mut String, params: &mut Vec<Value>, column: &str, ids: &[i64]) {
    if ids.is_empty() {
        return;
    }
    sql.push_str(" AND ");
    sql.push_str(column);
    sql.push_str(" IN (");
    for (idx, id) in ids.iter().enumerate() {
        if idx > 0 {
            sql.push(',');
        }
        sql.push('?');
        params.push(Value::Integer(*id));
    }
    sql.push(')');
}

fn compute_pace_ratio(
    limit_minor: i64,
    spent_minor: i64,
    start_ms: i64,
    end_ms: i64,
    now_ms: i64,
) -> f64 {
    if limit_minor <= 0 || spent_minor == 0 {
        return 0.0;
    }
    let span = end_ms.saturating_sub(start_ms).saturating_add(1);
    let elapsed_fraction = if span <= 0 {
        1.0
    } else {
        (now_ms.saturating_sub(start_ms) as f64 / span as f64).clamp(0.0, 1.0)
    };
    (spent_minor as f64 / limit_minor as f64) / elapsed_fraction.max(0.01)
}
