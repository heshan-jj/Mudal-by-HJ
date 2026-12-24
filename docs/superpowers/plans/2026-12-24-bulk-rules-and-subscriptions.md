# Bulk Rules & Subscription Category Sync Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add `category_source` provenance so bulk rule application and automatic subscription categorization work retroactively and prospectively without ever silently overwriting manual edits or `raw_sms`-matched rows, with preview-and-confirm UX and a fixed `"Needs category"` filter.

**Architecture:** A v1→v2 SQLite migration adds `transactions.category_source` (`manual`, `rule`, `raw_sms`, `subscription`, `auto`). `rust/src/classify/rules.rs` becomes the single source of truth for precedence (`enabled rules` > `non-dismissed subscriptions` > `learned habit` > `built-in keywords` > `Uncategorized`), dry-run bulk previews (`apply_rule_to_existing`, `reapply_all_rules`), and `exclude_tx_id` / `blocked_by_rule_name` reporting. `rust/src/subs/detect.rs` syncs unlinked recurring charges into `Subscriptions` with `subscription_id` set and cleanly clears all linked rows before reclassifying on dismiss. Flutter wires preview→confirm dialogs in `TxEditorSheet` and `AutoRulesScreen`, removes the duplicate `"Uncategorized"` picker option, and refreshes `AppState` from `SubscriptionsView`.

**Tech Stack:** Rust (`moneyyyy_core`, `rusqlite` / `sqlite3mc`, `serde`), `flutter_rust_bridge` v2.13.0 (`flutter_rust_bridge_codegen`), Flutter / Dart Material 3 (`flutter_test`, `cargo test`), Android NDK (`scripts/build-rust-android.ps1`).

**Spec:** `docs/superpowers/specs/2026-12-24-bulk-rules-and-subscriptions-design.md`

## Global Constraints

- Never overwrite `category_source IN ('manual', 'raw_sms')` or linked transfers (`transfer_pair_id IS NOT NULL` or `direction = 'transfer'`) during bulk rule runs or background subscription detection.
- Enabled user `rules` (`priority DESC, id DESC`) always override auto-detected subscription categories, while `subscription_id` links independently for recurring tracking.
- Bulk updates from `"Always sort ..."`, **"Apply to existing"**, and **"Re-apply all"** must preview the exact count and require user confirmation when `updated_count > 0`.
- Keep all monetary values as integer minor units (`i64` / `int`); offline-only privacy model unchanged (raw SMS bodies are never persisted in `transactions`).
- On Windows PowerShell 5.1, do not chain commands with `&&` (use separate commands or `; if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }`). Both `cargo test --manifest-path rust/Cargo.toml` and `flutter test` must stay green.

## Review Focus

1. **Editing a transaction's notes/date/amount without changing `category_id`:** must preserve its existing `category_source` rather than silently marking an `'auto'`/`'rule'`/`'subscription'` row as `'manual'` (`Task 5`).
2. **Dismissing a candidate subscription with multiple linked rows:** clearing `subscription_id`/`category_id` on *every* linked row before reclassifying any prevents `lookup_learned_category` from copying `"Subscriptions"` from an uncleared sibling (`Task 4`).
3. **Rule renaming a recurring merchant (e.g., `"Netflix.com"` → `"Netflix Family"`):** matching `merchant_key` against both `merchant` and `normalize_merchant(raw_merchant)` ensures renamed transactions still link `subscription_id` (`Task 2`, `Task 4`).
4. **Saving `"Always sort ..."` when a higher-priority enabled rule matches the same merchant:** `exclude_tx_id` preserves the edited row's choice, sibling rows respect the higher-priority rule, and `blocked_by_rule_name` appears in the SnackBar (`Task 3`, `Task 5`, `Task 6`).
5. **Upgrading an existing v1 database with prior manual and SMS transactions:** v2 migration runs idempotently, backfills categorized `source = 'manual'` rows to `category_source = 'manual'`, and works cleanly on fresh databases (`Task 1`).

---

## File Structure

