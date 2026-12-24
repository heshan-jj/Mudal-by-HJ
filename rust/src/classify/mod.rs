pub mod accounts;
pub mod merchant;
pub mod rules;
pub mod transfers;

pub use accounts::{merge_accounts, recompute_account_balance, resolve_or_create_account};
pub use merchant::normalize_merchant;
pub use rules::{
    apply_rule_to_existing, blocking_rule_name_for_tx, classify_transaction,
    classify_transaction_with_meta, preview_rule_spec_matches, reapply_all_rules, ApplyRuleResult,
    ClassificationResult, DetailedClassification, RulePreviewSpec,
};
pub use transfers::{detect_transfer_pairs, unlink_transfer_pair};
