# SMS Transaction Notifications Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Parse incoming bank SMS immediately in the background via Rust JNI and show a minimal native Android notification (signed transaction amount + category) whenever the app is closed or backgrounded, while keeping home-screen widgets and active Flutter UI in sync.

**Architecture:** `SmsReceiver` continues encrypting incoming SMS into `SharedPreferences` under `SmsReceiver.lock` (now keyed by unique `queueId`s), then uses `goAsync()` to trigger `SmsIngestCoordinator`, which calls a panic-guarded JNI entrypoint in `libmoneyyyy_core.so`. Rust shares `api::DB` in-process, checks `onboarding_done` and `notifications_enabled` (defaulting to `false`), ingests the batch, filters to SMS received within the last 10 minutes, and returns notification items plus a single-source-of-truth widget snapshot for `WidgetSnapshotStore` and active `MainActivity` refresh.

**Tech Stack:** Rust (`moneyyyy_core`, `rusqlite` / `sqlite3mc`, `serde_json`, `chrono`, `jni` on `target_os = "android"`), `flutter_rust_bridge` v2.13.0, Android Kotlin (`NotificationCompat`, `NotificationManagerCompat`, `BroadcastReceiver.goAsync()`, `MethodChannel`), Flutter / Dart Material 3 (`flutter_test`, `cargo test`).

**Spec:** `docs/superpowers/specs/2026-12-24-sms-notifications-design.md`

## Global Constraints

- Offline-only privacy model: never add `android.permission.INTERNET` to `android/app/src/main/AndroidManifest.xml`; keep `android:allowBackup="false"` and release `FLAG_SECURE`.
- Minimum Android SDK is 26 (`minSdk >= 26`); `POST_NOTIFICATIONS` runtime permission is required on Android 13+ (API 33+).
- Notification content: signed amount (`-Rs. 1,250.00`, `+Rs. 25,000.00`, `Transfer · Rs. 10,000.00`) as title and **category name only** as body; no account balance, no merchant name, no unparsed-SMS alerts, and `NotificationCompat.VISIBILITY_PRIVATE` with public fallback `"New transaction"`.
- Suppress notifications when `MainActivity` is resumed in the foreground or during foreground drains.
- All integer money values remain in integer minor units (`i64` / `int`); SLST is `UTC+05:30`.
- Cross-platform host tests (`cargo test --manifest-path rust/Cargo.toml` and `flutter test`) must pass on Windows without an Android emulator; Android-only `jni` code is gated behind `#[cfg(target_os = "android")]`.

## Review Focus

1. **Concurrent `onReceive` enqueue while background `ackQueuedIds` runs:** `SmsReceiver.enqueue` assigns unique `queueId`s and `ackQueuedIds` removes only those IDs under `SmsReceiver.lock`, preventing lost or double-acked SMS (`Task 4`).
2. **Pre-onboarding SMS held on disk, then drained after onboarding:** `ingest_sms_for_notification` skips without modifying DB when `onboarding_done != true`, and the 10-minute recency filter (`now_ms - received_at_ms <= 600_000`) stops old SMS from flooding notifications once drained (`Task 2`).
3. **Upgrading Android <= 12 user with no `notifications_enabled` setting:** Missing setting defaults to `false` so existing users do not receive unsolicited alerts (`Task 2`, `Task 6`).
4. **Returning from Android system notification settings after permanent denial:** `AppState._pendingEnableNotifications` flips `notifications_enabled` to `true` on resume only when OS permission and `tx_alerts` channel are both enabled (`Task 6`, `Task 7`).
5. **Unexpected Rust panic across JNI boundary:** `run_jni_safe` wraps execution in `std::panic::catch_unwind` and returns a structured error JSON so the app process does not abort and SMS remain queued (`Task 3`).

---

## File Structure