```text
moneyyyy/
├── rust/
│   ├── src/
│   │   ├── db/
│   │   │   ├── schema.sql                             # transactions.category_source column + CHECK constraint
│   │   │   ├── mod.rs                                 # CURRENT_SCHEMA_VERSION = 2, v1->v2 idempotent migration & backfill
│   │   │   └── query.rs                               # uncategorized_only matches NULL OR c.name = 'Uncategorized'
│   │   ├── classify/
│   │   │   ├── mod.rs                                 # Export DetailedClassification, ApplyRuleResult, bulk apply helpers
│   │   │   ├── rules.rs                               # classify_transaction_with_meta, apply_rule_to_existing, preview_rule_spec_matches, reapply_all_rules
│   │   │   └── transfers.rs                           # unlink_transfer_pair_in_tx writes subscription_id + category_source
│   │   ├── sms/
│   │   │   └── ingest.rs                              # insert_parsed_transaction writes subscription_id + category_source
│   │   ├── subs/
│   │   │   ├── mod.rs                                 # Export sync_subscription_transactions, dismiss_subscription_transactions
│   │   │   └── detect.rs                              # Default Subscriptions category, sync unlinked rows, two-phase dismiss restore
│   │   ├── api/mod.rs                                 # TxUpdateResultDto, ApplyRuleResultDto, preview/apply/reapply FRB APIs, category_source handling
│   │   └── frb_generated.rs                           # Regenerated FRB Rust glue
│   └── tests/
│       ├── db_test.rs                                 # v1->v2 migration & idempotency tests
│       ├── classify_test.rs                           # Precedence, raw_sms/manual protection, exclude_tx_id, higher-priority block, rename link
│       ├── plan_export_test.rs                        # Uncategorized query, subscription sync, dismiss restore, manual preservation
│       └── api_test.rs                                # End-to-end update_transaction, preview/apply/reapply, subscription APIs
├── lib/
│   ├── src/rust/                                      # Regenerated FRB Dart bindings
│   ├── state/app_state.dart                           # Updated MoneyRepository & RustMoneyRepository signatures
│   ├── features/
│   │   ├── transactions/tx_editor_sheet.dart          # Single Uncategorized option, preview->confirm dialog, blocked-rule SnackBar
│   │   ├── rules/auto_rules_screen.dart               # Re-apply all + Apply to existing preview->confirm flows + raw_sms hint
│   │   └── plan/subscriptions_view.dart               # appState.refreshAll() after refresh/track/dismiss/save
└── test/
    ├── core_screens_test.dart                         # Updated fake repo + TxEditorSheet & SubscriptionsView tests
    ├── notifications_ui_test.dart                     # Updated fake repo stubs
    ├── sms_builder_screen_test.dart                   # Updated fake repo + AutoRulesScreen preview/confirm tests
    └── theme_and_shell_test.dart                      # Updated fake repo stubs
```

---

### Task 1: Schema v2 Migration (`category_source`) & Uncategorized Query Fix

**Files:**
- Modify: `rust/src/db/schema.sql:55-76`
- Modify: `rust/src/db/mod.rs:14,75-102`
- Modify: `rust/src/db/query.rs:85-95`
- Test: `rust/tests/db_test.rs`, `rust/tests/plan_export_test.rs`

**Interfaces:**
- Produces:
  - `transactions.category_source TEXT NOT NULL DEFAULT 'auto' CHECK (category_source IN ('manual', 'rule', 'raw_sms', 'subscription', 'auto'))`
  - `CURRENT_SCHEMA_VERSION = 2` with idempotent v1 → v2 migration + manual-row backfill in `rust/src/db/mod.rs`
  - `query_ledger` `uncategorized_only` matching `(t.category_id IS NULL OR c.name = 'Uncategorized')`

- [ ] **Step 1: Write failing tests in `rust/tests/db_test.rs` and `rust/tests/plan_export_test.rs`**

In `rust/tests/db_test.rs`, add `v1_to_v2_migration_adds_category_source_and_backfills_manual_rows`:
- Create a temporary encrypted DB with `PRAGMA user_version = 1` and a v1 `transactions` table (without `category_source`), containing one `source = 'manual'` row with category `Groceries`, one `source = 'manual'` row with category `Uncategorized`, and one `source = 'sms'` row with category `Groceries`.
- Re-open with `open_encrypted` (triggering migration to v2).
- Assert `PRAGMA user_version == 2`, the `Groceries` manual row has `category_source == "manual"`, the `Uncategorized` manual row has `category_source == "auto"`, and the SMS row has `category_source == "auto"`.
- Assert invalid `category_source = 'bogus'` fails the CHECK constraint.

In `rust/tests/plan_export_test.rs`, add `query_ledger_uncategorized_only_matches_null_and_uncategorized_category`:
- Insert 3 transactions: one with `category_id = None`, one with `category_id = Some(uncategorized_id)`, and one with `category_id = Some(groceries_id)`.
- Query with `LedgerFilter { uncategorized_only: true, ..Default::default() }`.
- Assert exactly the 2 uncategorized rows (`None` and `Uncategorized`) are returned.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml v1_to_v2_migration`
Expected: FAIL (`no such column: category_source`)

- [ ] **Step 3: Implement schema v2 migration and `uncategorized_only` fix**

- In `rust/src/db/schema.sql`, add `category_source TEXT NOT NULL DEFAULT 'auto' CHECK (category_source IN ('manual', 'rule', 'raw_sms', 'subscription', 'auto'))` to `transactions`.
- In `rust/src/db/mod.rs`, bump `CURRENT_SCHEMA_VERSION` to `2`. In `run_migrations`:
  - Keep `if version < 1` creating tables via `SCHEMA_SQL`.
  - Add `if version < 2`: check `PRAGMA table_info(transactions)` for `category_source`; if missing, execute `ALTER TABLE transactions ADD COLUMN category_source TEXT NOT NULL DEFAULT 'auto' CHECK (category_source IN ('manual', 'rule', 'raw_sms', 'subscription', 'auto'))` and backfill categorized `source = 'manual'` rows (excluding `"Uncategorized"`) to `'manual'`.
  - Set `PRAGMA user_version = 2`.
- In `rust/src/db/query.rs`, change `if filter.uncategorized_only` clause to `AND (t.category_id IS NULL OR c.name = 'Uncategorized')`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add rust/src/db/schema.sql rust/src/db/mod.rs rust/src/db/query.rs rust/tests/db_test.rs rust/tests/plan_export_test.rs
git commit -m "feat(db): add category_source v2 migration and fix uncategorized_only filter"
```

