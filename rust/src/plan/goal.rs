use rusqlite::{params, OptionalExtension};

use crate::db::Database;
use crate::error::CoreError;

const MS_PER_DAY: f64 = 86_400_000.0;
const AVG_DAYS_PER_MONTH: f64 = 30.4375;

/// Computed progress summary for a savings goal at a given timestamp.
#[derive(Debug, Clone, PartialEq)]
pub struct GoalProgress {
    pub goal_id: i64,
    pub name: String,
    pub target_minor: i64,
    pub current_minor: i64,
    pub percent: f64,
    pub required_monthly_minor: Option<i64>,
    pub is_completed: bool,
}

/// Inserts a contribution and updates the goal's `current_minor` and `is_completed` atomically.
pub fn add_goal_contribution(
    db: &Database,
    goal_id: i64,
    amount_minor: i64,
    note: Option<&str>,
    created_at_ms: i64,
) -> Result<(), CoreError> {
    db.with_conn(|conn| {
        let tx = conn
            .unchecked_transaction()
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let (target_minor, current_minor, linked_account_id): (i64, i64, Option<i64>) = tx
            .query_row(
                "SELECT target_minor, current_minor, linked_account_id FROM goals WHERE id = ?1",
                params![goal_id],
                |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)),
            )
            .optional()
            .map_err(|e| CoreError::Db(e.to_string()))?
            .ok_or_else(|| CoreError::NotFound(format!("goal {goal_id} not found")))?;

        tx.execute(
            "INSERT INTO goal_contributions (goal_id, amount_minor, note, created_at)
             VALUES (?1, ?2, ?3, ?4)",
            params![goal_id, amount_minor, note, created_at_ms],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

        let new_current = match linked_account_id {
            Some(account_id) => {
                // Keep persisted columns aligned with compute_goal_progress (balance + contributions).
                let balance_minor: i64 = tx
                    .query_row(
                        "SELECT balance_minor FROM accounts WHERE id = ?1",
                        params![account_id],
                        |r| r.get(0),
                    )
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                let contributions_sum: i64 = tx
                    .query_row(
                        "SELECT COALESCE(SUM(amount_minor), 0) FROM goal_contributions WHERE goal_id = ?1",
                        params![goal_id],
                        |r| r.get(0),
                    )
                    .map_err(|e| CoreError::Db(e.to_string()))?;
                balance_minor + contributions_sum
            }
            None => current_minor + amount_minor,
        };
        let is_completed = i64::from(new_current >= target_minor);
        tx.execute(
            "UPDATE goals SET current_minor = ?1, is_completed = ?2 WHERE id = ?3",
            params![new_current, is_completed, goal_id],
        )
        .map_err(|e| CoreError::Db(e.to_string()))?;

        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(())
    })
}

/// Computes progress and required monthly savings for all goals.
/// Linked goals derive `current_minor` from their account balance plus manual contributions.
pub fn compute_goal_progress(db: &Database, now_ms: i64) -> Result<Vec<GoalProgress>, CoreError> {
    db.with_conn(|conn| {
        let mut stmt = conn
            .prepare_cached(
                "SELECT
                    g.id,
                    g.name,
                    g.target_minor,
                    g.current_minor,
                    g.target_date,
                    g.linked_account_id,
                    a.balance_minor,
                    COALESCE((SELECT SUM(gc.amount_minor) FROM goal_contributions gc WHERE gc.goal_id = g.id), 0)
                 FROM goals g
                 LEFT JOIN accounts a ON a.id = g.linked_account_id
                 ORDER BY g.id ASC",
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let rows = stmt
            .query_map([], |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, String>(1)?,
                    r.get::<_, i64>(2)?,
                    r.get::<_, i64>(3)?,
                    r.get::<_, Option<i64>>(4)?,
                    r.get::<_, Option<i64>>(5)?,
                    r.get::<_, Option<i64>>(6)?,
                    r.get::<_, i64>(7)?,
                ))
            })
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let mut results = Vec::new();
        for row in rows {
            let (
                goal_id,
                name,
                target_minor,
                stored_current,
                target_date,
                linked_account_id,
                linked_balance,
                contributions_sum,
            ) = row.map_err(|e| CoreError::Db(e.to_string()))?;

            let current_minor = match (linked_account_id, linked_balance) {
                (Some(_), Some(balance)) => balance + contributions_sum,
                _ => stored_current,
            };
            let is_completed = current_minor >= target_minor;
            let percent = if target_minor <= 0 {
                100.0
            } else {
                (current_minor as f64 / target_minor as f64 * 100.0).clamp(0.0, 100.0)
            };
            let required_monthly_minor = match target_date {
                Some(target_ms) if target_ms > now_ms && current_minor < target_minor => {
                    let remaining = (target_minor - current_minor) as f64;
                    let months = ((target_ms - now_ms) as f64 / (AVG_DAYS_PER_MONTH * MS_PER_DAY)).max(1.0);
                    Some((remaining / months).ceil() as i64)
                }
                _ => None,
            };

            results.push(GoalProgress {
                goal_id,
                name,
                target_minor,
                current_minor,
                percent,
                required_monthly_minor,
                is_completed,
            });
        }
        Ok(results)
    })
}