```text
moneyyyy/
├── rust/
│   ├── Cargo.toml                                        # [target.'cfg(target_os = "android")'.dependencies] jni
│   ├── src/
│   │   ├── lib.rs                                        # #[cfg(target_os = "android")] pub mod android_jni
│   │   ├── db/mod.rs                                     # PRAGMA busy_timeout = 5000
│   │   ├── sms/mod.rs                                    # IngestBatchDetail, InsertedTxInfo exports
│   │   ├── sms/ingest.rs                                 # ingest_sms_batch_detailed returning (tx_id, received_at_ms)
│   │   ├── api/mod.rs                                    # Idempotent init_db, get_widget_snapshot, ingest_sms_for_notification
│   │   └── android_jni.rs                                # catch_unwind + Java_com_heshanj_mudal_NativeSmsBridge_ingestSmsBatchJson
│   └── tests/
│       ├── sms_ingest_test.rs                            # Detailed insert IDs + pending unparsed backfill tests
│       └── api_test.rs                                   # Notification coordinator, recency, onboarding gate, widget snapshot, panic guard
├── android/app/src/main/
│   ├── AndroidManifest.xml                               # POST_NOTIFICATIONS permission
│   ├── res/drawable/ic_stat_mudal.xml                    # Monochrome status-bar vector icon
│   └── kotlin/com/heshanj/mudal/
│       ├── NativeSmsBridge.kt                            # System.loadLibrary + external fun ingestSmsBatchJson
│       ├── NotificationHelper.kt                         # tx_alerts channel, effective permission check, VISIBILITY_PRIVATE, FLAG_IMMUTABLE tap
│       ├── SmsReceiver.kt                                # queueId entries, peekQueuedEntries, ackQueuedIds, goAsync() trigger
│       ├── SmsIngestCoordinator.kt                       # Serialized executor, foreground flag, JNI drain + widget + notify + UI ping
│       └── MainActivity.kt                               # onResume/onPause foreground flag, permissions, settings intent, drainQueuedSms, tap extras
├── lib/
│   ├── platform/android_bridge.dart                      # drainQueuedSms, has/requestNotificationPermission, openNotificationSettings, consumePendingTab
│   ├── state/app_state.dart                              # notificationsEnabled, effective state, pending-enable resume, getWidgetSnapshot, callbacks
│   ├── features/shell/home_shell.dart                    # Pending tab + live onOpenTabRequested switching to Activity
│   ├── features/onboarding/onboarding_screen.dart        # Explicit Transaction alerts opt-in / decline control
│   ├── features/rules/rules_screen.dart                  # Transaction alerts switch with permanent-denial settings redirect
│   └── src/rust/                                         # FRB regenerated Dart bindings for WidgetSnapshotDto / getWidgetSnapshot
└── test/
    ├── android_bridge_test.dart                          # New AndroidBridge method channel contracts
    ├── core_screens_test.dart                            # Fake repository stubs + AppState notification & widget snapshot tests
    ├── sms_builder_screen_test.dart                      # Fake repository stubs
    ├── theme_and_shell_test.dart                         # Fake repository stubs
    └── notifications_ui_test.dart                        # Onboarding opt-in/decline & Settings switch widget tests
```

---

### Task 1: SQLite Busy Timeout, Idempotent `init_db`, and Detailed SMS Ingestion

**Files:**
- Modify: `rust/src/db/mod.rs:34-65`
- Modify: `rust/src/sms/mod.rs:19-99`
- Modify: `rust/src/sms/ingest.rs:15-130`
- Modify: `rust/src/api/mod.rs:305-325`
- Test: `rust/tests/sms_ingest_test.rs`, `rust/tests/api_test.rs`

**Interfaces:**
- Produces:
  - `pub struct InsertedTxInfo { pub id: i64, pub received_at_ms: i64 }` in `crate::sms`
  - `pub struct IngestBatchDetail { pub report: IngestReport, pub inserted: Vec<InsertedTxInfo> }` in `crate::sms`
  - `pub fn ingest_sms_batch_detailed(db: &Database, batch: &[RawSms]) -> Result<IngestBatchDetail, CoreError>` in `crate::sms`
  - Idempotent `pub fn init_db(db_path: String, key: Vec<u8>) -> Result<(), String>` in `crate::api`
  - `PRAGMA busy_timeout = 5000;` in `crate::db::open_encrypted`

- [ ] **Step 1: Write the failing tests in `rust/tests/sms_ingest_test.rs` and `rust/tests/api_test.rs`**

In `rust/tests/sms_ingest_test.rs`:
```rust
#[test]
fn ingest_sms_batch_detailed_returns_inserted_tx_ids_and_skips_duplicates() {
    let db = open_in_memory_for_test();
    let batch = vec![
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: 1_700_000_040_000,
        },
        RawSms {
            sender: "COMBANK".to_string(),
            body: "Rs. 3,450.00 debited from A/C XX1234 for POS purchase at KEELLS SUPER. Avl Bal Rs. 45,200.50".to_string(),
            received_at_ms: 1_700_000_044_000,
        },
    ];
    let detail = moneyyyy_core::sms::ingest_sms_batch_detailed(&db, &batch).unwrap();
    assert_eq!(detail.report.parsed, 1);
    assert_eq!(detail.report.duplicates, 1);
    assert_eq!(detail.inserted.len(), 1);
    assert!(detail.inserted[0].id > 0);
    assert_eq!(detail.inserted[0].received_at_ms, 1_700_000_040_000);
}
```
In `rust/tests/api_test.rs`:
```rust
#[test]
fn init_db_is_idempotent_when_already_initialized() {
    let _guard = TEST_LOCK.lock().unwrap();
    let _ = close_db();
    let path = test_db_path("idempotent_init");
    let _cleanup = DbCleanup(path.clone());
    let key = vec![0x42u8; 32];

    init_db(path.clone(), key.clone()).unwrap();
    upsert_account(AccountUpsertDto {
        id: None,
        bank_key: "COMBANK".to_string(),
        name: "ComBank".to_string(),
        account_hint: Some("1234".to_string()),
        account_type: "savings".to_string(),
        balance_minor: 100_000,
        color_hex: None,
        is_archived: false,
    })
    .unwrap();

    // Second init_db must succeed without clobbering the active handle.
    init_db(path, key).unwrap();
    assert_eq!(list_accounts(false).unwrap().len(), 1);
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml ingest_sms_batch_detailed`
Expected: FAIL (`unresolved import` / missing symbol)

- [ ] **Step 3: Implement `busy_timeout`, `ingest_sms_batch_detailed`, and idempotent `init_db`**