---

### Task 2: Unified Classification (`classify_transaction_with_meta`) & Ingest Wiring

**Files:**
- Modify: `rust/src/classify/rules.rs`
- Modify: `rust/src/classify/mod.rs`
- Modify: `rust/src/sms/ingest.rs:140-200`
- Modify: `rust/src/classify/transfers.rs:115-150`
- Test: `rust/tests/classify_test.rs`

**Interfaces:**
- Consumes: `transactions.category_source` (`Task 1`), `subscriptions` table (`schema.sql`)
- Produces:
  - `pub struct DetailedClassification { pub category_id: Option<i64>, pub merchant: String, pub labels: Vec<String>, pub subscription_id: Option<i64>, pub category_source: &'static str, pub matched_rule_id: Option<i64>, pub matched_rule_name: Option<String> }`
  - `pub fn classify_transaction_with_meta(conn: &Connection, merchant_norm: &str, raw_merchant: Option<&str>, raw_sms: Option<&str>, sender: Option<&str>, amount_minor: i64, direction: Direction) -> Result<DetailedClassification, CoreError>`
  - `classify_transaction` delegating to `classify_transaction_with_meta` (preserving existing callers)
  - `insert_parsed_transaction` & `unlink_transfer_pair_in_tx` writing `subscription_id` and `category_source`

- [ ] **Step 1: Write failing tests in `rust/tests/classify_test.rs`**

Add tests pinning precedence, `category_source`, and renamed-merchant subscription linking:
1. `classify_with_meta_sets_subscription_category_and_id_while_user_rule_overrides_category`:
   - Insert an active/candidate subscription for `merchant_key = "dialog axiata"` with `category_id = Subscriptions`.
   - Without a user rule: `classify_transaction_with_meta` returns `category_id == Some(subs)`, `subscription_id == Some(sub_id)`, `category_source == "subscription"`.
   - Add an enabled user rule `merchant contains "dialog" -> Telecom` with `set_merchant = "Home Fiber"`: `classify_transaction_with_meta` returns `category_id == Some(telecom)`, `merchant == "Home Fiber"`, `category_source == "rule"`, **and** `subscription_id == Some(sub_id)` (independent linking even after rule rename!).
   - Verify a `raw_sms` rule sets `category_source == "raw_sms"`, and a built-in/learned/uncategorized fallback sets `category_source == "auto"`.
   - Verify a `dismissed` or `paused` subscription returns `subscription_id == None`.
2. `ingest_persists_subscription_id_and_raw_sms_category_source`:
   - Ingest an SMS matching a `raw_sms` rule -> assert stored `category_source == "raw_sms"`.
   - Insert a `candidate` subscription for `"netflix"`, ingest a Netflix SMS -> assert stored `subscription_id == Some(sub_id)`, `category_id == Some(subs)`, `category_source == "subscription"`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml classify_with_meta`
Expected: FAIL (`classify_transaction_with_meta` not found)

- [ ] **Step 3: Implement `classify_transaction_with_meta` and wire `ingest.rs` / `transfers.rs`**

- In `rust/src/classify/rules.rs`:
  - Extend `RuleRow` with `id: i64`, `name: String`, `priority: i32`.
  - Implement `classify_transaction_with_meta`:
    1. Evaluate enabled rules (`ORDER BY priority DESC, id DESC`), matching `'merchant'` against `merchant_norm`, `raw_merchant`, and `normalize_merchant(raw_merchant)` when present. Record `matched_rule_id`, `matched_rule_name`, and `category_source` (`"raw_sms"` vs `"rule"`) from the first matching rule with `set_category_id.is_some()`.
    2. For `Direction::Expense`, query `subscriptions` (`status IN ('candidate', 'active')`, `ORDER BY CASE status WHEN 'active' THEN 0 ELSE 1 END, id ASC LIMIT 1`) matching `merchant_key` against `LOWER(TRIM(effective_merchant))`, `LOWER(TRIM(merchant_norm))`, or `LOWER(TRIM(normalize_merchant(raw_merchant)))`. If found, set `subscription_id = Some(sub.id)`; if `category_id.is_none()`, set `category_id = sub.category_id.or(Subscriptions)` and `category_source = "subscription"`.
    3. Otherwise fall back to `lookup_learned_category` (checking both `merchant_norm` and normalized `raw_merchant`) → `builtin_category_name` → `"Uncategorized"`, with `category_source = "auto"`.
  - Keep `classify_transaction(...)` delegating to `classify_transaction_with_meta(...)`.
- In `rust/src/sms/ingest.rs` (`insert_parsed_transaction`), call `classify_transaction_with_meta` and include `subscription_id` and `category_source` in the `INSERT INTO transactions` statement.
- In `rust/src/classify/transfers.rs` (`unlink_transfer_pair_in_tx`), call `classify_transaction_with_meta` and update `category_id`, `subscription_id`, and `category_source` (clearing `transfer_pair_id = NULL`).

- [ ] **Step 4: Run tests to verify they pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add rust/src/classify/rules.rs rust/src/classify/mod.rs rust/src/sms/ingest.rs rust/src/classify/transfers.rs rust/tests/classify_test.rs
git commit -m "feat(classify): unify subscription precedence and category_source tracking"
```

