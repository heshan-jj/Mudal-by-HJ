# Bulk Rules & Subscription Category Sync — Design Spec

**Date:** 2026-12-24
**Status:** Ready for approval

## Intent & Why

Today, transaction classification and subscription detection in Moneyyyy only affect future incoming SMS or remain disconnected from transaction categories:
1. Enabling **"Always sort ..."** in [tx_editor_sheet.dart](../../../lib/features/transactions/tx_editor_sheet.dart) creates/updates a rule in `rules` for **future SMS only**, leaving all existing transactions from that merchant unchanged. Similarly, creating, editing, or toggling rules in [auto_rules_screen.dart](../../../lib/features/rules/auto_rules_screen.dart) has no retroactive effect and no way to re-apply rules to past transactions.
2. When `detect_subscription_candidates` ([detect.rs](../../../rust/src/subs/detect.rs)) detects a recurring merchant, it copies `latest.category_id` onto `subscriptions` instead of moving recurring charges into the **Subscriptions** category, and `transactions.subscription_id` ([schema.sql](../../../rust/src/db/schema.sql)) is never written anywhere.
3. The **"Needs category"** filter chip in [txns_screen.dart](../../../lib/features/transactions/txns_screen.dart) queries `t.category_id IS NULL` ([query.rs](../../../rust/src/db/query.rs)), missing every SMS that `classify_transaction` assigned to the seeded `"Uncategorized"` category ID, while [tx_editor_sheet.dart](../../../lib/features/transactions/tx_editor_sheet.dart) lists both `null` and the DB `"Uncategorized"` category in its picker.

This design unifies rule evaluation and subscription categorization inside Rust with explicit `category_source` provenance so rules and subscriptions apply retroactively as well as prospectively, manual edits and `raw_sms`-matched rows are never silently overwritten, bulk changes preview & confirm first, and `"Needs category"` works reliably.

## Goals, Non-Goals & Anti-Goals

### Goals
- Track how each transaction got its category via a `category_source` column (`manual`, `rule`, `raw_sms`, `subscription`, `auto`) so bulk rule runs and background subscription detection never overwrite deliberate `manual` edits or un-rematchable `raw_sms`-rule results.
- Preview the exact affected count and ask for confirmation before applying bulk changes—both when saving **"Always sort ..."** (if other transactions will change) and when running **"Apply to existing"** or **"Re-apply all"** in **Auto-sort rules**.
- Inform the user in a SnackBar when a higher-priority enabled rule blocks their newly saved rule from changing existing transactions.
- Automatically assign newly detected (`candidate`) and tracked (`active`) subscriptions to **Subscriptions** (unless overridden by an explicit user rule, `manual` edit, or `raw_sms` rule), link `transactions.subscription_id`, and classify future matching SMS the same way (including when a rule renames a merchant).
- Cleanly unlink `subscription_id` and restore natural categories when a subscription candidate is dismissed (clearing all linked rows *before* reclassifying any).
- Fix `uncategorized_only` filtering in `query_ledger` and remove the duplicate `"Uncategorized"` option in `TxEditorSheet`.

### Non-Goals
- Changing subscription cadence tolerance (`match_cadence`) or adding auto-categorization/transfer pairing to manual transaction creation.
- Multi-select bulk editing UI in Activity.
- Exposing transaction `labels` editing/filtering or rule `min_amount_minor` / `max_amount_minor` inputs in UI.
- Creating `subscriptions` rows automatically from a single manually categorized transaction.

### Anti-Goals
- Generating hidden or visible system rows inside `rules` for detected subscriptions.
- Silently overwriting `manual` edits, `raw_sms`-matched transactions, or linked transfer pairs (`transfer_pair_id IS NOT NULL` / `direction = 'transfer'`).
- Overwriting the single transaction the user just edited (`exclude_tx_id`) during **"Always sort ..."** bulk apply.

## Constraints & Context

- **Precedence:** Enabled user `rules` (`priority DESC, id DESC`) always take precedence over auto-detected subscriptions (e.g., a user rule `Dialog -> Telecom` stays `Telecom` even if bills repeat monthly).
- **Privacy / schema constraint:** `transactions` does not persist raw SMS bodies (`raw_sms`), and stores `accounts.bank_key` rather than the raw SMS `sender`. Storing `category_source = 'raw_sms'` when a `match_field = 'raw_sms'` rule assigns a category protects those rows from being downgraded by lower-priority rules or subscriptions during retroactive re-runs.
- **Database migration:** Increment `CURRENT_SCHEMA_VERSION` from `1` to `2` in [db/mod.rs](../../../rust/src/db/mod.rs) and update [schema.sql](../../../rust/src/db/schema.sql) for fresh databases.