- In `rust/src/db/mod.rs` (`open_encrypted`), execute `PRAGMA busy_timeout = 5000;` right after `PRAGMA journal_mode = WAL;`.
- In `rust/src/sms/mod.rs`, define and re-export `InsertedTxInfo { pub id: i64, pub received_at_ms: i64 }`, `IngestBatchDetail { pub report: IngestReport, pub inserted: Vec<InsertedTxInfo> }`, and `ingest_sms_batch_detailed`.
- In `rust/src/sms/ingest.rs`, implement `ingest_sms_batch_detailed(db: &Database, batch: &[RawSms]) -> Result<IngestBatchDetail, CoreError>` capturing the `i64` returned by `insert_parsed_transaction` along with each SMS's `received_at_ms` (both for newly parsed pending rows and incoming `batch` rows). Have `ingest_sms_batch` delegate to `ingest_sms_batch_detailed` and return `detail.report`.
- In `rust/src/api/mod.rs` (`init_db`), check `if guard.is_some() { return Ok(()); }` while holding `DB.lock()` before opening the encrypted DB (only open & seed when `None`).

- [ ] **Step 4: Run tests to verify they pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add rust/src/db/mod.rs rust/src/sms/mod.rs rust/src/sms/ingest.rs rust/src/api/mod.rs rust/tests/sms_ingest_test.rs rust/tests/api_test.rs
git commit -m "feat(rust): add detailed sms ingest ids, busy_timeout, and idempotent init_db"
```

---

### Task 2: Rust Widget Snapshot & Notification Ingestion Coordinator

**Files:**
- Modify: `rust/src/api/mod.rs` (DTOs, `get_widget_snapshot`, `compute_widget_snapshot`, `ingest_sms_for_notification`, `slst_day_bounds`)
- Regenerate FRB bindings: `lib/src/rust/api.dart`, `lib/src/rust/frb_generated*.dart`, `rust/src/frb_generated.rs`
- Test: `rust/tests/api_test.rs`

**Interfaces:**
- Consumes: `crate::sms::ingest_sms_batch_detailed` (`Task 1`)
- Produces:
  - `pub struct GoalSnapshotDto { pub name: String, pub current_minor: i64, pub target_minor: i64, pub percent: f64 }`
  - `pub struct WidgetSnapshotDto { pub today_spent_minor: i64, pub today_date_slst: String, pub goals: Vec<GoalSnapshotDto> }`
  - `pub fn get_widget_snapshot(now_ms: i64) -> Result<WidgetSnapshotDto, String>` (FRB-exposed)
  - `#[derive(Debug, Clone, Serialize, Deserialize)] pub struct NotificationTxDto { pub id: i64, pub direction: String, pub amount_minor: i64, pub category_name: String }`
  - `#[derive(Debug, Clone, Serialize, Deserialize)] pub struct NotificationBatchResult { pub skipped_not_onboarded: bool, pub notifications_enabled: bool, pub report: IngestReportDto, pub transactions: Vec<NotificationTxDto>, pub widget_snapshot: WidgetSnapshotDto }` (derive `Serialize, Deserialize` on `IngestReportDto`, `WidgetSnapshotDto`, `GoalSnapshotDto` as well; annotate non-FRB structs with `#[frb(ignore)]` if needed, or keep internal helper types non-FRB)
  - `pub fn ingest_sms_for_notification(db_path: &str, key: &[u8], batch: &[RawSms], now_ms: i64) -> Result<NotificationBatchResult, CoreError>` (pure Rust, callable from both tests and Task 3 JNI)

- [ ] **Step 1: Write the failing tests in `rust/tests/api_test.rs`**

Add tests pinning every spec rule:
1. `ingest_for_notification_skips_before_onboarding`: when `onboarding_done` is absent or `false`, returns `skipped_not_onboarded == true`, inserts 0 transactions, and leaves `transactions` empty.
2. `ingest_for_notification_defaults_notifications_enabled_to_false`: when `onboarding_done == true` and `notifications_enabled` is absent, `notifications_enabled == false`; when `notifications_enabled == true`, returns `true`.
3. `ingest_for_notification_filters_old_backlog_to_10_minutes_and_handles_transfers`: batch with (a) SMS 15 minutes old (`now_ms - 15 * 60_000`), (b) two recent transfer-pair SMS 2 minutes old (`now_ms - 120_000`), and (c) recent expense SMS 1 minute old (`now_ms - 60_000`) -> all persist in ledger, but `transactions` contains only the recent ones, with the paired transfer reporting `direction == "transfer"` and `category_name == "Transfer"`.
4. `ingest_for_notification_deduplicates_identical_sms`: duplicate SMS in a second call produces `transactions.is_empty()` and `report.duplicates == 1`.
5. `get_widget_snapshot_computes_slst_today_spend_and_top_three_goals`: verifies excluded expenses are ignored, SLST day boundaries work at UTC+05:30, and goals sort incomplete-first then descending `percent`, capped at 3.

- [ ] **Step 2: Run tests to verify they fail**

Run: `cargo test --manifest-path rust/Cargo.toml ingest_for_notification`
Expected: FAIL (`unresolved import`)

