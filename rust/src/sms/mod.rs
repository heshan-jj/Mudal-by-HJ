pub mod autoguess;
pub mod builtins;
pub mod compiler;
pub mod filter;
pub mod ingest;
pub mod template;

use std::str::FromStr;

use serde::{Deserialize, Serialize};

use crate::error::CoreError;

pub use autoguess::{auto_guess_sms, tokenize_sms, AutoGuessResult, FieldRole, SpanAssignment, TokenSpan};
pub use builtins::seed_builtin_templates;
pub use compiler::{
    compile_template_from_spans, preview_template_matches, save_template_and_backfill,
    TemplateSaveResult,
};
pub use filter::{compute_sms_hash, is_candidate_bank_sms, parse_lkr_minor};
pub use ingest::{ingest_sms_batch, ingest_sms_batch_detailed};
pub(crate) use ingest::insert_parsed_transaction;
pub use template::{compile_anchors, match_template, SlotKind, TemplatePart};

/// Raw SMS message received from live capture or inbox rescan.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct RawSms {
    pub sender: String,
    pub body: String,
    pub received_at_ms: i64,
}

/// Transaction direction extracted from or assigned to a template.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Direction {
    Expense,
    Income,
    Transfer,
}

impl Direction {
    pub fn as_str(&self) -> &'static str {
        match self {
            Direction::Expense => "expense",
            Direction::Income => "income",
            Direction::Transfer => "transfer",
        }
    }
}

impl FromStr for Direction {
    type Err = CoreError;

    fn from_str(s: &str) -> Result<Self, Self::Err> {
        match s.trim().to_ascii_lowercase().as_str() {
            "expense" => Ok(Direction::Expense),
            "income" => Ok(Direction::Income),
            "transfer" => Ok(Direction::Transfer),
            other => Err(CoreError::Parse(format!("unknown direction: {other}"))),
        }
    }
}

/// Declarative SMS parsing template stored in `sms_templates`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct SmsTemplate {
    pub id: i64,
    pub sender_pattern: String,
    pub name: String,
    pub direction: Direction,
    pub anchors_json: String,
    pub regex_override: Option<String>,
    pub priority: i32,
    pub is_builtin: bool,
    pub is_enabled: bool,
    pub sample_body: String,
}

/// Structured transaction fields extracted from a bank SMS.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ParsedSms {
    pub direction: Direction,
    pub amount_minor: i64,
    pub account_hint: Option<String>,
    pub merchant_raw: Option<String>,
    pub balance_after_minor: Option<i64>,
    pub occurred_at_ms: i64,
    pub template_id: Option<i64>,
}

/// Summary counts returned by [`ingest_sms_batch`].
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct IngestReport {
    pub parsed: usize,
    pub queued_unparsed: usize,
    pub ignored: usize,
    pub duplicates: usize,
}

/// Newly inserted transaction metadata returned by [`ingest_sms_batch_detailed`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct InsertedTxInfo {
    pub id: i64,
    pub received_at_ms: i64,
}

/// Summary counts plus newly inserted transaction IDs returned by [`ingest_sms_batch_detailed`].
#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct IngestBatchDetail {
    pub report: IngestReport,
    pub inserted: Vec<InsertedTxInfo>,
}
