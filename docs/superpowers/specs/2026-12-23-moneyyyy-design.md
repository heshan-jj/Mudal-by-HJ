# Design: `moneyyyy` (working codename)

**Date:** 2026-12-23  
**Status:** Approved (2026-12-23) — biometrics/app lock deferred out of v1  
**Target:** Android (primary; Rust core stays portable for future targets)  
**Working package ID:** `com.heshanj.moneyyyy` *(my call — rename when final app name is picked)*

---

## 1. Intent & Why

This is a clean-slate, privacy-first, offline Sri Lankan personal finance and SMS expense tracker built to succeed [heshan-jj/mudal](https://github.com/heshan-jj/mudal).

Mudal already performs well, but it is an AGPL-3.0 fork of PennyWise AI and still feels tied to PennyWise's UI, architecture, and hardcoded Kotlin bank parsers. Starting fresh in this empty workspace serves three goals:
1. **Original identity & UI:** Replace PennyWise's look and feel with a sharp, editorial Material 3 interface supporting Light, Dark, OLED, and customizable accent colors, set in open-source Google Sans.
2. **User-owned SMS parsing:** Solve the biggest gap in PennyWise/Mudal—when a bank is unsupported or changes an SMS template, users can teach the app the new format right inside the app without waiting for a code update or writing regex.
3. **Evaluate Rust + Flutter in practice:** Put all parsing, categorization, subscription detection, aggregations, and encrypted SQLite storage inside a Rust core connected to Flutter, testing real-world responsiveness and maintainability.

---

## 2. Goals, Non-Goals, and Anti-Goals

### Goals (v1)
- **Automatic SMS reading on start:** Scan existing bank SMS on onboarding (`READ_SMS`) and capture incoming messages live (`RECEIVE_SMS`).
- **Built-in Sri Lankan bank templates + user-defined formats:** Seed the Rust core with built-in templates from real masked SMS samples the user will provide, and let users easily add/fix unsupported bank or wallet formats via an **Auto-Guess & Confirm (+ Tap to Fix)** builder (with optional backfill of matching past SMS).
- **Multi-bank account support:** Track multiple bank accounts (`savings`, `current`, and optional manual `cash` accounts; credit cards deferred to v2), with balances derived/updated from SMS and manual adjustments, and automatic matching of internal transfers between the user's own accounts.
- **Smart transaction & merchant detection:** Automatically extract direction (debit/credit/transfer), amount in single currency (`LKR` / `Rs.`), account hint, balance-after, and cleaned merchant name; assign labels/categories automatically via deterministic rules plus user-editable auto-rules.
- **Subscription management & auto-detection:** Automatically detect recurring payments from transaction history, show upcoming renewal dates/amounts in-app, and let users confirm, edit, pause, or manually add subscriptions.
- **Budgets:** Monthly/weekly/custom category budgets with spend progress and remaining allowance.
- **Goals:** Savings goals with target amount, current saved amount, target date, and on-pace indicator.
- **CSV export:** Export filtered or full transactions as a UTF-8 CSV file using the Android Storage Access Framework / share sheet.
- **Editorial Material 3 UI:** Light, Dark, and OLED modes; 5 preset accent color seeds plus optional Android wallpaper Dynamic Color; bundled open-source **Google Sans** (SIL OFL 1.1) font with tabular numerals for money values.
- **Privacy & security:** 100% offline (no network permission), encrypted local database (`sqlite3mc`), and hidden recents preview (`FLAG_SECURE`). Biometric/PIN app lock is deferred until after core features.

### Non-Goals (out of v1)
- **No PDF statement imports** *(explicit user cut)*.
- **No credit card accounts in v1** *(explicit user decision — bank accounts only; avoids credit-limit vs. amount-owed ambiguity)*.
- **No multi-currency / FX conversion in v1** *(explicit user decision — `LKR` / `Rs.` only)*.
- **No biometric/PIN app lock in v1** *(explicit user decision — defer until after core features; keep `sqlite3mc` encryption + Keystore key wrapping + `FLAG_SECURE`)*.
- **No passphrase-encrypted backup/restore in v1** *(CSV export only; normal app updates keep all data via Keystore + in-place DB migrations — see Section 5)*.
- **No OS push notifications / alarms for subscription reminders** *(my call — in-app renewal indicators only in v1 to avoid `POST_NOTIFICATIONS` / `AlarmManager` / boot-reschedule complexity)*.
- **No cloud sync, accounts, telemetry, analytics, ads, or paywalls.**
- **No cloud AI / BYO Gemini assistant** in v1 *(my call — keeps v1 100% offline with zero network permissions; can be reconsidered later)*.
- **No loans / split bills** in v1 *(my call — not requested in the v1 list)*.
- **Home-screen widgets deferred to the very end** *(explicit user decision — build only after the core app is complete and verified)*.
- **No iOS/desktop build in v1** (the Rust core remains platform-neutral so they stay possible later, but automatic SMS reading is Android-only).

### Anti-Goals (failures even if it technically works)
- Looking or feeling like a reskin of PennyWise AI or Mudal.
- Requiring users to write regex or wait for an app update to parse a new bank SMS.
- Requesting internet access or leaking any SMS/financial data off-device.
- Putting domain/parsing/database logic in Dart instead of the Rust core (defeats the Rust+Flutter experiment).
- Copying any AGPL-3.0 code from PennyWise/Mudal into this clean-room project.

---

## 3. Constraints

- **Clean-room codebase:** No code copied from PennyWise AI or Mudal. Masked SMS fixtures provided by the user are test/template inputs only.
- **Local environment (observed):**
  - Windows 10/11, PowerShell 5.1, Node.js `v24.16.0`.
  - Flutter installed at `D:\flutter` (note: sandboxed commands hit permission denied writing `D:\flutter\bin\cache\engine.stamp`, so Flutter/Gradle commands may need unsandboxed execution or writable cache configuration).
  - `rustc` / `cargo` `1.100.0` installed with only `x86_64-pc-windows-gnu`; Android Rust targets (`aarch64-linux-android`, `armv7-linux-androideabi`, `x86_64-linux-android`), `cargo-ndk`, and Android NDK must be verified/installed during setup.
- **Android permissions:** `READ_SMS` and `RECEIVE_SMS` are required for day-one inbox scan and live capture. Target distribution is direct APK / GitHub releases first; Google Play's strict `READ_SMS` policy only applies if Play Store publishing is pursued later.
- **Zero network:** Omit `android.permission.INTERNET` from release manifests (debug builds may only keep what Flutter hot-reload tooling needs via debug manifest).
- **Offline font bundling:** Because there is no internet access, open-source Google Sans font files (SIL OFL 1.1) must be bundled locally under `assets/fonts/` and declared in `pubspec.yaml` (along with the OFL license notice).

---

## 4. Approaches Considered

1. **`flutter_rust_bridge` (v2) + Pure Rust Core + Thin Kotlin OS Bridge — *Picked***
   - **How:** Rust owns the entire domain and storage engine (SMS tokenizer, template compiler/matcher, Auto-Guess field extractor, merchant & category classifier, transfer matcher, subscription detector, `sqlite3mc` encrypted SQLite, budget/goal math, CSV export). `flutter_rust_bridge` generates typed async Dart↔Rust FFI bindings. A thin Kotlin layer handles Android-only APIs (`READ_SMS` cursor, `RECEIVE_SMS` broadcast receiver, Keystore key storage, biometric prompt, SAF/share sheet, and later widgets).
   - **Trade-offs:** Fastest path with zero IPC/serialization overhead and full `cargo test` coverage on Windows without an emulator. Requires `cargo-ndk` + Android NDK cross-compilation for `sqlite3mc` and Rust `.so` binaries.
   - **Why picked:** Best test of Rust's real-world performance across parsing, rules, and database queries while keeping Flutter UI code thin and clean.

2. **`rinf` (Rust in Flutter) Message-Passing Actor Model — *Rejected***
   - **How:** Rust runs a `tokio` runtime communicating via Protobuf signals (`DartSignal`/`RustSignal`).
   - **Trade-offs:** Adds Protobuf schema boilerplate and makes snappy synchronous-style UI previews (like live SMS token confirmation) clunkier than typed direct FFI calls.

3. **Dart-Heavy App (`drift` + SQLCipher) + Minimal Rust Parser FFI — *Rejected***
   - **How:** Keep database, budgets, goals, and queries in Dart; call Rust only for parsing/classification.
   - **Trade-offs:** Easier Android build, but splits domain logic across two languages and undermines the goal of evaluating a Rust core for storage and analytics.

---

## 5. Architecture & Module Boundaries

```text
moneyyyy/
├── lib/                       # Flutter UI (Editorial M3, thin state layer, zero domain math)
│   ├── theme/                 # Light/Dark/OLED ColorSchemes, 5 preset seeds, dynamic color, Google Sans typography
│   ├── features/
│   │   ├── home/              # Total balance, bank strip, budget summary, unparsed SMS banner, recent txns
│   │   ├── transactions/      # Search/filter ledger, manual entry, edit/reclassify, CSV export trigger
│   │   ├── plan/              # Segmented: Budgets, Goals, Subscriptions
│   │   ├── rules/             # SMS format library, unparsed queue, Auto-Guess builder, merchant rules, accounts, settings
│   │   ├── onboarding/        # Permissions, initial SMS scan progress, theme pick, optional lock
│   │   └── lock/              # Biometric / PIN unlock gate
│   └── src/rust/              # Generated flutter_rust_bridge Dart bindings
├── rust/                      # Pure Rust core crate (moneyyyy_core)
│   └── src/
│       ├── api/               # Thin FRB-exposed functions & DTOs
│       ├── db/                # rusqlite + sqlite3mc, migrations, repositories
│       ├── sms/               # Tokenizer, built-in templates, user template compiler, Auto-Guess extractor, dedupe
│       ├── classify/          # Merchant normalization, keyword/rule engine, internal transfer matcher
│       ├── subs/              # Recurring payment detector & subscription lifecycle
│       ├── plan/              # Budget & goal progress calculations
│       └── export/            # RFC 4180 CSV serializer
├── android/app/src/main/kotlin/.../
│   ├── SmsReader.kt           # ContentResolver query for inbox scan (batched)
│   ├── SmsReceiver.kt         # BroadcastReceiver for live SMS_RECEIVED
│   ├── SecureKeyStore.kt      # Android Keystore-wrapped 256-bit DB key
│   └── MainActivity.kt        # Platform channels + FLAG_SECURE + biometric handoff
├── assets/fonts/              # Bundled open-source Google Sans TTFs + OFL.txt
└── docs/superpowers/specs/      # This design doc
```

### Live SMS Background Handling *(my call)*
- On `SMS_RECEIVED`, Kotlin writes raw `(sender, body, timestamp, message_hash)` to a tiny private staging queue (encrypted via `EncryptedSharedPreferences` or Keystore-wrapped file — or invokes the Rust core directly if the app process is unlocked/has key access). On app open/unlock, Flutter drains any queued SMS into Rust immediately so nothing is missed even when the app is killed or locked.
- Deduplication uses a deterministic SHA-256 fingerprint of `(normalized_sender, body_hash, rounded_timestamp_window)` so repeated inbox scans never duplicate transactions.

### Security, App Lock & Update Persistence *(my call)*
- On first launch, Kotlin generates a random 256-bit key, wraps it via Android Keystore (`AES/GCM`), and passes the key into Rust's `init_db(db_path, key_bytes)` session call.
- **App lock deferred:** Biometric/PIN lock UI is deferred out of v1 so we can focus on core features. `FLAG_SECURE` still hides screenshots in the recent-apps switcher, and the Keystore-wrapped DB key remains ready for adding `BiometricPrompt` gating later.
- **App updates:** Normal updates using the **same package ID and signing key** preserve both the encrypted database and the Android Keystore key; Rust runs forward schema migrations in place with zero data loss. Only uninstalling, clearing app data, changing phones, or switching signing keys wipes local data. (Passphrase-encrypted local backup/restore for phone transfers is deferred to v2.)
- Rust opens SQLite with `PRAGMA key` via `rusqlite`, with `sqlite3mc` (`sqlite3mc-src`) linked by `build.rs` (`foreign_keys = ON`, `journal_mode = WAL`).

---

## 6. Core Domain Design

### 6.1 SMS Parsing Engine & Built-in Templates
- **Ingestion pipeline (in Rust):**
  1. **Sender & non-transaction filter *(my call)*:** Drop OTPs, promo/discount messages, balance-only alerts, failed/declined notices, and normal phone-number personal texts. A message only enters `unparsed_sms` when it has an alphanumeric/short-code sender ID, contains an `LKR`/`Rs.`/decimal amount cue, and does not match non-transaction keywords (plus a user-editable sender blocklist). Non-`LKR` currency-only alerts (e.g., USD without an LKR billed amount) are not mixed into LKR totals.
  2. **Match order:** User-defined templates (highest priority, newest first) → Built-in Sri Lankan bank templates → Store unmatched qualifying messages in `unparsed_sms` for one-tap teaching.
  3. **Extraction output:** `direction` (`expense` | `income` | `transfer`), `amount_minor` (integer LKR cents — never floating-point for money), `account_hint` (last 4 digits / account mask + bank sender), `merchant_raw`, `balance_after_minor` (optional), `occurred_at` (parsed SMS date or SMS timestamp fallback), `confidence`.
- **Built-in templates & phasing:** Stored as declarative pattern definitions (YAML/JSON/Rust static structs compiled at startup) using the exact same engine that runs user-defined templates. We build and test the generic engine + Auto-Guess builder against synthetic fixtures first; real masked Sri Lankan bank SMS samples supplied by the user (e.g., Commercial Bank, NDB, NSB, NTB, Sampath Bank) plug directly into `rust/tests/fixtures/` and built-in templates with zero engine changes.

### 6.2 Auto-Guess & Confirm (+ Tap to Fix) Template Builder *(user's chosen UX)*
1. User opens any message from the **Unparsed SMS** queue (or taps `+ Format` and picks/pastes a message).
2. Rust tokenizes the SMS into labeled spans and runs heuristic extractors (**Auto-Guess**):
   - Currency + decimal/comma amounts (`LKR`/`Rs.` + digits; distinguishes transaction amount vs. `Bal`/`Avl` balance keywords).
   - Direction cues (`debited`, `spent`, `purchase`, `paid`, `withdrawn` vs. `credited`, `received`, `deposit`, `refund`).
   - Account/card mask (`**7812`, `xxxx1234`, `A/C ...`).
   - Merchant span (text following `at`, `to`, `from`, `merchant`, trimmed before trailing keywords like `on`, `using`, `ref`, `bal`, `avl`).
   - Optional date/time span.
3. The UI shows:
   - Original SMS with color-coded inline span highlights.
   - Clean field summary rows (`Direction`, `Amount`, `Merchant`, `Account / Card`, `Balance after`).
   - Live count: *"Matches N similar SMS in your inbox"* (checked by Rust across stored unparsed SMS).
4. **Tap to Fix:** Tapping any field row activates the **tap-to-tag** bar so the user taps the right word(s)/span(s) directly—zero regex required. An optional expandable **"Edit pattern / advanced regex"** link exposes the compiled declarative template for power users.
5. **Save & Backfill:** Rust compiles the confirmed spans into a declarative **anchor-based template** (sender match + surrounding static literal anchors + typed capture slots `{amount}`, `{merchant}`, `{account}`, `{balance}`, `{date}`), saves it to `sms_templates`, and immediately re-runs it across matching `unparsed_sms` rows to backfill transactions.
6. Users can view, toggle, edit, test, or delete templates in **Rules → SMS Formats**.

### 6.3 Multi-Bank Accounts & Internal Transfer Matching
- Accounts are auto-created on first sighting of a `(bank_key, account_hint)` pair (with user-editable nickname, account type: `savings` | `current` | `cash`, and color dot), and users can **merge** duplicate account hints (e.g., if a bank sends two mask styles for the same account) or add manual bank/cash accounts. Credit cards are out of v1 scope.
- Account balance displays the latest known `balance_after_minor` from SMS plus any subsequent transactions/manual adjustments if a message lacks a trailing balance. Home's **Net Total** is simply the sum of active bank/cash account balances (all `LKR`).
- **Internal transfer detection *(my call)*:** When an expense on Account A and an income on Account B have the exact same `amount_minor` and occur within a short window (e.g., 15 minutes, or same day with transfer keywords like `transfer`, `CEFTS`, `SLIPS`), Rust links them via `transfer_pair_id`, marks both as `transfer`, and excludes them from spending/income totals (so moving money between your own banks never double-counts spend). Users can unlink or manually mark any pair as a transfer.

### 6.4 Smart Merchant & Category Detection
- **Merchant normalization:** Strips POS noise (trailing city/country codes, terminal IDs, asterisks, extra spaces, `PAY*`, card numbers), title-cases display names while keeping the raw string for auditability.
- **Categorization precedence (100% offline, deterministic):**
  1. Manual override on that transaction.
  2. User-defined rules (`merchant_contains`, `raw_sms_contains`, `sender`, optional amount range, direction → `category_id`, `display_merchant`, optional `labels`).
  3. Learned habit: if the user previously recategorized the same normalized merchant, offer/auto-apply a rule for it.
  4. Built-in Sri Lankan merchant/keyword dictionary (groceries like Cargills/Keells/Arpico, transport like PickMe/Uber, telcos like Dialog/Mobitel/Hutch/SLT, utilities like CEB/LECO/NWSDB, food delivery, streaming/software subscriptions, ATM/cash, fuel, health).
  5. Default fallback: `Uncategorized` (easy to filter and fix in bulk).

### 6.5 Subscriptions Management & Auto-Detection
- Rust groups past expense transactions by normalized merchant (excluding `transfer` and `income`).
- Flags a recurring candidate when:
  - At least 2–3 occurrences exist,
  - Intervals cluster near `weekly` (7 ± 2 days), `monthly` (30 ± 4 days), `quarterly` (91 ± 7 days), or `yearly` (365 ± 14 days), and
  - Amounts are identical or within a small tolerance (e.g., ±10% to tolerate FX-converted subscriptions like Netflix/Spotify).
- Detected candidates appear in **Plan → Subscriptions** with a one-tap **Track / Dismiss** action, plus predicted next renewal date and monthly-equivalent total.
- Users can also add/edit/pause subscriptions manually (including bills without SMS) and link matching transactions. Upcoming renewal dates surface as **in-app indicators** on Plan (OS push notifications/alarms deferred out of v1).

### 6.6 Budgets & Goals
- **Budgets:** Period (`weekly` | `monthly` | `one_off`), optional scope (`all spending` or selected categories/accounts), limit in minor units. Shows spent, remaining, pace vs. elapsed period, and over-budget warning. Transfers are excluded.
- **Goals:** Name, target amount (`target_minor`), current saved (`current_minor`), optional target date, optional linked savings account (or manual contributions ledger). Shows percentage complete, remaining amount, and required monthly saving to hit the target date.

### 6.7 CSV Export
- Triggered from **Txns → Export CSV**.
- Exports either the currently filtered view or all transactions as RFC 4180 UTF-8 CSV:
  `date,time,direction,amount_lkr,merchant,raw_merchant,category,labels,account,balance_after_lkr,notes,source`
- Uses integer-formatted decimal strings (no floating-point artifacts) and escapes formulas (`=`, `+`, `-`, `@` prefix handling if opened in spreadsheets? *builder call: safe quoting for sure; optional formula-neutralization only if needed without corrupting negative numbers*).
- Saved via Android Storage Access Framework (`ACTION_CREATE_DOCUMENT`) or shared via system share sheet.

---

## 7. Data Model (SQLite / sqlite3mc — High-Level)

All monetary amounts stored as `INTEGER` LKR minor units (cents, e.g., `Rs. 3,450.00` = `345000`). Timestamps stored as Unix epoch milliseconds (`INTEGER`). Single-currency (`LKR`) invariant across v1.

- `accounts` (`id`, `bank_key`, `name`, `account_hint`, `account_type`: `savings` | `current` | `cash`, `balance_minor`, `balance_updated_at`, `color_hex`, `is_archived`, `merged_into_id`)
- `sms_templates` (`id`, `sender_pattern`, `name`, `direction`, `anchors_json`, `regex_override`, `priority`, `is_builtin`, `is_enabled`, `sample_body`, `created_at`)
- `unparsed_sms` (`id`, `sender`, `body`, `received_at`, `sms_hash` UNIQUE, `status`: `pending` | `parsed` | `ignored`)
- `categories` (`id`, `name`, `icon_key`, `color_hex`, `is_income`, `is_system`)
- `transactions` (`id`, `account_id`, `direction`, `amount_minor`, `merchant`, `raw_merchant`, `category_id`, `labels_json`, `balance_after_minor`, `occurred_at`, `source`: `sms` | `manual`, `sms_hash` UNIQUE nullable, `template_id`, `transfer_pair_id`, `subscription_id`, `notes`, `is_excluded`)
- `rules` (`id`, `name`, `match_field`, `match_pattern`, `direction_filter`, `min_amount_minor`, `max_amount_minor`, `set_category_id`, `set_merchant`, `add_labels_json`, `priority`, `is_enabled`)
- `subscriptions` (`id`, `merchant_key`, `display_name`, `amount_minor`, `cadence`, `next_due_at`, `account_id`, `category_id`, `status`: `candidate` | `active` | `paused` | `dismissed`, `last_paid_at`)
- `budgets` (`id`, `name`, `period`, `limit_minor`, `category_ids_json`, `account_ids_json`, `start_at`, `end_at`, `is_enabled`)
- `goals` (`id`, `name`, `target_minor`, `current_minor`, `target_date`, `linked_account_id`, `icon_key`, `color_hex`, `is_completed`)
- `goal_contributions` (`id`, `goal_id`, `amount_minor`, `note`, `created_at`)
- `settings` (`key` PRIMARY KEY, `value_json`) — theme mode, accent seed, dynamic color toggle, biometric lock toggle, ignored SMS senders.

---

## 8. Visual Design & Navigation *(user's chosen Editorial M3 direction)*

- **Style:** Editorial Material 3 — crisp, high-contrast surfaces, hairline dividers instead of nested boxes, generous whitespace, oversized **tabular numerals** for balances and amounts, and restrained use of one signal accent.
- **Modes:** `Light` (warm off-white `#FAFAF8`), `Dark` (charcoal `#121316`), `OLED` (true black `#0A0A0B`), plus `System` follow.
- **Color customization:** 5 preset Material 3 accent seeds (**Cobalt**, **Emerald**, **Amber**, **Rose**, **Violet**) + optional **Android Wallpaper Dynamic Color** toggle (`dynamic_color` package on Android 12+).
- **Typography:** Bundled open-source **Google Sans** (SIL OFL 1.1) — Regular, Medium, SemiBold, Bold — with `FontFeature.tabularFigures()` applied to all monetary amounts and balance lists.
- **Bottom Navigation (4 tabs):**
  1. **Home:** Net total balance (tap to hide/privacy-mask), month spend vs. budget line, compact per-bank balance list (tap to filter), contextual unparsed-SMS notice (shown only when `pending > 0`), recent transactions, quick `+` menu (`Add Transaction` / `Add SMS Format`).
  2. **Txns:** Full searchable/filterable ledger (account, category, direction, date range, uncategorized), linked transfer chips, bulk recategorize, **Export CSV** action.
  3. **Plan:** Segmented control switching cleanly between **Budgets**, **Goals**, and **Subscriptions** (including auto-detected subscription candidates at the top).
  4. **Rules:** Unparsed SMS queue & **SMS Formats** library (launches Auto-Guess & Confirm builder), **Auto-Rules** (merchant/category), **Accounts** (add/edit/merge), **Appearance & Security** (Light/Dark/OLED, accents, dynamic color, biometric/PIN lock).
- **Deferred (final phase):** Home-screen widgets (net balance / recent transactions / budget snapshot) built with native Android Glance/AppWidgets reading summary snapshots written when the DB updates.

---

## 9. Testing Strategy

- **Rust unit & fixture tests (`cargo test` on Windows — fast, no emulator):**
  - SMS parser fixture suite covering synthetic fixtures and every built-in Sri Lankan bank sample (once supplied by user), OTP/promo/non-LKR filtering, and edge cases (commas, missing decimals, missing balance).
  - Auto-Guess extractor & anchor-template compiler round-trip tests (compile from spans → match new messages with varied amounts/merchants/dates → verify backfill).
  - Internal transfer matching tests (exact match inside window, non-matching same-amount different-day purchases).
  - Merchant normalization, rule precedence, subscription cadence detector (including ±10% drift), budget/goal math, and CSV RFC 4180 export tests.
  - SQLite/`sqlite3mc` round-trip test (open encrypted DB with key, reject wrong key, migrations run cleanly, dedupe constraint holds).
- **Flutter widget & integration tests:**
  - Theme switching (Light / Dark / OLED + preset accents + tabular numerals rendering).
  - Auto-Guess & Confirm builder flow (mocked FRB API: adjust a field via tap-to-tag, confirm backfill count).
  - Core navigation smoke tests across Home, Txns, Plan, Rules.
- **On-device Android verification:**
  - Real `READ_SMS` inbox scan timing benchmark (confirm Rust parses thousands of SMS in sub-second time and surfaces accurate metrics!).
  - Live `RECEIVE_SMS` capture while app is foregrounded, backgrounded, and killed.
  - `FLAG_SECURE` verification + SAF CSV export verification.
  - Release APK manifest audit confirming `INTERNET` permission is absent.

---

## 10. Left to the Builder

- Exact Flutter state management choice (`Riverpod`, `ChangeNotifier`, or `ValueNotifier` — keep it minimal and avoid unnecessary boilerplate).
- Exact anchor-template JSON schema and heuristic scoring weights in Rust (as long as the Auto-Guess round-trip and live match preview work reliably).
- Exact `flutter_rust_bridge` v2 directory scaffolding and `cargo-ndk` build scripts (including Gradle integration for `.so` bundling).
- Exact `Google Sans` open-source font package source (verify SIL OFL 1.1 license and include `OFL.txt` + attribution).
- Exact built-in Sri Lankan merchant/category seed dictionary (editable by user).
- Exact migration numbering and SQL indexes (index `occurred_at`, `account_id`, `sms_hash`, `transfer_pair_id`).
- Exact animation/transition polish and empty-state copy, staying true to the Editorial M3 direction.
- Home-screen widget visual design and refresh cadence (deferred until after core v1 is complete).