---

### Task 3: Retroactive Bulk Rule Engine (`apply_rule_to_existing`, `reapply_all_rules`, Preview)

**Files:**
- Modify: `rust/src/classify/rules.rs`
- Modify: `rust/src/classify/mod.rs`
- Test: `rust/tests/classify_test.rs`

**Interfaces:**
- Consumes: `classify_transaction_with_meta` (`Task 2`)
- Produces:
  - `pub struct ApplyRuleResult { pub updated_count: u32, pub blocked_by_rule_name: Option<String> }`
  - `pub struct RulePreviewSpec<'a> { pub match_field: &'a str, pub match_pattern: &'a str, pub direction_filter: Option<&'a str>, pub set_category_id: Option<i64>, pub set_merchant: Option<&'a str>, pub priority: i32 }`
  - `pub fn apply_rule_to_existing(conn: &Connection, rule_id: i64, exclude_tx_id: Option<i64>, dry_run: bool) -> Result<ApplyRuleResult, CoreError>`
  - `pub fn preview_rule_spec_matches(conn: &Connection, spec: &RulePreviewSpec<'_>, exclude_tx_id: Option<i64>) -> Result<ApplyRuleResult, CoreError>`
  - `pub fn reapply_all_rules(conn: &Connection, dry_run: bool) -> Result<u32, CoreError>`

- [ ] **Step 1: Write failing tests in `rust/tests/classify_test.rs`**

Add tests pinning every protection and precedence rule:
1. `apply_rule_to_existing_protects_manual_raw_sms_transfers_and_exclude_tx_id`:
   - Seed 5 transactions for `"Keells Super"`: (a) `'auto'` expense, (b) `'manual'` expense, (c) `'raw_sms'` expense, (d) linked `'transfer'` (`transfer_pair_id = "trf_1_2"`), (e) `'auto'` expense passed as `exclude_tx_id`.
   - Create enabled rule `merchant contains "keells" -> Shopping`, `add_labels = ["groceries-run"]`.
   - Call `apply_rule_to_existing(conn, rule_id, Some(tx_e), true)` (dry run) -> assert `updated_count == 1`, DB untouched.
   - Call `apply_rule_to_existing(conn, rule_id, Some(tx_e), false)` -> assert `updated_count == 1`; only `(a)` updated (`category_id = Shopping`, `category_source = "rule"`, existing labels merged not replaced); `(b)`, `(c)`, `(d)`, `(e)` unchanged.
2. `apply_rule_to_existing_reports_higher_priority_blocking_rule`:
   - Priority-100 rule `keells -> Groceries` exists; user adds priority-50 rule `keells -> Dining` and runs `apply_rule_to_existing`.
   - Assert `blocked_by_rule_name == Some("Keells Groceries".to_string())`, and existing rows stay `Groceries`.
3. `apply_rule_to_existing_skips_raw_sms_rules_and_matches_sender_via_bank_key`:
   - Verify `match_field = "raw_sms"` returns `updated_count == 0`.
   - Verify `match_field = "sender"` with `"COMBANK"` matches rows belonging to `accounts.bank_key == "COMBANK"`.
4. `reapply_all_rules_preserves_manual_raw_sms_and_paused_subscriptions`:
   - Seed rows with `'manual'`, `'raw_sms'`, `'auto'` (matching a rule), `'auto'` (linked to a `paused` subscription), and `'auto'` (`Uncategorized` matching a built-in keyword).
   - Verify `dry_run = true` returns exact count without mutating DB; `dry_run = false` updates only qualifying rows, preserves `'manual'` and `'raw_sms'`, and keeps the `paused` subscription's `subscription_id` intact.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml apply_rule_to_existing`
Expected: FAIL (`apply_rule_to_existing` not found)

- [ ] **Step 3: Implement `apply_rule_to_existing`, `preview_rule_spec_matches`, and `reapply_all_rules` in `rust/src/classify/rules.rs`**

- Share one row-loading helper querying non-transfer transactions joined with `accounts (bank_key, name)` and `LEFT JOIN sms_templates (sender_pattern)` and `LEFT JOIN categories (name)`.
- For `apply_rule_to_existing(conn, rule_id, exclude_tx_id, dry_run)`:
  - Skip when `!rule.is_enabled` or `rule.match_field == "raw_sms"`.
  - Skip rows with `Some(row.id) == exclude_tx_id` or `row.category_source` in `("manual", "raw_sms")`.
  - For rows matching `rule`, evaluate all enabled rules (`priority DESC, id DESC`); if a higher-priority rule sets a different `category_id`, capture its `name` into `blocked_by_rule_name`. Merge `add_labels` into existing `labels_json`. Count/write only when `category_id`, `merchant`, `labels_json`, or `category_source` actually changes.
- For `preview_rule_spec_matches(conn, spec, exclude_tx_id)`:
  - Simulates inserting/updating `spec` (using the same precedence against existing enabled rules, skipping matching existing rule if `update_transaction` would update it in place) and returns `ApplyRuleResult` without modifying the DB.
