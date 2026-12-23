use chrono::{DateTime, FixedOffset};

use crate::db::query::{query_ledger, LedgerFilter};
use crate::db::Database;
use crate::error::CoreError;

const CSV_HEADER: &str =
    "date,time,direction,amount_lkr,merchant,raw_merchant,category,labels,account,balance_after_lkr,notes,source";
const SLST_OFFSET_SECS: i32 = 5 * 3600 + 30 * 60;

/// Formats LKR minor units (cents) as an exact decimal string using pure integer arithmetic.
pub fn format_minor_lkr_decimal(minor: i64) -> String {
    let abs = i128::from(minor).unsigned_abs();
    let major = abs / 100;
    let cents = abs % 100;
    if minor < 0 {
        format!("-{major}.{cents:02}")
    } else {
        format!("{major}.{cents:02}")
    }
}

/// Exports transactions matching `filter` as RFC 4180 UTF-8 CSV with SLST (+05:30) timestamps.
pub fn export_transactions_csv(db: &Database, filter: &LedgerFilter) -> Result<String, CoreError> {
    let slst = FixedOffset::east_opt(SLST_OFFSET_SECS)
        .ok_or_else(|| CoreError::Db("invalid SLST timezone offset".to_string()))?;
    let rows = query_ledger(db, filter)?;

    let mut out = String::from(CSV_HEADER);
    out.push_str("\r\n");

    for row in rows {
        let dt = DateTime::from_timestamp_millis(row.occurred_at_ms)
            .ok_or_else(|| {
                CoreError::InvalidInput(format!("invalid timestamp ms: {}", row.occurred_at_ms))
            })?
            .with_timezone(&slst);
        let date = dt.format("%Y-%m-%d").to_string();
        let time = dt.format("%H:%M:%S").to_string();
        let amount_lkr = format_minor_lkr_decimal(row.amount_minor);
        let raw_merchant = row.raw_merchant.as_deref().unwrap_or("");
        let labels = row.labels.join(";");
        let balance_after_lkr = row
            .balance_after_minor
            .map(format_minor_lkr_decimal)
            .unwrap_or_default();
        let notes = row.notes.as_deref().unwrap_or("");

        let fields = [
            date.as_str(),
            time.as_str(),
            row.direction.as_str(),
            amount_lkr.as_str(),
            row.merchant.as_str(),
            raw_merchant,
            row.category_name.as_str(),
            labels.as_str(),
            row.account_name.as_str(),
            balance_after_lkr.as_str(),
            notes,
            row.source.as_str(),
        ];

        for (idx, field) in fields.iter().enumerate() {
            if idx > 0 {
                out.push(',');
            }
            push_csv_field(&mut out, field);
        }
        out.push_str("\r\n");
    }

    Ok(out)
}

fn push_csv_field(out: &mut String, field: &str) {
    if field.contains([',', '"', '\n', '\r']) {
        out.push('"');
        for ch in field.chars() {
            if ch == '"' {
                out.push('"');
            }
            out.push(ch);
        }
        out.push('"');
    } else {
        out.push_str(field);
    }
}