## Approaches Considered

1. **Approach 1 (Chosen): Unified Rust Classification & Sync Pipeline with `category_source` Provenance**
   - Add `category_source` to `transactions`, integrate non-dismissed `subscriptions` into `classify_transaction_with_sub`, provide dry-run previews (`dry_run: bool`) for bulk rule application, and sync `subscription_id` + `category_id` while protecting `manual` and `raw_sms` rows.
   - *Pros:* Single source of truth across past rows, live SMS ingestion, and real-time notifications; safe against silent overwrites; clean dismiss rollback.
   - *Trade-off:* Adds one idempotent schema migration (v1 → v2) and FRB codegen regeneration.
2. **Approach 2 (Rejected): Auto-Generated `rules` Rows + Standalone SQL Updates**
   - *Rejected because:* Pollutes **Auto-sort rules**, duplicates rule matching in SQL, and risks drift on dismiss or transfer unlinks.

## Architecture & Behavior

### 1. Schema Migration & `category_source` (`rust/src/db/schema.sql`, `rust/src/db/mod.rs`)

- Add column to `transactions`:
  `category_source TEXT NOT NULL DEFAULT 'auto' CHECK (category_source IN ('manual', 'rule', 'raw_sms', 'subscription', 'auto'))`
- In `run_migrations` (`CURRENT_SCHEMA_VERSION = 2`):
  - If `user_version < 2` and `category_source` does not yet exist on `transactions` (via `PRAGMA table_info(transactions)`), run:
    1. `ALTER TABLE transactions ADD COLUMN category_source TEXT NOT NULL DEFAULT 'auto' CHECK (category_source IN ('manual', 'rule', 'raw_sms', 'subscription', 'auto'));`
    2. Backfill existing manual categorizations:
       `UPDATE transactions SET category_source = 'manual' WHERE source = 'manual' AND category_id IS NOT NULL AND category_id != (SELECT id FROM categories WHERE name = 'Uncategorized' LIMIT 1);`
  - Set `PRAGMA user_version = 2`.
- **When `category_source` is set:**
  - `upsert_manual_transaction`: `'manual'` when `category_id` is non-null and not `"Uncategorized"`, otherwise `'auto'`.
  - `update_transaction`:
    - When `save_merchant_rule == true`: `'rule'` on `input.id`.
    - When `save_merchant_rule == false` and the user changed `category_id` (or edited a non-transfer row with a non-null, non-`"Uncategorized"` category): `'manual'` (or `'auto'` if reset to `"Uncategorized"`). Note: preserve existing `category_source` if only non-category fields (date, notes, amount) are edited without changing `category_id`!
  - `insert_parsed_transaction` & `reapply` / `detect_subscription_candidates`: `'raw_sms'` if a `raw_sms`-field rule set the category, `'rule'` if a `merchant`/`sender` rule set it, `'subscription'` if a subscription set it, `'auto'` otherwise.

### 2. Unified Classification Precedence (`rust/src/classify/rules.rs`)