- For `reapply_all_rules(conn, dry_run)`:
  - Skip rows with `category_source` in `("manual", "raw_sms")`.
  - Run `classify_transaction_with_meta` (passing `bank_key` / `sender_pattern` as `sender`, `None` for `raw_sms`).
  - Keep existing `subscription_id` if the row's current subscription has `status == 'paused'`.
  - If neither a rule nor an active/candidate subscription matched, only update `category_id` when current category is `NULL` or `"Uncategorized"`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add rust/src/classify/rules.rs rust/src/classify/mod.rs rust/tests/classify_test.rs
git commit -m "feat(classify): add dry-run preview and retroactive bulk rule engine"
```

---

### Task 4: Subscription Detection & Lifecycle Sync (`detect.rs`)

**Files:**
- Modify: `rust/src/subs/detect.rs`
- Modify: `rust/src/subs/mod.rs`
- Test: `rust/tests/plan_export_test.rs`

**Interfaces:**
- Consumes: `classify_transaction_with_meta`, `lookup_category_id` (`Task 2`)
- Produces:
  - Updated `pub fn detect_subscription_candidates(db: &Database) -> Result<usize, CoreError>`
  - `pub fn sync_subscription_transactions(conn: &Connection, sub_id: i64, resync_existing_sub_rows: bool) -> Result<u32, CoreError>`
  - `pub fn dismiss_subscription_transactions(conn: &Connection, sub_id: i64) -> Result<u32, CoreError>`

- [ ] **Step 1: Write failing tests in `rust/tests/plan_export_test.rs`**

Add tests covering every subscription sync rule:
1. `detect_subscription_moves_auto_rows_to_subscriptions_and_protects_manual_raw_sms_and_rules`:
   - Insert 3 monthly `"Spotify"` expenses: row 1 (`Uncategorized`, `category_source = 'auto'`), row 2 (`Shopping`, `category_source = 'manual'`), row 3 (`Entertainment`/`Dining`, `category_source = 'raw_sms'`).
   - Run `detect_subscription_candidates(&db)`.
   - Assert subscription `category_id == Some(subs_cat)`, all 3 rows have `subscription_id == Some(sub_id)`, row 1 moved to `Subscriptions` with `category_source == "subscription"`, while row 2 stays `Shopping` (`manual`) and row 3 stays untouched (`raw_sms`).
2. `detect_subscription_links_renamed_merchant_via_raw_merchant`:
   - Insert 2 monthly expenses where `merchant = "Home Stream"` and `raw_merchant = "NETFLIX.COM"` plus a subscription (or rule rename) with `merchant_key = "netflix.com"`.
   - Assert `sync_subscription_transactions` links `subscription_id` via `normalize_merchant(raw_merchant)`.
3. `dismiss_subscription_clears_all_rows_before_reclassifying_without_learned_leak`:
   - Detect 3 monthly `"Dialog Axiata"` charges (initially `Telecom` via built-in keywords, moved to `Subscriptions` with `category_source = 'subscription'` on detection, plus 1 row manually set to `Shopping` with `category_source = 'manual'`).
   - Call `dismiss_subscription_transactions(conn, sub_id)` after setting `status = 'dismissed'`.
   - Assert **all** rows have `subscription_id == None`, the 3 auto-moved rows restored to `Telecom` (`category_source = 'auto'`, NOT stuck on `Subscriptions` via learned habit!), and the `manual` row stays `Shopping` (`category_source = 'manual'`).

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml detect_subscription_moves_auto_rows`
Expected: FAIL

- [ ] **Step 3: Implement subscription sync & two-phase dismiss in `rust/src/subs/detect.rs`**

- In `detect_subscription_candidates(db)`:
  - Look up `subs_cat_id = lookup_category_id(&tx, "Subscriptions")?`.
  - When inserting a new `candidate`, set `category_id = subs_cat_id` (falling back to `latest.category_id` only if `subs_cat_id` is `None`). Backfill `category_id = subs_cat_id` on existing `candidate` rows where `category_id IS NULL`.
  - For every `candidate` or `active` subscription, call `sync_subscription_transactions(&tx, sub_id, false)?`.