- [ ] **Step 3: Implement `compute_widget_snapshot`, `get_widget_snapshot`, and `ingest_sms_for_notification` in `rust/src/api/mod.rs` and regenerate FRB bindings**

- Ensure `api::DB` initialization helper `ensure_db_open(db_path: &str, key: &[u8]) -> Result<(), CoreError>` is shared by `init_db` and `ingest_sms_for_notification`.
- Inside `ingest_sms_for_notification`:
  - Read `settings` keys `'onboarding_done'` (must parse to `true`, else return `skipped_not_onboarded: true`) and `'notifications_enabled'` (default `false` when absent or non-bool).
  - Run `sms::ingest_sms_batch_detailed`, and if `report.parsed > 0`, run `subs::detect_subscription_candidates`.
  - Filter `detail.inserted` to `now_ms.saturating_sub(item.received_at_ms) <= 10 * 60 * 1000 && item.received_at_ms <= now_ms + 60_000`.
  - For each qualifying `tx_id`, query `transactions LEFT JOIN categories` (`id`, `direction`, `amount_minor`, `COALESCE(c.name, 'Uncategorized')`) *after* transfer pairing.
  - Compute `widget_snapshot` via `compute_widget_snapshot(conn, now_ms)`.
- Regenerate FRB bindings so Dart gets `WidgetSnapshotDto`, `GoalSnapshotDto`, and `getWidgetSnapshot`.

Run codegen: `flutter_rust_bridge_codegen generate`

