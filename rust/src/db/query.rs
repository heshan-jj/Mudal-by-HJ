use std::str::FromStr;

use rusqlite::params_from_iter;
use rusqlite::types::Value;

use crate::db::Database;
use crate::error::CoreError;
use crate::sms::Direction;

/// Shared filter criteria for ledger queries and CSV exports.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct LedgerFilter {
    pub account_id: Option<i64>,
    pub category_id: Option<i64>,
    pub direction: Option<Direction>,
    pub search: Option<String>,
    pub from_ms: Option<i64>,
    pub to_ms: Option<i64>,
    pub uncategorized_only: bool,
    pub limit: Option<u32>,
    pub offset: Option<u32>,
}

/// Denormalized transaction row joined with account and category names.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LedgerRow {
    pub id: i64,
    pub account_id: i64,
    pub account_name: String,
    pub direction: Direction,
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

/// Queries transactions matching `filter`, ordered newest first.
pub fn query_ledger(db: &Database, filter: &LedgerFilter) -> Result<Vec<LedgerRow>, CoreError> {
    let mut sql = String::from(
        "SELECT
            t.id,
            t.account_id,
            a.name,
            t.direction,
            t.amount_minor,
            t.merchant,
            t.raw_merchant,
            t.category_id,
            COALESCE(c.name, 'Uncategorized'),
            t.labels_json,
            t.balance_after_minor,
            t.occurred_at,
            t.source,
            t.transfer_pair_id,
            t.subscription_id,
            t.notes,
            t.is_excluded
         FROM transactions t
         JOIN accounts a ON a.id = t.account_id
         LEFT JOIN categories c ON c.id = t.category_id
         WHERE 1 = 1",
    );
    let mut params: Vec<Value> = Vec::new();

    if let Some(account_id) = filter.account_id {
        sql.push_str(" AND t.account_id = ?");
        params.push(Value::Integer(account_id));
    }
    if let Some(category_id) = filter.category_id {
        sql.push_str(" AND t.category_id = ?");
        params.push(Value::Integer(category_id));
    }
    if let Some(direction) = filter.direction {
        sql.push_str(" AND t.direction = ?");
        params.push(Value::Text(direction.as_str().to_string()));
    }
    if let Some(from_ms) = filter.from_ms {
        sql.push_str(" AND t.occurred_at >= ?");
        params.push(Value::Integer(from_ms));
    }
    if let Some(to_ms) = filter.to_ms {
        sql.push_str(" AND t.occurred_at <= ?");
        params.push(Value::Integer(to_ms));
    }
    if filter.uncategorized_only {
        sql.push_str(" AND (t.category_id IS NULL OR c.name = 'Uncategorized')");
    }
    if let Some(search) = filter.search.as_deref().map(str::trim).filter(|s| !s.is_empty()) {
        let pattern = format!("%{}%", escape_like(&search.to_lowercase()));
        sql.push_str(
            " AND (LOWER(t.merchant) LIKE ? ESCAPE '\\'
                OR LOWER(COALESCE(t.raw_merchant, '')) LIKE ? ESCAPE '\\'
                OR LOWER(COALESCE(t.notes, '')) LIKE ? ESCAPE '\\'
                OR LOWER(COALESCE(c.name, '')) LIKE ? ESCAPE '\\')",
        );
        for _ in 0..4 {
            params.push(Value::Text(pattern.clone()));
        }
    }

    sql.push_str(" ORDER BY t.occurred_at DESC, t.id DESC");

    match (filter.limit, filter.offset) {
        (Some(limit), Some(offset)) => {
            sql.push_str(" LIMIT ? OFFSET ?");
            params.push(Value::Integer(i64::from(limit)));
            params.push(Value::Integer(i64::from(offset)));
        }
        (Some(limit), None) => {
            sql.push_str(" LIMIT ?");
            params.push(Value::Integer(i64::from(limit)));
        }
        (None, Some(offset)) => {
            // SQLite requires a LIMIT clause whenever OFFSET is present.
            sql.push_str(" LIMIT -1 OFFSET ?");
            params.push(Value::Integer(i64::from(offset)));
        }
        (None, None) => {}
    }

    db.with_conn(|conn| {
        let mut stmt = conn
            .prepare(&sql)
            .map_err(|e| CoreError::Db(e.to_string()))?;
        let raw_rows = stmt
            .query_map(params_from_iter(params.iter()), |r| {
                Ok((
                    r.get::<_, i64>(0)?,
                    r.get::<_, i64>(1)?,
                    r.get::<_, String>(2)?,
                    r.get::<_, String>(3)?,
                    r.get::<_, i64>(4)?,
                    r.get::<_, String>(5)?,
                    r.get::<_, Option<String>>(6)?,
                    r.get::<_, Option<i64>>(7)?,
                    r.get::<_, String>(8)?,
                    r.get::<_, String>(9)?,
                    r.get::<_, Option<i64>>(10)?,
                    r.get::<_, i64>(11)?,
                    r.get::<_, String>(12)?,
                    r.get::<_, Option<String>>(13)?,
                    r.get::<_, Option<i64>>(14)?,
                    r.get::<_, Option<String>>(15)?,
                    r.get::<_, i64>(16)?,
                ))
            })
            .map_err(|e| CoreError::Db(e.to_string()))?;

        let mut rows = Vec::new();
        for item in raw_rows {
            let (
                id,
                account_id,
                account_name,
                direction_str,
                amount_minor,
                merchant,
                raw_merchant,
                category_id,
                category_name,
                labels_json,
                balance_after_minor,
                occurred_at_ms,
                source,
                transfer_pair_id,
                subscription_id,
                notes,
                is_excluded,
            ) = item.map_err(|e| CoreError::Db(e.to_string()))?;
            let direction = Direction::from_str(&direction_str)?;
            let labels: Vec<String> = serde_json::from_str(&labels_json)
                .map_err(|e| CoreError::Db(format!("invalid labels_json for tx {id}: {e}")))?;

            rows.push(LedgerRow {
                id,
                account_id,
                account_name,
                direction,
                amount_minor,
                merchant,
                raw_merchant,
                category_id,
                category_name,
                labels,
                balance_after_minor,
                occurred_at_ms,
                source,
                transfer_pair_id,
                subscription_id,
                notes,
                is_excluded: is_excluded != 0,
            });
        }
        Ok(rows)
    })
}

fn escape_like(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        if matches!(ch, '\\' | '%' | '_') {
            out.push('\\');
        }
        out.push(ch);
    }
    out
}