Update `classify_transaction` and add `classify_transaction_with_meta(...) -> Result<DetailedClassification, CoreError>` (returning `category_id`, `merchant`, `labels`, `subscription_id: Option<i64>`, `category_source: &'static str`, `matched_rule_id: Option<i64>`, `matched_rule_name: Option<String>`):
1. **Enabled user `rules`** (`ORDER BY priority DESC, id DESC`):
   - First matching rule with `set_category_id` sets `category_id`, `matched_rule_id`, `matched_rule_name`, and `category_source` (`"raw_sms"` if that rule's `match_field == "raw_sms"`, else `"rule"`).
   - First matching rule with non-empty `set_merchant` sets `merchant`.
   - All matching rules append unique `add_labels`.
   - For `match_field = 'merchant'`, match pattern case-insensitively against `merchant_norm` (and when running retroactively on existing DB rows, against `t.merchant`, `t.raw_merchant`, and `normalize_merchant(t.raw_merchant)` so renamed merchants stay matched).
2. **Non-dismissed `subscriptions` (`status IN ('candidate', 'active')`):**
   - For `Direction::Expense`, look up `subscriptions` where `merchant_key = LOWER(TRIM(effective_merchant))` (checking `classification.merchant`, `merchant_norm`, and normalized `raw_merchant` so rule-renamed merchants still link) and `status IN ('candidate', 'active')` (`ORDER BY CASE status WHEN 'active' THEN 0 ELSE 1 END, id ASC LIMIT 1`).
   - Whenever found, set `subscription_id = Some(sub.id)` independently of user rules.
   - Only when no matching enabled rule already set `category_id`, set `category_id = sub.category_id.or_else(|| lookup_category_id(conn, "Subscriptions"))` and `category_source = "subscription"`.
3. **Learned habit (`lookup_learned_category`)** → **built-in keyword dictionary** → **`"Uncategorized"` category ID** (`category_source = "auto"`).

`insert_parsed_transaction` ([sms/ingest.rs](../../../rust/src/sms/ingest.rs)) writes `subscription_id` and `category_source` returned by `classify_transaction_with_meta`.

### 3. Retroactive / Bulk Rule Application with Dry-Run Preview (`rust/src/classify/rules.rs`, `rust/src/api/mod.rs`)

- **Targeted single-rule bulk apply (`apply_rule_to_existing(conn, rule_id, exclude_tx_id: Option<i64>, dry_run: bool) -> Result<ApplyRuleResult, CoreError>`):**
  - Returns `ApplyRuleResult { updated_count: u32, blocked_by_rule_name: Option<String> }`.
  - Loads `rule_id`. If `!rule.is_enabled` or `rule.match_field == "raw_sms"`, returns `0` / `None`.
  - Scans transactions where `transfer_pair_id IS NULL AND direction != 'transfer'` AND (`exclude_tx_id` is `None` or `id != exclude_tx_id`) AND `category_source NOT IN ('manual', 'raw_sms')`.
  - For each row matching `rule_id`:
    - Evaluate all enabled rules (`priority DESC, id DESC`).
    - If a higher-priority enabled rule sets a different `category_id` (blocking `rule_id`), record its name in `blocked_by_rule_name` (if not already set) and apply the winning rule only if it actually changes the row; if `rule_id` wins (or sets merchant/labels), compute target `category_id`, `merchant`, merged `labels_json`, and `category_source = "rule"`.
    - Count rows where `category_id`, `merchant`, `labels_json`, or `category_source` would change; if `!dry_run`, execute the `UPDATE`.
- **Global re-apply (`reapply_all_rules(conn, dry_run: bool) -> Result<u32, CoreError>`):**
  - Scans non-transfer rows where `category_source NOT IN ('manual', 'raw_sms')`.
  - Evaluates enabled `rules` + non-dismissed `subscriptions` (`classify_transaction_with_meta`), merging matched rule labels into existing `labels_json`.
  - Preserves existing `subscription_id` links for `paused` subscriptions (unless overridden by a higher-priority rule's category/merchant).
  - If *no* rule or subscription matches, built-in keywords/learned habit only fill rows whose current category is `NULL` or `"Uncategorized"`.
  - Counts changed rows; if `!dry_run`, writes updates.
- **API updates (`rust/src/api/mod.rs`):**
  - Add DTOs:
    - `TxUpdateResultDto { pub updated_count: u32, pub blocked_by_rule_name: Option<String> }`
    - `ApplyRuleResultDto { pub updated_count: u32, pub blocked_by_rule_name: Option<String> }`
  - `update_transaction(input: TxUpdateDto) -> Result<TxUpdateResultDto, String>`:
    - Updates `input.id` (setting `category_source` to `'rule'` when `save_merchant_rule` is `true`, or `'manual'`/`'auto'` when category changed).
    - When `input.save_merchant_rule` is `true`, creates/updates the rule and calls `apply_rule_to_existing(&tx, rule_id, Some(input.id), false)` so `input.id` is never reverted by a higher-priority rule, returning `TxUpdateResultDto`.
  - Add FRB-exposed functions:
    - `preview_merchant_rule_matches(tx_id: i64, direction: String, category_id: Option<i64>, merchant: String) -> Result<ApplyRuleResultDto, String>` (previews how many *other* non-transfer, non-`manual`/non-`raw_sms` rows would change if `"Always sort"` saves a rule for this tx, plus any `blocked_by_rule_name`!)
    - `apply_rule_to_existing(rule_id: i64, dry_run: bool) -> Result<ApplyRuleResultDto, String>`
    - `reapply_all_rules(dry_run: bool) -> Result<u32, String>`

### 4. Subscription ↔ `Subscriptions` Category Sync (`rust/src/subs/detect.rs`, `rust/src/api/mod.rs`)

- **`detect_subscription_candidates(db)`:**
  - Ensure `subscriptions_cat_id = lookup_category_id(conn, "Subscriptions")`.
  - When inserting a new `candidate` subscription, store `category_id = subscriptions_cat_id`. Backfill `category_id = subscriptions_cat_id` if an existing `candidate` has `NULL`.
  - Match unlinked non-excluded expense rows (`direction = 'expense' AND is_excluded = 0 AND transfer_pair_id IS NULL AND subscription_id IS NULL`) where `LOWER(TRIM(t.merchant)) = sub.merchant_key OR LOWER(TRIM(normalize_merchant(COALESCE(t.raw_merchant, '')))) = sub.merchant_key`:
    - Set `subscription_id = sub.id`.
    - Only when `category_source NOT IN ('manual', 'raw_sms', 'rule')` and no enabled explicit user `rule` overrides `category_id`: set `category_id = sub.category_id.or(subscriptions_cat_id)` and `category_source = 'subscription'`.
- **Tracking / Editing / Dismissing (`upsert_subscription`, `set_subscription_status`):**
  - `upsert_subscription`: default `category_id` to `subscriptions_cat_id` when `None` and `status != "dismissed"`; if `"dismissed"`, run dismiss flow; if `status IN ("candidate", "active")`, sync unlinked matching rows (plus rows already linked to `sub.id` whose `category_source == 'subscription'` if `category_id` changed, never touching `manual`/`raw_sms`/`rule` rows).
  - `set_subscription_status(id, status)`:
    - `"active"`: default `category_id` to `subscriptions_cat_id` if `NULL`, and sync unlinked matching rows (preserving `manual`/`raw_sms`/rule-categorized rows).
    - `"dismissed"`:
      1. Set `subscriptions.status = 'dismissed'`.
      2. Collect all `affected_ids` where `subscription_id = id`.
      3. **Clear ALL linked rows first** in SQL before reclassifying any:
         - On rows where `category_source = 'subscription'` (or `category_id = sub.category_id` and `category_source != 'manual'`): set `subscription_id = NULL, category_id = NULL, category_source = 'auto'`.
         - On any remaining rows (`category_source IN ('manual', 'raw_sms', 'rule')`): set `subscription_id = NULL` only (leaving their category intact).
      4. **After all rows are cleared**, re-run `classify_transaction_with_meta` on each cleared row (`transfer_pair_id IS NULL AND direction != 'transfer' AND category_source = 'auto'`) so each restores its natural rule, learned habit, built-in keyword, or `"Uncategorized"` without sibling rows leaking `"Subscriptions"`.

### 5. Uncategorized Filter & Picker Fix (`rust/src/db/query.rs`, `lib/features/transactions/tx_editor_sheet.dart`)

- `query_ledger` (`uncategorized_only`): `AND (t.category_id IS NULL OR c.name = 'Uncategorized')`.
- `TxEditorSheet`: display the seeded `"Uncategorized"` category once (mapping `_categoryId == null` to `"Uncategorized"` ID when present, and keeping a single fallback `null` option only when `"Uncategorized"` is missing from `categories`). Disable `"Always sort ..."` whenever `"Uncategorized"` / `null` is selected, and reject `save_merchant_rule == true` for `"Uncategorized"` in `api::update_transaction`.

### 6. Flutter UI & Preview/Confirm Flows (`lib/`)

- **`MoneyRepository` (`lib/state/app_state.dart`):**
  - `updateTransaction` returns `Future<TxUpdateResultDto>`.
  - Add `previewMerchantRuleMatches(int txId, String direction, int? categoryId, String merchant)` (`Future<ApplyRuleResultDto>`), `applyRuleToExisting(int ruleId, {required bool dryRun})` (`Future<ApplyRuleResultDto>`), and `reapplyAllRules({required bool dryRun})` (`Future<int>`).
- **`TxEditorSheet` (`lib/features/transactions/tx_editor_sheet.dart`):**
  - Subtitle on `"Always sort ..."`: `"Auto-categorize matching past & future transactions"`.
  - When `_save()` runs with `_saveMerchantRule == true`:
    - Call `previewMerchantRuleMatches(...)` first. If `preview.updatedCount > 0`, show an `AlertDialog` (`"Also update ${preview.updatedCount} matching transaction(s)?"`, noting manual edits & transfers are untouched) before committing `updateTransaction`.
    - After saving, if `result.blockedByRuleName != null`, show SnackBar: `"Rule saved, but higher-priority rule \"${result.blockedByRuleName}\" takes precedence"`; else if `result.updatedCount > 0`, show SnackBar: `"Rule saved · updated ${result.updatedCount} other transaction(s)"`.
- **`AutoRulesScreen` (`lib/features/rules/auto_rules_screen.dart`):**
  - AppBar **"Re-apply all"** button: calls `reapplyAllRules(dryRun: true)` first; if `0`, SnackBar `"All transactions already match"`; if `> 0`, confirm dialog `"Update $count transaction(s)?"` -> `reapplyAllRules(dryRun: false)` -> `appState.refreshAll()` -> SnackBar.
  - **"Apply to existing"** action on rules (in `_RuleEditorSheet` and/or rule row menu): calls `applyRuleToExisting(id, dryRun: true)` -> if `0` (or blocked), reports via SnackBar (naming `blockedByRuleName` if blocked); if `> 0`, confirm dialog -> `applyRuleToExisting(id, dryRun: false)` -> `appState.refreshAll()` -> SnackBar.
  - When `matchField == 'raw_sms'`, show a helper note that full-SMS rules match new incoming SMS only (existing `raw_sms` matches are protected from overwrites).
- **`SubscriptionsView` (`lib/features/plan/subscriptions_view.dart`):**
  - Call `await widget.appState.refreshAll()` after `_refreshDetection()`, `_setStatus(...)`, and saving in `_SubscriptionEditorSheet`.

## What's Left to the Builder

- Exact button placement in `AutoRulesScreen` for per-rule **"Apply to existing"** (row popup menu vs. inside `_RuleEditorSheet` alongside Save) and exact dialog copy.
- Helper factoring inside `rust/src/classify/rules.rs` and `rust/src/subs/detect.rs`.

## Acceptance Criteria & Test Plan

### Acceptance Criteria
1. Editing a transaction's category manually (without `"Always sort"`) sets `category_source = 'manual'`; neither background subscription detection, `"Always sort"` bulk apply, nor **"Re-apply all"** overwrites that `manual` edit.
2. Transactions sorted by a `match_field = 'raw_sms'` rule record `category_source = 'raw_sms'` and are never overwritten by lower-priority rules or subscriptions during **"Re-apply all"** or `detect_subscription_candidates`.
3. Enabling **"Always sort ..."** in `TxEditorSheet` previews how many other transactions will change and confirms before updating; the edited transaction itself (`exclude_tx_id`) keeps the user's chosen category, and if a higher-priority rule blocks sibling rows, the SnackBar names the blocking rule.
4. **"Apply to existing"** and **"Re-apply all"** in `AutoRulesScreen` preview first, confirm before writing, skip linked transfers and `manual`/`raw_sms` rows, and report updated counts.
5. `detect_subscription_candidates` moves unlinked recurring charges (`category_source = 'auto'`) into **Subscriptions** with `subscription_id` set, continues linking & moving future SMS even when a user rule renames the merchant, and `dismissed` clears *every* linked row before reclassifying so `"Subscriptions"` never leaks back via learned habit.
6. **"Needs category"** in Activity matches both `NULL` and `"Uncategorized"` rows, and `TxEditorSheet` shows one `"Uncategorized"` option.

### Verification Plan
- **Rust (`cargo test --manifest-path rust/Cargo.toml`):**
  - Schema v1 → v2 migration adds `category_source`, backfills existing manual rows to `'manual'`, and preserves data.
  - `apply_rule_to_existing`: respects `exclude_tx_id`, skips `manual`/`raw_sms`/linked-transfer rows, respects higher-priority rules, returns `blocked_by_rule_name`, and merges `labels_json`.
  - `reapply_all_rules`: preserves `manual`, `raw_sms`, and `paused` links while updating `auto`/`rule`/`subscription` rows.
  - `detect_subscription_candidates` & `ingest_sms_batch`: sets `subscription_id` + `category_source = 'subscription'`, preserves `manual`/`raw_sms` rows, links renamed merchants (`rule` sets `set_merchant` + `category_id` while `subscription_id` still links!), and `dismissed` clears all rows before reclassifying without leaking `"Subscriptions"`.
  - `query_ledger` `uncategorized_only: true` returns both `NULL` and `"Uncategorized"` rows.
- **Flutter (`flutter analyze` & `flutter test`):**
  - `TxEditorSheet`: single `"Uncategorized"` option, preview confirmation dialog when `previewMerchantRuleMatches > 0`, and SnackBar naming `blockedByRuleName` when blocked.
  - `AutoRulesScreen`: dry-run preview → confirm → apply flow for both **"Apply to existing"** and **"Re-apply all"**.
  - `SubscriptionsView`: refreshes `AppState` on Track, Dismiss, Refresh, and Save.