- [ ] **Step 4: Run tests to verify they pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add rust/src/api/mod.rs rust/src/frb_generated.rs rust/tests/api_test.rs lib/src/rust/
git commit -m "feat(rust): add notification ingest coordinator and widget snapshot api"
```

---

### Task 3: Panic-Safe Android JNI Entrypoint & Kotlin `NativeSmsBridge`

**Files:**
- Modify: `rust/Cargo.toml:10-24`
- Modify: `rust/src/lib.rs:1-9`
- Create: `rust/src/android_jni.rs`
- Create: `android/app/src/main/kotlin/com/heshanj/mudal/NativeSmsBridge.kt`
- Test: `rust/tests/api_test.rs` (panic-guard helper test on host)

**Interfaces:**
- Consumes: `crate::api::ingest_sms_for_notification` (`Task 2`)
- Produces:
  - `pub fn run_jni_safe_json<F>(f: F) -> String where F: FnOnce() -> Result<String, CoreError>` (exposed in `crate::api` or `crate::error` for host testing, used by `android_jni.rs`)
  - Android JNI symbol `Java_com_heshanj_mudal_NativeSmsBridge_ingestSmsBatchJson(env, _class, db_path, db_key, batch_json, now_ms) -> jstring`
  - Kotlin `object NativeSmsBridge { external fun ingestSmsBatchJson(dbPath: String, dbKey: ByteArray, batchJson: String, nowMs: Long): String }`

- [ ] **Step 1: Write the failing host test for the panic-catching JSON wrapper in `rust/tests/api_test.rs`**

```rust
#[test]
fn run_jni_safe_json_catches_panics_and_returns_error_json() {
    let out = moneyyyy_core::api::run_jni_safe_json(|| -> Result<String, moneyyyy_core::error::CoreError> {
        panic!("simulated unexpected panic");
    });
    let val: serde_json::Value = serde_json::from_str(&out).expect("valid error json");
    assert!(val["error"].as_str().unwrap_or("").contains("panic"));
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `cargo test --manifest-path rust/Cargo.toml run_jni_safe_json`
Expected: FAIL (`run_jni_safe_json` not found)

- [ ] **Step 3: Implement `run_jni_safe_json`, `rust/src/android_jni.rs`, and `NativeSmsBridge.kt`**

- In `rust/Cargo.toml`, add:
  ```toml
  [target.'cfg(target_os = "android")'.dependencies]
  jni = "0.21"
  ```
- In `rust/src/lib.rs`, add `#[cfg(target_os = "android")] pub mod android_jni;`.
- Implement `run_jni_safe_json` in `rust/src/api/mod.rs` using `std::panic::catch_unwind(std::panic::AssertUnwindSafe(f))`, returning `serde_json::json!({ "error": msg }).to_string()` on `Err` or panic.
- In `rust/src/android_jni.rs`, implement `Java_com_heshanj_mudal_NativeSmsBridge_ingestSmsBatchJson`, converting `JString` / `JByteArray`, parsing `batch_json` into `Vec<RawSms>`, calling `ingest_sms_for_notification`, and returning JSON via `env.new_string(...)` (falling back safely if `new_string` errors).
- Create `android/app/src/main/kotlin/com/heshanj/mudal/NativeSmsBridge.kt` loading `System.loadLibrary("moneyyyy_core")` in `init` and declaring `external fun ingestSmsBatchJson(dbPath: String, dbKey: ByteArray, batchJson: String, nowMs: Long): String`.

- [ ] **Step 4: Run Rust tests to verify they pass**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add rust/Cargo.toml rust/src/lib.rs rust/src/api/mod.rs rust/src/android_jni.rs rust/tests/api_test.rs android/app/src/main/kotlin/com/heshanj/mudal/NativeSmsBridge.kt
git commit -m "feat(jni): add panic-guarded Rust JNI bridge for SMS ingestion"
```

---

### Task 4: Race-Free `SmsReceiver` Queue, `NotificationHelper`, and `SmsIngestCoordinator`

**Files:**
- Modify: `android/app/src/main/AndroidManifest.xml:1-8`
- Create: `android/app/src/main/res/drawable/ic_stat_mudal.xml`
- Modify: `android/app/src/main/kotlin/com/heshanj/mudal/SmsReceiver.kt`
- Create: `android/app/src/main/kotlin/com/heshanj/mudal/NotificationHelper.kt`
- Create: `android/app/src/main/kotlin/com/heshanj/mudal/SmsIngestCoordinator.kt`

**Interfaces:**
- Consumes:
  - `NativeSmsBridge.ingestSmsBatchJson` (`Task 3`)
  - `SecureKeyStore.getOrCreateDbKey`, `WidgetSnapshotStore.saveAndNotify`, `WidgetSnapshotStore.formatLkr`
- Produces:
  - `SmsReceiver.peekQueuedEntries(context): List<QueuedSmsEntry>` (with `queueId`, `sender`, `body`, `receivedAtMs`)
  - `SmsReceiver.ackQueuedIds(context, ids: Set<String>)`
  - `NotificationHelper.hasEffectivePermission(context): Boolean`, `NotificationHelper.isChannelBlocked(context): Boolean`, `NotificationHelper.postTransactionNotifications(context, txs: List<TxAlert>)`
  - `SmsIngestCoordinator.setForeground(inForeground: Boolean)`, `SmsIngestCoordinator.setListener(listener: IngestListener?)`, `SmsIngestCoordinator.drain(context, allowNotifications: Boolean): DrainResult`

- [ ] **Step 1: Add `POST_NOTIFICATIONS` permission and monochrome status-bar icon**

- Add `<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />` to `android/app/src/main/AndroidManifest.xml`.
- Create `android/app/src/main/res/drawable/ic_stat_mudal.xml` (24dp monochrome white vector icon for notification smallIcon).

- [ ] **Step 2: Update `SmsReceiver.kt` for ID-based queue entries and `goAsync()` background trigger**

- In `SmsReceiver.enqueue`, attach `"queueId" to UUID.randomUUID().toString()` to every queued JSON object under `SmsReceiver.lock`.
- Add `data class QueuedSmsEntry(val queueId: String, val sender: String, val body: String, val receivedAtMs: Long)`.
- Implement `peekQueuedEntries(context)` (assigning/persisting or generating fallback IDs only if legacy entries lack `queueId`—if assigning in `peekQueuedEntries` under `SmsReceiver.lock`, persist the upgraded IDs atomically so `ackQueuedIds` matches them) and `ackQueuedIds(context, ids: Set<String>)` under `SmsReceiver.lock`. Keep existing `peekQueuedSms` / `ackQueuedSms(count)` working cleanly.
- In `SmsReceiver.onReceive`, after `enqueue(...)`, call `val pendingResult = goAsync()` and dispatch `SmsIngestCoordinator.drainFromBroadcast(context.applicationContext, pendingResult)` (guaranteed `pendingResult.finish()` in `finally`).

- [ ] **Step 3: Implement `NotificationHelper.kt`**

- `ensureChannel(context)`: creates `NotificationChannel("tx_alerts", "Transaction alerts", NotificationManager.IMPORTANCE_DEFAULT)`.
- `hasEffectivePermission(context)`: checks `NotificationManagerCompat.from(context).areNotificationsEnabled()`, `POST_NOTIFICATIONS` on `Build.VERSION.SDK_INT >= 33`, and `getNotificationChannel("tx_alerts")?.importance != NotificationManager.IMPORTANCE_NONE`.
- `isChannelBlocked(context)`: ensures channel exists, returns `getNotificationChannel("tx_alerts")?.importance == NotificationManager.IMPORTANCE_NONE`.
- `postTransactionNotifications(context, txs)`:
  - Guards on `hasEffectivePermission(context)`.
  - If `txs.size > 3`, post the latest 2 individually plus 1 summary notification (`"N new transactions"` / `"Tap to view in Activity"`) or cap at 3; for 1–3 items, post each with ID `(tx.id % Int.MAX_VALUE).toInt()`.
  - Title: `expense` -> `"-${WidgetSnapshotStore.formatLkr(tx.amountMinor)}"`, `income` -> `"+${WidgetSnapshotStore.formatLkr(tx.amountMinor)}"`, `transfer` -> `"Transfer · ${WidgetSnapshotStore.formatLkr(tx.amountMinor)}"`.
  - Text: `tx.categoryName` only.
  - `setVisibility(NotificationCompat.VISIBILITY_PRIVATE)` + `setPublicVersion(...)` with title `"New transaction"`.
  - `setContentIntent(...)` using `PendingIntent.getActivity(context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)` with `intent.putExtra(EXTRA_OPEN_TAB, "activity")` and `Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP`.

- [ ] **Step 4: Implement `SmsIngestCoordinator.kt`**

- Single-threaded executor (`Executors.newSingleThreadExecutor()`) + `@Volatile var isForeground: Boolean = false` + weak/nullable listener callback for active `MainActivity`.
- `drain(context, allowNotifications)`:
  - Check `File(context.filesDir, "moneyyyy.db").exists()`; if false, return skipped.
  - `SmsReceiver.peekQueuedEntries(context)`; if empty, return empty counts.
  - Build JSON array of `{ sender, body, receivedAtMs }`, call `NativeSmsBridge.ingestSmsBatchJson(dbPath, SecureKeyStore.getOrCreateDbKey(context), batchJson, System.currentTimeMillis())`.
  - Parse JSON; if `"error"` present or `skipped_not_onboarded == true`, return without acking.
  - Otherwise:
    1. `SmsReceiver.ackQueuedIds(context, drainedIds)`.
    2. `WidgetSnapshotStore.saveAndNotify(...)` using `widget_snapshot` from JSON.
    3. If `allowNotifications && notificationsEnabled`, call `NotificationHelper.postTransactionNotifications(...)`.
    4. If `parsed > 0 || queuedUnparsed > 0` (or `transactions.isNotEmpty()`), notify attached `MainActivity` listener.

- [ ] **Step 5: Commit**

```bash
git add android/app/src/main/AndroidManifest.xml android/app/src/main/res/drawable/ic_stat_mudal.xml android/app/src/main/kotlin/com/heshanj/mudal/SmsReceiver.kt android/app/src/main/kotlin/com/heshanj/mudal/NotificationHelper.kt android/app/src/main/kotlin/com/heshanj/mudal/SmsIngestCoordinator.kt
git commit -m "feat(android): add race-free SMS queue, notification helper, and ingest coordinator"
```

---

### Task 5: `MainActivity` & `AndroidBridge` Channel Contracts

**Files:**
- Modify: `android/app/src/main/kotlin/com/heshanj/mudal/MainActivity.kt`
- Modify: `lib/platform/android_bridge.dart`
- Modify: `test/android_bridge_test.dart`

**Interfaces:**
- Consumes: `SmsIngestCoordinator`, `NotificationHelper` (`Task 4`)
- Produces:
  - `AndroidBridge` methods:
    - `Future<Map<String, int>?> drainQueuedSms()` (calls `'drainQueuedSms'`)
    - `Future<bool> hasNotificationPermission()` (calls `'hasNotificationPermission'`)
    - `Future<bool> requestNotificationPermission()` (calls `'requestNotificationPermission'`)
    - `Future<void> openNotificationSettings()` (calls `'openNotificationSettings'`)
    - `Future<String?> consumePendingTab()` (calls `'consumePendingTab'`)
    - `void setEventHandlers({ VoidCallback? onTransactionsIngested, ValueChanged<String>? onOpenTabRequested })`

- [ ] **Step 1: Write the failing unit tests in `test/android_bridge_test.dart`**

Add tests asserting exact channel names and return parsing for:
- `drainQueuedSms()` -> returns `{ 'parsed': 1, 'queuedUnparsed': 0, 'ignored': 0, 'duplicates': 0 }` or `null` when skipped.
- `hasNotificationPermission()` -> `true` / `false`.
- `requestNotificationPermission()` -> `true` / `false`.
- `openNotificationSettings()` -> invokes `'openNotificationSettings'`.
- `consumePendingTab()` -> returns `'activity'` or `null`.
- Incoming `MethodCall` handlers `'onTransactionsIngested'` and `'onOpenTabRequested'` invoke registered Dart callbacks.

- [ ] **Step 2: Run `flutter test test/android_bridge_test.dart` to verify it fails**

Run: `flutter test test/android_bridge_test.dart`
Expected: FAIL (methods not defined on `AndroidBridge`)

- [ ] **Step 3: Implement `MainActivity.kt` and `lib/platform/android_bridge.dart`**

- In `MainActivity.kt`:
  - Track `onResume()` -> `SmsIngestCoordinator.setForeground(true)` and `onPause()` -> `SmsIngestCoordinator.setForeground(false)`.
  - Register `SmsIngestCoordinator` listener to invoke `methodChannel.invokeMethod("onTransactionsIngested", null)` on UI thread.
  - Capture `NotificationHelper.EXTRA_OPEN_TAB` in `onCreate` (`pendingTab`) and `onNewIntent` (invoke `"onOpenTabRequested"` on UI thread).
  - Implement method handlers: `drainQueuedSms` (runs `SmsIngestCoordinator.drain(applicationContext, allowNotifications = false)` on `ioExecutor`), `hasNotificationPermission`, `requestNotificationPermission` (`Build.VERSION.SDK_INT >= 33` runtime `POST_NOTIFICATIONS` request with `REQUEST_NOTIFICATION_PERMISSION = 7003`, checking effective `NotificationHelper.hasEffectivePermission` in `onRequestPermissionsResult`), `openNotificationSettings` (`ACTION_CHANNEL_NOTIFICATION_SETTINGS` for `tx_alerts` when `NotificationHelper.isChannelBlocked`, else `ACTION_APP_NOTIFICATION_SETTINGS`), and `consumePendingTab`.
- In `lib/platform/android_bridge.dart`, add the 5 methods and `setEventHandlers(...)` using `_channel.setMethodCallHandler(...)`.

- [ ] **Step 4: Run `flutter test test/android_bridge_test.dart` to verify it passes**

Run: `flutter test test/android_bridge_test.dart`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add android/app/src/main/kotlin/com/heshanj/mudal/MainActivity.kt lib/platform/android_bridge.dart test/android_bridge_test.dart
git commit -m "feat(bridge): wire notification permissions, atomic drain, and tap routing"
```

---

### Task 6: `AppState`, `MoneyRepository`, and `HomeShell` Integration

**Files:**
- Modify: `lib/state/app_state.dart`
- Modify: `lib/features/shell/home_shell.dart`
- Modify: `lib/main.dart` (handle `AppLifecycleState.resumed` pending-enable check)
- Modify: `test/core_screens_test.dart`, `test/sms_builder_screen_test.dart`, `test/theme_and_shell_test.dart` (add new `MoneyRepository` method stubs + `AppState` tests)

**Interfaces:**
- Consumes: `AndroidBridge` (`Task 5`), `api.getWidgetSnapshot` (`Task 2`)
- Produces:
  - `MoneyRepository` methods: `drainQueuedSms()`, `hasNotificationPermission()`, `requestNotificationPermission()`, `openNotificationSettings()`, `consumePendingTab()`, `setPlatformEventHandlers(...)`, `getWidgetSnapshot(int nowMs)`
  - `AppState` getters/methods: `notificationsEnabled`, `hasNotificationPermission`, `effectiveNotificationsEnabled`, `setNotificationsEnabled(bool)`, `enableNotificationsFromSettings()`, `handleAppResumed()`, `consumeInitialTab()`, `onOpenTabRequested` stream/callback

- [ ] **Step 1: Write the failing `AppState` tests in `test/core_screens_test.dart`**

Add tests covering:
1. Missing `notifications_enabled` setting defaults `notificationsEnabled` and `effectiveNotificationsEnabled` to `false`.
2. `effectiveNotificationsEnabled` is `false` when `notificationsEnabled == true` but `hasNotificationPermission() == false`.
3. `enableNotificationsFromSettings()` when `requestNotificationPermission()` returns `false`: calls `openNotificationSettings()`, keeps `notificationsEnabled == false`, and on subsequent `handleAppResumed()` when `hasNotificationPermission()` becomes `true`, flips `notificationsEnabled` to `true` and persists `'notifications_enabled': true`.
4. `handleAppResumed()` when `hasNotificationPermission()` is still `false` clears the pending-enable flag and leaves `notificationsEnabled == false`.

- [ ] **Step 2: Run `flutter test test/core_screens_test.dart` to verify it fails**

Run: `flutter test test/core_screens_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement `MoneyRepository`, `AppState`, `HomeShell`, `main.dart`, and test-fake stubs**

- Update `MoneyRepository` and `RustMoneyRepository` in `lib/state/app_state.dart`:
  - `RustMoneyRepository.drainQueuedSms()` delegates to `_bridge.drainQueuedSms()`, returning an `IngestReportDto?`.
  - `RustMoneyRepository.getWidgetSnapshot(nowMs)` delegates to `api.getWidgetSnapshot(nowMs: nowMs)`.
  - `AppState.syncWidgetSnapshot()` calls `repository.getWidgetSnapshot(...)` and forwards the result to `_bridge.updateWidgetSnapshot(...)` (removing the duplicated `slstDayBounds` / `buildWidgetSnapshotPayload` helpers from `lib/state/app_state.dart` and removing their legacy unit tests from `test/theme_and_shell_test.dart`, since Rust `compute_widget_snapshot` is now the single source of truth covered by Task 2).
  - `AppState.drainQueuedSmsAndIngest()` uses `repository.drainQueuedSms()` when supported (falling back to `peekQueuedSms` + `ingestSmsBatch` + `ackQueuedSms` only if `drainQueuedSms()` returns `null`/unsupported, or keep `RustMoneyRepository` returning a non-null `IngestReportDto` when drained!).
  - `AppState.loadInitial()` reads `notifications_enabled` (default `false`) and `hasNotificationPermission()`.
  - `AppState.enableNotificationsFromSettings()` tries `requestNotificationPermission()`; if granted, sets `notificationsEnabled = true`; if denied, sets `_pendingEnableNotifications = true` and calls `openNotificationSettings()`.
  - `AppState.handleAppResumed()` refreshes `hasNotificationPermission()`, completes `_pendingEnableNotifications` if permission is now granted, and drains queued SMS if `onboardingDone`.
- In `lib/main.dart`, wire `didChangeAppLifecycleState(AppLifecycleState.resumed)` to `widget.appState.handleAppResumed()`.
- In `lib/features/shell/home_shell.dart`, check `consumePendingTab()` in `initState` and listen to `appState` tab-route requests so `'activity'` selects tab index `1`.
- Add stub implementations of the new `MoneyRepository` methods in `test/core_screens_test.dart`, `test/sms_builder_screen_test.dart`, and `test/theme_and_shell_test.dart`.

- [ ] **Step 4: Run `flutter test` to verify all tests pass**

Run: `flutter test`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/state/app_state.dart lib/features/shell/home_shell.dart lib/main.dart test/core_screens_test.dart test/sms_builder_screen_test.dart test/theme_and_shell_test.dart
git commit -m "feat(state): wire notification state, pending-enable resume, and activity tap routing"
```

---

### Task 7: Onboarding Opt-In & Settings `Transaction alerts` Switch

**Files:**
- Modify: `lib/features/onboarding/onboarding_screen.dart:245-345`
- Modify: `lib/features/rules/rules_screen.dart:185-275`
- Create: `test/notifications_ui_test.dart`

**Interfaces:**
- Consumes: `AppState.effectiveNotificationsEnabled`, `AppState.setNotificationsEnabled`, `AppState.enableNotificationsFromSettings`, `AppState.requestNotificationPermission` (`Task 6`)
- Produces: Onboarding opt-in/decline UI + Settings **Transaction alerts** switch

- [ ] **Step 1: Write the failing widget tests in `test/notifications_ui_test.dart`**

1. `OnboardingScreen` renders a **Transaction alerts** card/toggle (off by default); tapping it ON calls `requestNotificationPermission()` and persists `true` when granted, or stays OFF when declined; tapping "Get started" without enabling persists `notifications_enabled = false`.
2. `RulesScreen` shows **Transaction alerts** switch OFF when `hasNotificationPermission == false` even if `notificationsEnabled == true`.
3. Toggling **Transaction alerts** ON in `RulesScreen` when permission is denied calls `enableNotificationsFromSettings()` (opening system settings) and keeps switch OFF until permission becomes granted on resume; toggling OFF sets `notificationsEnabled = false`.

- [ ] **Step 2: Run `flutter test test/notifications_ui_test.dart` to verify it fails**

Run: `flutter test test/notifications_ui_test.dart`
Expected: FAIL

- [ ] **Step 3: Implement the onboarding opt-in control and Settings switch**

- In `lib/features/onboarding/onboarding_screen.dart`: add a clean card under the SMS card for **Transaction alerts** (concise subtitle: `"Pop up amount & category when a bank SMS arrives"`, `SwitchListTile` / button starting OFF; enabling triggers `requestNotificationPermission()` and `appState.setNotificationsEnabled(granted)`; declining or leaving it off keeps `notifications_enabled = false`).
- In `lib/features/rules/rules_screen.dart`: under *Bank SMS & sorting*, add a **Transaction alerts** `SwitchListTile` bound to `widget.appState.effectiveNotificationsEnabled` (on `true` -> `widget.appState.enableNotificationsFromSettings()`, on `false` -> `widget.appState.setNotificationsEnabled(false)`).

- [ ] **Step 4: Run `flutter test` to verify all tests pass**

Run: `flutter test`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add lib/features/onboarding/onboarding_screen.dart lib/features/rules/rules_screen.dart test/notifications_ui_test.dart
git commit -m "feat(ui): add onboarding opt-in and settings transaction alerts switch"
```

---

### Task 8: Android Native Build & End-to-End Verification

**Files:**
- Rebuild `.so` outputs: `android/app/src/main/jniLibs/*/libmoneyyyy_core.so`

- [ ] **Step 1: Run full Rust test suite**

Run: `cargo test --manifest-path rust/Cargo.toml`
Expected: PASS (all unit and integration tests green)

- [ ] **Step 2: Run full Flutter test suite and analyzer**

Run:
```powershell
flutter analyze
flutter test
```
Expected: PASS (0 analyzer errors, all widget/unit tests pass)

- [ ] **Step 3: Rebuild Android Rust `.so` libraries and compile APK**

Run:
```powershell
powershell -ExecutionPolicy Bypass -File scripts/build-rust-android.ps1 -Targets arm64-v8a
flutter build apk --debug
```
Expected: `libmoneyyyy_core.so` rebuilt cleanly and debug APK builds with 0 errors.

- [ ] **Step 4: Manual emulator/device verification against all 8 acceptance criteria**

Verify on an Android 13+ emulator/device (`adb emu sms send`):
1. **App killed:** Send valid bank SMS -> notification pops up within seconds with `-Rs. X.XX` + category (no balance), widget updates, tapping opens Activity.
2. **App in foreground:** Send valid bank SMS -> UI refreshes live, no notification pops up.
3. **Locked screen:** Send SMS while screen locked -> lockscreen hides amount/category and shows `"New transaction"`.
4. **Permission denied / permanent denial:** Decline in onboarding -> stays OFF; revoke/block channel -> Settings switch reads OFF; toggle ON -> opens system settings, enable, return -> switch flips ON.
5. **Upgrading user:** Install over existing DB with no `notifications_enabled` key -> switch is OFF and no alerts pop up until opted in.
6. **Before onboarding:** Send SMS before finishing onboarding -> no notification; finish onboarding -> backlog drains silently if > 10 min old.
7. **Duplicate SMS:** Resend identical SMS within 60s -> no duplicate transaction and no duplicate notification.
8. **Back-to-back SMS:** Send two distinct bank SMS 1s apart -> both persist and post two separate notifications.
