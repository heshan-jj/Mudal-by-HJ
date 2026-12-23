use std::collections::HashMap;
use std::str::FromStr;

use rusqlite::params;
use serde::{Deserialize, Serialize};

use crate::db::Database;
use crate::error::CoreError;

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
        let mut inserted = 0usize;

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
                    latest.category_id,
                    latest.occurred_at_ms,
                ],
            )
            .map_err(|e| CoreError::Db(e.to_string()))?;
            inserted += 1;
        }

        tx.commit().map_err(|e| CoreError::Db(e.to_string()))?;
        Ok(inserted)
    })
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