- Implement `sync_subscription_transactions(conn, sub_id, resync_existing_sub_rows)`:
  - Loads `(merchant_key, category_id, status)`. If `status` not in `("candidate", "active")`, returns `0`.
  - Finds non-excluded expense rows (`direction = 'expense' AND is_excluded = 0 AND transfer_pair_id IS NULL`) matching `LOWER(TRIM(merchant)) = merchant_key OR LOWER(TRIM(normalize_merchant(COALESCE(raw_merchant, '')))) = merchant_key`.
  - For unlinked rows (`subscription_id IS NULL`): sets `subscription_id = sub_id`; if `category_source NOT IN ('manual', 'raw_sms', 'rule')` and no enabled user rule with `set_category_id.is_some()` matches, sets `category_id = target_cat` and `category_source = 'subscription'`.
  - When `resync_existing_sub_rows == true` (e.g., user edited the subscription's `category_id`): also updates rows already linked to `sub_id` whose `category_source == 'subscription'` (still skipping `manual`, `raw_sms`, and rule-overridden rows).
- Implement `dismiss_subscription_transactions(conn, sub_id)`:
  1. Collect `(id, merchant, raw_merchant, amount_minor, direction, bank_key, sender_pattern, was_sub_sourced)` for all rows with `subscription_id = sub_id`.
  2. **Phase 1 (bulk clear ALL first):** `UPDATE transactions SET subscription_id = NULL, category_id = NULL, category_source = 'auto' WHERE subscription_id = ?1 AND category_source = 'subscription'` and `UPDATE transactions SET subscription_id = NULL WHERE subscription_id = ?1` for remaining rows (`manual`/`raw_sms`/`rule`).
  3. **Phase 2 (reclassify cleared rows):** For each row whose `was_sub_sourced` was true (and `transfer_pair_id IS NULL AND direction != 'transfer'`), call `classify_transaction_with_meta` and update `category_id`, `category_source`, and `subscription_id` (if another active sub matches).

- [ ] **Step 4: Run tests to verify they pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add rust/src/subs/detect.rs rust/src/subs/mod.rs rust/tests/plan_export_test.rs
git commit -m "feat(subs): sync unlinked recurring charges and add two-phase dismiss restore"
```

---

### Task 5: Rust API Endpoints & FRB Codegen (`api/mod.rs`, `lib/src/rust/`)

**Files:**
- Modify: `rust/src/api/mod.rs`
- Regenerate FRB bindings: `rust/src/frb_generated.rs`, `lib/src/rust/api.dart`, `lib/src/rust/frb_generated*.dart`
- Test: `rust/tests/api_test.rs`

**Interfaces:**
- Consumes: `apply_rule_to_existing`, `preview_rule_spec_matches`, `reapply_all_rules` (`Task 3`); `sync_subscription_transactions`, `dismiss_subscription_transactions` (`Task 4`)
- Produces (FRB-exposed in `crate::api`):
  - `pub struct TxUpdateResultDto { pub updated_count: u32, pub blocked_by_rule_name: Option<String> }`
  - `pub struct ApplyRuleResultDto { pub updated_count: u32, pub blocked_by_rule_name: Option<String> }`
  - `pub fn update_transaction(input: TxUpdateDto) -> Result<TxUpdateResultDto, String>`
  - `pub fn preview_merchant_rule_matches(tx_id: i64, direction: String, category_id: Option<i64>, merchant: String) -> Result<ApplyRuleResultDto, String>`
  - `pub fn apply_rule_to_existing(rule_id: i64, dry_run: bool) -> Result<ApplyRuleResultDto, String>`
  - `pub fn reapply_all_rules(dry_run: bool) -> Result<u32, String>`

- [ ] **Step 1: Write failing tests in `rust/tests/api_test.rs`**

Add tests covering:
1. `update_transaction_preserves_category_source_on_note_only_edit_and_marks_manual_on_category_change`:
   - Ingest an SMS (`category_source = 'auto'`). Edit only `notes` -> assert `category_source` stays `'auto'`.
   - Edit `category_id` to `Shopping` with `save_merchant_rule: false` -> assert `category_source` becomes `'manual'`.
   - Edit `category_id` to `Uncategorized` -> assert `category_source` becomes `'auto'`, and `save_merchant_rule: true` with `Uncategorized` returns `Err`.
2. `update_transaction_save_merchant_rule_previews_and_bulk_updates_with_exclude_tx_id`:
   - Seed 3 `'auto'` expenses + 1 `'manual'` expense for `"Keells Super"`.
   - Call `preview_merchant_rule_matches(tx1, "expense", Some(dining), "Keells Super")` -> assert `updated_count == 2`, `blocked_by_rule_name == None`.
   - Call `update_transaction` with `save_merchant_rule: true` -> assert `updated_count == 2`, `tx1` has `Dining` + `'rule'`, the 2 `'auto'` siblings moved to `Dining`, and the `'manual'` sibling stayed untouched.
   - Add a priority-100 rule `keells -> Groceries`, then edit `tx1` to `Shopping` with `save_merchant_rule: true` -> assert `tx1` keeps `Shopping` (protected by `exclude_tx_id`) and `result.blocked_by_rule_name.is_some()`.
3. `subscription_status_and_upsert_sync_and_dismiss_via_api`:
   - Track/edit a subscription via `set_subscription_status` / `upsert_subscription` -> verify matching `'auto'` rows link & move to `Subscriptions` (or edited category).
   - Dismiss via `set_subscription_status(id, "dismissed")` -> verify rows unlink & restore natural category.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml update_transaction_preserves_category_source`
Expected: FAIL

- [ ] **Step 3: Implement API changes in `rust/src/api/mod.rs` and run `flutter_rust_bridge_codegen generate`**

- In `upsert_manual_transaction`: set `category_source = 'manual'` when `category_id` is `Some(id)` and not `"Uncategorized"`, else `'auto'`.
- In `update_transaction`:
  - Read existing `(..., old_category_id, old_category_source)`.
  - Reject `save_merchant_rule == true` when `category_id` is `None` or equals `"Uncategorized"` category ID.
  - Determine `new_category_source`: `'rule'` if `save_merchant_rule`, else if `input.category_id != old_category_id` -> `'auto'` if `None`/Uncategorized else `'manual'`, else keep `old_category_source`.
  - When `save_merchant_rule` is `true`, upsert the rule and call `classify::apply_rule_to_existing(&tx, rule_id, Some(input.id), false)?`, returning `TxUpdateResultDto`.
- Implement `preview_merchant_rule_matches`, `apply_rule_to_existing`, and `reapply_all_rules`.
- Update `upsert_subscription` and `set_subscription_status` to default `category_id` to `"Subscriptions"` (when `None` and not dismissed) and call `subs::sync_subscription_transactions` / `subs::dismiss_subscription_transactions`.
- Regenerate Dart/Rust FRB bindings:
  Run: `flutter_rust_bridge_codegen generate`

- [ ] **Step 4: Run Rust tests to verify they pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add rust/src/api/mod.rs rust/src/frb_generated.rs rust/tests/api_test.rs lib/src/rust/
git commit -m "feat(api): expose bulk rule preview/apply, category_source, and subscription sync"
```

---

### Task 6: `MoneyRepository`, `TxEditorSheet` Preview/Confirm & Single Uncategorized, and `SubscriptionsView` Refresh

**Files:**
- Modify: `lib/state/app_state.dart`
- Modify: `lib/features/transactions/tx_editor_sheet.dart`
- Modify: `lib/features/plan/subscriptions_view.dart`
- Modify: `test/core_screens_test.dart`, `test/notifications_ui_test.dart`, `test/sms_builder_screen_test.dart`, `test/theme_and_shell_test.dart`

**Interfaces:**
- Consumes: `TxUpdateResultDto`, `ApplyRuleResultDto`, `previewMerchantRuleMatches`, `applyRuleToExisting`, `reapplyAllRules` (`Task 5`)
- Produces:
  - `MoneyRepository` methods:
    - `Future<api.TxUpdateResultDto> updateTransaction(api.TxUpdateDto input)`
    - `Future<api.ApplyRuleResultDto> previewMerchantRuleMatches({required int txId, required String direction, int? categoryId, required String merchant})`
    - `Future<api.ApplyRuleResultDto> applyRuleToExisting(int ruleId, {required bool dryRun})`
    - `Future<int> reapplyAllRules({required bool dryRun})`

- [ ] **Step 1: Write failing widget tests in `test/core_screens_test.dart`**

1. `tx_editor_shows_single_uncategorized_option_and_disables_always_sort`:
   - Pass categories including `CategoryDto(id: 99, name: 'Uncategorized', ...)`.
   - Open category picker -> assert `find.text('Uncategorized')` appears **once** (not twice).
   - Select `Uncategorized` -> assert `"Always sort ..."` switch is disabled (`onChanged == null`).
2. `tx_editor_previews_and_confirms_bulk_update_and_surfaces_blocking_rule`:
   - Configure fake repo so `previewMerchantRuleMatches` returns `ApplyRuleResultDto(updatedCount: 5, blockedByRuleName: null)` and `updateTransaction` returns `TxUpdateResultDto(updatedCount: 5, blockedByRuleName: null)`.
   - Toggle `"Always sort"`, tap Save -> assert confirmation dialog mentions `5` transactions; tap Cancel -> `updateTransaction` not called; tap Save again -> tap Apply -> `updateTransaction` called and SnackBar shows updated count.
   - Repeat when `updateTransaction` returns `blockedByRuleName: 'High prio Keells'` -> assert SnackBar mentions `'High prio Keells'`.
3. `subscriptions_view_refreshes_app_state_on_track_dismiss_and_refresh`:
   - Assert `repo.homeSummaryCalls` increments after tapping Track, Dismiss, and Refresh in `SubscriptionsView`.

- [ ] **Step 2: Run `flutter test test/core_screens_test.dart` to verify it fails**

Run: `flutter test test/core_screens_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement repository, `TxEditorSheet`, `SubscriptionsView`, and update all 4 test fakes**

- Update `MoneyRepository` and `RustMoneyRepository` in `lib/state/app_state.dart` (and add matching stubs in `test/core_screens_test.dart`, `test/notifications_ui_test.dart`, `test/sms_builder_screen_test.dart`, `test/theme_and_shell_test.dart`).
- In `lib/features/transactions/tx_editor_sheet.dart`:
  - Find seeded `"Uncategorized"` category ID if present in `widget.appState.categories`; map initial `_categoryId == null` to that ID so only one `"Uncategorized"` entry appears in `categoryOptions` (keeping a fallback `null` option only when `"Uncategorized"` is absent from `categories`).
  - Disable `"Always sort ..."` whenever `_isUncategorized(_categoryId)` is true; update subtitle to `"Auto-categorize matching past & future transactions"`.
  - In `_save()` when editing with `_saveMerchantRule == true`: call `previewMerchantRuleMatches(...)`; if `preview.updatedCount > 0`, show `AlertDialog` (`"Update ${preview.updatedCount} matching transaction${preview.updatedCount == 1 ? '' : 's'}?"`, noting manual edits & transfers stay untouched) with `Cancel` / `Save & update`. If cancelled, abort save cleanly.
  - After `updateTransaction` succeeds and pops, show SnackBar on parent `ScaffoldMessenger` (captured before `pop`): if `result.blockedByRuleName != null` -> `"Rule saved, but higher-priority rule \"${result.blockedByRuleName}\" takes precedence"`, else if `result.updatedCount > 0` -> `"Rule saved · updated ${result.updatedCount} other transaction${result.updatedCount == 1 ? '' : 's'}"`.
- In `lib/features/plan/subscriptions_view.dart`: call `await widget.appState.refreshAll()` in `_refreshDetection()`, `_setStatus(...)`, and `_openEditor()` after save.

- [ ] **Step 4: Run `flutter test` to verify all tests pass**

Run: `flutter test`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/state/app_state.dart lib/features/transactions/tx_editor_sheet.dart lib/features/plan/subscriptions_view.dart test/core_screens_test.dart test/notifications_ui_test.dart test/sms_builder_screen_test.dart test/theme_and_shell_test.dart
git commit -m "feat(ui): add bulk preview/confirm in tx editor, single uncategorized, and subs refresh"
```

---

### Task 7: `AutoRulesScreen` Preview/Confirm Bulk Actions, Full Verification & Android `.so` Rebuild

**Files:**
- Modify: `lib/features/rules/auto_rules_screen.dart`
- Modify: `test/sms_builder_screen_test.dart`
- Rebuild `.so` outputs: `android/app/src/main/jniLibs/*/libmoneyyyy_core.so`

**Interfaces:**
- Consumes: `MoneyRepository.applyRuleToExisting`, `MoneyRepository.reapplyAllRules` (`Task 6`)
- Produces: AppBar **"Re-apply all"** button, per-rule **"Apply to existing"** action in `AutoRulesScreen` / `_RuleEditorSheet`, and `raw_sms` forward-only helper text.

- [ ] **Step 1: Write failing widget tests in `test/sms_builder_screen_test.dart`**

Add widget tests for `AutoRulesScreen`:
1. `auto_rules_reapply_all_previews_confirms_and_refreshes`:
   - Tap **"Re-apply all"** -> invokes `reapplyAllRules(dryRun: true)` returning `4` -> shows confirmation dialog mentioning `4` -> tap Apply -> invokes `reapplyAllRules(dryRun: false)`, refreshes `appState`, and shows SnackBar with `4`.
   - When `dryRun: true` returns `0` -> shows `"All transactions already match"` SnackBar without opening a dialog or calling `dryRun: false`.
2. `auto_rules_apply_single_rule_previews_confirms_and_reports_blocking_rule`:
   - Trigger **"Apply to existing"** on an enabled rule -> previews (`dryRun: true`), confirms, calls `dryRun: false`, refreshes `appState`, and shows SnackBar count (and surfaces `blockedByRuleName` when blocked).
3. `rule_editor_shows_raw_sms_forward_only_note`:
   - Select `"Full SMS text"` (`raw_sms`) in `_RuleEditorSheet` -> assert helper text noting full-SMS rules apply to new incoming SMS only.

- [ ] **Step 2: Run `flutter test test/sms_builder_screen_test.dart` to verify it fails**

Run: `flutter test test/sms_builder_screen_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement `AutoRulesScreen` bulk preview/confirm UI**

- Add an AppBar action **"Re-apply all"** (shown when `_rules.isNotEmpty` or always available in `AutoRulesScreen`): calls `reapplyAllRules(dryRun: true)` -> if `0`, SnackBar `"All transactions already match"`; if `> 0`, `AlertDialog` (`"Update $count transaction${count == 1 ? '' : 's'}?"`, noting manual edits & transfers are preserved) -> `reapplyAllRules(dryRun: false)` -> `await widget.appState.refreshAll()` -> SnackBar `"Updated $applied transaction${applied == 1 ? '' : 's'}"`.
- Add **"Apply to existing"** for each enabled non-`raw_sms` rule (e.g., an icon button / menu on the rule row or inside `_RuleEditorSheet` for existing enabled rules): calls `applyRuleToExisting(rule.id, dryRun: true)` -> if `preview.updatedCount == 0` (showing `blockedByRuleName` if blocked, else `"No matching transactions to update"`), no dialog; if `> 0`, confirm dialog -> `applyRuleToExisting(rule.id, dryRun: false)` -> `await widget.appState.refreshAll()` -> SnackBar (including `blockedByRuleName` if partially shadowed).
- In `_RuleEditorSheet`, when `_matchField == 'raw_sms'`, show a concise helper note: `"Matches new incoming SMS only (existing full-SMS matches are protected)."`

- [ ] **Step 4: Run full Rust + Flutter verification and rebuild Android `.so` libraries**

Run:
```powershell
cargo test --manifest-path rust/Cargo.toml
flutter analyze
flutter test
powershell -ExecutionPolicy Bypass -File scripts/build-rust-android.ps1
flutter build apk --debug
```
Expected: All Rust tests pass, `flutter analyze` has 0 issues, all Flutter tests pass, all 3 Android `.so` ABIs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) rebuild cleanly, and `app-debug.apk` builds with 0 errors.

- [ ] **Step 5: Commit**

```bash
git add lib/features/rules/auto_rules_screen.dart test/sms_builder_screen_test.dart
git commit -m "feat(ui): add preview-and-confirm bulk rule actions in auto-rules screen"
```
