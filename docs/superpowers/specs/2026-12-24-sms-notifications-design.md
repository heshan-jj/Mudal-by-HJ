# SMS Transaction Notifications — Design Spec

**Date:** 2026-12-24
**Status:** Ready for approval

## Intent & Why

Currently, [SmsReceiver.kt](../../../android/app/src/main/kotlin/com/heshanj/mudal/SmsReceiver.kt) only encrypts and queues incoming bank SMS in `SharedPreferences` until the user opens or resumes the app ([main.dart](../../../lib/main.dart)). As a result, no notification is shown when a bank transaction happens, and home-screen widgets stay stale until the app is opened.

This design moves live SMS ingestion to run immediately in the background when a bank SMS arrives (via a direct Rust JNI entrypoint in `libmoneyyyy_core.so`), pops up a concise native Android notification showing **the transaction amount and category**, refreshes home-screen widgets, and updates the foreground UI if the app is already open.

## Goals, Non-Goals & Anti-Goals

### Goals
- Show an immediate native Android notification as soon as a **recent** (received within the last 10 minutes) incoming bank SMS parses into a transaction while the app is **closed or backgrounded**; suppress notifications when the app is open in the foreground.
- Keep notification content minimal and clear: **transaction amount (with sign/direction)** and **category** only (no account balance, no raw SMS body).
- Hide amounts on the locked screen (`NotificationCompat.VISIBILITY_PRIVATE` with generic public fallback `"New transaction"`).
- Tapping a notification opens the app to the **Activity** tab (whether cold-started or already running).
- Update Android home-screen widgets (`WidgetSnapshotStore`) from a single Rust snapshot computation on both background and foreground paths, and refresh `AppState` live if `MainActivity` is active.
- Default `notifications_enabled` to `false` (explicit opt-in during onboarding or Settings so upgrading users on Android <= 12 are never surprised), and keep the Settings **Transaction alerts** switch aligned with effective OS + channel permission (with seamless auto-enable when returning from system settings).

### Non-Goals
- Notifications for manual transactions added inside the app.
- Notifications for unparsed SMS, OTPs, promos, or balance-only alerts.
- Showing account balance, merchant name, or quick-action buttons inside the notification.
- Changing categorization rules, bulk re-categorization, or subscription-category logic (handled in a separate track).

### Anti-Goals
- Spawning a headless `FlutterEngine` / Dart isolate on every incoming SMS.
- Duplicating SMS template parsing, widget snapshot aggregation, or `sqlite3mc` handling in Kotlin/Dart.
- Introducing queue race conditions (`onReceive` enqueue vs. background ack), pre-onboarding leaks, backlog notification floods, or uncaught Rust panics across JNI.

## Constraints & Context

- **Offline & privacy model:** Zero `INTERNET` permission, `android:allowBackup="false"`, `FLAG_SECURE` in release builds, and `sqlite3mc` database encrypted with a key stored in `SecureKeyStore`.
- **Platform versions:** `minSdk >= 26` (Android 8+, `NotificationChannel` required) and modern `targetSdk` (API 33+ requires `POST_NOTIFICATIONS` runtime permission).
- **Single-process model:** `MainActivity` and `SmsReceiver` run in the same Android application process (`com.heshanj.mudal`) and share `libmoneyyyy_core.so`'s process-wide `api::DB` mutex.
- **Cross-platform tests:** `cargo test --manifest-path rust/Cargo.toml` runs on Windows/host; Android-only JNI glue must be gated behind `#[cfg(target_os = "android")]` while core ingestion, recency filtering, and widget-snapshot logic stay testable on host.

## Approaches Considered

1. **Option 1 (Chosen): Native Kotlin (`SmsReceiver` + `NotificationCompat`) calling Rust directly via JNI (`libmoneyyyy_core.so`)**
   - *Pros:* Fast, low memory/battery (no Dart VM spin-up per SMS), no new Flutter/Android notification plugins, single shared `DB` mutex in Rust, updates widgets in the background.
   - *Trade-off:* Adds a small JNI bridge in Rust/Kotlin and native notification channel/intent handling.
2. **Option 2 (Rejected): Headless `FlutterEngine` + `WorkManager` + `flutter_local_notifications`**
   - *Rejected because:* Spawning a Dart VM per SMS is heavy, adds third-party plugin surface, and introduces cross-isolate coordination races on `api::DB` and `AppState`.

## Architecture & Behavior

### 1. Rust Core (`rust/src/`)

- **Idempotent DB initialization & SQLite safety (`rust/src/db/mod.rs`, `rust/src/api/mod.rs`):**
  - Add `PRAGMA busy_timeout = 5000;` inside `open_encrypted`.
  - Make `api::init_db` idempotent when `DB` is already `Some` in the current process (do not clobber an active `Database` handle opened earlier by background JNI or vice versa).
- **Single source of truth for widget snapshot (`rust/src/api/mod.rs`):**
  - Move `buildWidgetSnapshotPayload` logic into Rust (`compute_widget_snapshot(conn, now_ms)`), computing the SLST day's `today_spent_minor`, `today_date_slst`, and top 3 goals (non-completed first, then highest `percent`).
  - Expose `get_widget_snapshot(now_ms)` via FRB so Dart `AppState.syncWidgetSnapshot()` calls Rust directly instead of duplicating widget calculations in Dart.
- **Detailed ingestion & notification helper (host-testable, pure Rust):**
  - Extend `sms::ingest_sms_batch` internally (`sms::ingest_sms_batch_detailed`) to return newly inserted `(tx_id, received_at_ms)` pairs alongside `IngestReport` counts (`ingest_sms_batch` keeps its existing FRB signature).
  - Add `ingest_sms_for_notification(db_path, key, batch, now_ms)` that:
    1. Acquires `api::DB`; if `None`, opens `db_path` with `key` and seeds built-in templates, storing it in `api::DB`.
    2. Checks `onboarding_done` in `settings` (`true` required, because `main.dart` creates `moneyyyy.db` before onboarding completes). If onboarding is not complete yet, returns `{ skipped_not_onboarded: true, ... }` without ingesting so Kotlin leaves the SMS queued.
    3. Reads `notifications_enabled` from `settings`, **defaulting to `false`** when absent (safe for upgrading users on Android <= 12).
    4. Runs detailed SMS ingestion + `detect_transfer_pairs` + `subs::detect_subscription_candidates`.
    5. Filters newly inserted transactions to **recent SMS only** (`now_ms - received_at_ms <= 10 * 60 * 1000`, i.e., 10 minutes, and `received_at_ms <= now_ms + 60_000`) to prevent backlog floods after onboarding or error recovery.
    6. Queries each qualifying transaction *after* `detect_transfer_pairs` (so paired transfers report category `"Transfer"` and direction `"transfer"`) to emit `{ id, direction, amount_minor, category_name }`.
    7. Computes `widget_snapshot` via `compute_widget_snapshot` in the same DB lock.
    8. Returns JSON: `{ skipped_not_onboarded, notifications_enabled, report, transactions: [...], widget_snapshot }`.
- **Android JNI entrypoint (`rust/src/android_jni.rs`, `#[cfg(target_os = "android")]`):**
  - Depend on `jni` only under `[target.'cfg(target_os = "android")'.dependencies]` in `rust/Cargo.toml`.
  - Expose `Java_com_heshanj_mudal_NativeSmsBridge_ingestSmsBatchJson` wrapped in `std::panic::catch_unwind` (`AssertUnwindSafe`) so any unexpected Rust panic returns a structured error JSON rather than aborting the Android process.

### 2. Android Queue & Ingestion Coordination (`android/app/src/main/kotlin/com/heshanj/mudal/`)

- **Race-free queue (`SmsReceiver.kt`):**
  - Assign each enqueued SMS entry a unique `queueId` (`UUID.randomUUID().toString()`) inside `SmsReceiver.enqueue(...)` under `SmsReceiver.lock`.
  - Replace blind count-based removal during coordinated drains with `peekQueuedEntries(context)` (returning `queueId`, `sender`, `body`, `receivedAtMs`) and `ackQueuedIds(context, ids)` under `SmsReceiver.lock` (while keeping `peekQueuedSms`/`ackQueuedSms(count)` compatible for existing unit tests).
  - Because `ackQueuedIds` removes only the exact `queueId`s that were ingested, `SmsReceiver.onReceive` can enqueue concurrently without blocking on SQLite and without ever losing or double-acking an SMS.
- **Unified queue drain & foreground tracking (`SmsIngestCoordinator.kt`):**
  - *(Our call)* Keep `peekQueuedSms`/`ackQueuedSms` on `AndroidBridge` and `MoneyRepository` for unit tests, and add an atomic `drainQueuedSms()` method on `AndroidBridge` / `MainActivity` routed through `SmsIngestCoordinator.drain(applicationContext, allowNotifications = false)` on a single serialized executor. `AppState.drainQueuedSmsAndIngest()` uses this atomic drain when backed by `RustMoneyRepository`.
  - Track `MainActivity` foreground state (`isForeground` toggled in `onResume()` / `onPause()`).
  - In `SmsReceiver.onReceive`:
    1. Synchronously enqueue the incoming SMS into encrypted `SharedPreferences`.
    2. Call `goAsync()` and submit `SmsIngestCoordinator.drain(applicationContext, allowNotifications = !isForeground)` on the serialized executor, always calling `pendingResult.finish()` in `finally`.
  - Inside `SmsIngestCoordinator.drain`:
    - Skip immediately if `moneyyyy.db` does not yet exist on disk.
    - Peek queued entries; if empty, return immediately.
    - Call `NativeSmsBridge.ingestSmsBatchJson(...)`.
    - If `skipped_not_onboarded` is `true` or an error JSON/exception is returned: leave all queued entries untouched and return.
    - Otherwise:
      1. Call `ackQueuedIds(context, drainedIds)` under `SmsReceiver.lock`.
      2. Update `WidgetSnapshotStore.saveAndNotify(...)` with `widget_snapshot`.
      3. Post notifications via `NotificationHelper` **only when** `allowNotifications && notifications_enabled` (app is closed/backgrounded, alerts enabled, and OS/channel allowed).
      4. Notify `MainActivity` (if attached) via `onTransactionsIngested` so `AppState` calls `refreshAll()`.

### 3. Notification Format, Channel, Permissions & Tap Routing

- **Permissions (`AndroidManifest.xml`):**
  - Add `<uses-permission android:name="android.permission.POST_NOTIFICATIONS" />`.
- **Channel (`NotificationHelper.kt`):**
  - Channel ID: `tx_alerts`, Name: `Transaction alerts`, Importance: `NotificationManager.IMPORTANCE_DEFAULT`.
- **Effective permission check (`NotificationHelper.kt`):**
  - Require all three:
    1. On Android 13+ (API 33+): `ContextCompat.checkSelfPermission(context, POST_NOTIFICATIONS) == PERMISSION_GRANTED`.
    2. `NotificationManagerCompat.from(context).areNotificationsEnabled()` is `true`.
    3. `NotificationManager.getNotificationChannel("tx_alerts")?.importance != NotificationManager.IMPORTANCE_NONE`.
- **Content per qualifying transaction:**
  - **Notification ID:** `tx.id.toInt()` (or stable unique int per tx ID) so back-to-back transactions never overwrite each other. If > 3 qualifying transactions arrive in one batch, post the latest 3 (or group into a summary notification) to avoid spam.
  - **Title:** Formatted amount with direction sign (`WidgetSnapshotStore.formatLkr`):
    - `expense` → `-Rs. 1,250.00`
    - `income` → `+Rs. 25,000.00`
    - `transfer` → `Transfer · Rs. 10,000.00`
  - **Body:** Category name only (e.g., `Dining`, `Salary`, `Transfer`, `Uncategorized`).
  - **Lockscreen privacy:** `NotificationCompat.VISIBILITY_PRIVATE` with public fallback `Notification` title `"New transaction"`.
  - **Tap behavior:** `PendingIntent.getActivity(...)` targeting `MainActivity` with `PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE` and intent extra `open_tab = "activity"`. Both cold start (`onCreate`) and warm start (`onNewIntent`) route `HomeShell` to the **Activity** tab.

### 4. Flutter Bridge, Onboarding & Settings (`lib/`)

- **Platform bridge (`lib/platform/android_bridge.dart`, `MainActivity.kt`):**
  - Add `drainQueuedSms()`, `hasNotificationPermission()` (reflects full effective OS + channel check), `requestNotificationPermission()` (returns `true` immediately on `< Android 13` if app/channel notifications aren't blocked), `openNotificationSettings()` (opens `ACTION_CHANNEL_NOTIFICATION_SETTINGS` for `tx_alerts` if blocked at channel level, else `ACTION_APP_NOTIFICATION_SETTINGS`), `consumePendingTab()`, and incoming `MethodChannel` callbacks (`onTransactionsIngested`, `onOpenTabRequested`).
- **AppState & Shell (`lib/state/app_state.dart`, `lib/features/shell/home_shell.dart`):**
  - Persist `notifications_enabled` in Rust `settings` (default `false`).
  - Track `_pendingEnableNotifications` in `AppState`:
    - When the user tries to enable alerts in Settings, OS permission/channel is blocked, and `openNotificationSettings()` is launched, set `_pendingEnableNotifications = true`.
    - On `AppLifecycleState.resumed`, re-check `hasNotificationPermission()`: if `_pendingEnableNotifications` is `true` and OS permission + channel are now enabled, automatically set `notifications_enabled = true`; always clear `_pendingEnableNotifications` on resume.
  - Effective switch state exposed to UI: `notificationsEnabled && hasNotificationPermission`.
  - On `onTransactionsIngested`, call `refreshAll()`.
  - On `onOpenTabRequested("activity")` (or cold-start `consumePendingTab()`), switch `HomeShell` to the Activity tab.
- **Onboarding (`lib/features/onboarding/onboarding_screen.dart`):**
  - Present an explicit opt-in control/prompt for **Transaction alerts**:
    - Enabling requests `POST_NOTIFICATIONS` (if API 33+) and persists `notifications_enabled = effectivePermissionGranted`.
    - Declining or skipping persists `notifications_enabled = false` (stays **OFF**).
- **Settings (`lib/features/rules/rules_screen.dart`):**
  - Add a **Transaction alerts** switch under *Bank SMS & sorting* showing effective state (`notificationsEnabled && hasNotificationPermission`):
    - Turning **ON** requests `POST_NOTIFICATIONS`; if granted and channel unblocked, persists `notifications_enabled = true`. If still denied/blocked (e.g., permanent OS denial or blocked channel), sets `_pendingEnableNotifications = true` and opens system notification settings via `openNotificationSettings()` (leaving `notifications_enabled = false` until resume confirms permission).
    - Turning **OFF** persists `notifications_enabled = false`.

## Acceptance Criteria & Test Plan

### Acceptance Criteria
1. **App killed:** Incoming bank SMS while app is terminated parses in background, updates `WidgetSnapshotStore`, and posts a notification with signed amount + category within seconds; tapping opens Activity.
2. **App in foreground:** Incoming bank SMS while `MainActivity` is resumed parses and updates the live UI (`refreshAll()`), without popping up a notification.
3. **Locked screen:** Notification uses `VISIBILITY_PRIVATE` so sensitive amounts are hidden on a locked screen behind `"New transaction"`.
4. **Permission denied / channel blocked:** Onboarding decline keeps alerts OFF; Settings switch renders OFF whenever OS permission or `tx_alerts` channel is blocked; toggling ON after permanent denial opens system settings and auto-flips ON upon returning with permission granted.
5. **Upgrading user:** Existing install with no `notifications_enabled` key in `settings` defaults to `false` (no surprise alerts).
6. **Before onboarding:** SMS arriving before `onboarding_done == true` stays safely queued with no notification; draining after onboarding skips notifications for SMS older than 10 minutes.
7. **Duplicate SMS:** Re-receiving or rescanning an identical SMS (`sms_hash`) creates zero duplicate transactions and zero duplicate notifications.
8. **Back-to-back SMS:** Two SMS arriving immediately back to back both persist cleanly without losing either to queue races and post two distinct notifications.

### Verification Plan
- **Rust unit tests (`cargo test --manifest-path rust/Cargo.toml`):**
  - `ingest_sms_for_notification` skips without modifying DB when `onboarding_done` is missing/`false`.
  - `notifications_enabled` defaults to `false` when unset, and respects `true`.
  - 10-minute recency filter excludes old backlog SMS from `transactions` notification list while still persisting them to the ledger.
  - Paired transfer SMS reports direction `"transfer"` and category `"Transfer"` in notification payload.
  - Duplicate `sms_hash` produces an empty notification transaction list.
  - `compute_widget_snapshot` matches expected `today_spent_minor`, `today_date_slst`, and top 3 goal ordering.
  - Panic-guard wrapper returns an error result cleanly when given an unwinding closure.
- **Flutter unit/widget tests (`flutter test`):**
  - `test/android_bridge_test.dart`: verify `drainQueuedSms`, `hasNotificationPermission`, `requestNotificationPermission`, `openNotificationSettings`, and `consumePendingTab` channel contracts.
  - `AppState` tests: pending-enable resume flow flips `notifications_enabled` to `true` only when permission becomes granted; missing setting defaults to `false`; effective getter is `false` when OS permission is false.
  - `OnboardingScreen` & `RulesScreen` widget tests: declining keeps alerts OFF; Settings switch reflects effective state and triggers permission / settings flow.
- **Android build & manual device smoke test:**
  - Rebuild `.so` targets via `scripts/build-rust-android.ps1` and verify `flutter build apk --debug` succeeds.
  - Manual emulator/device checks covering all 8 acceptance criteria above via `adb emu sms send` / test SMS.

## What's Left to the Builder

- Exact notification ID mapping (e.g., `(txId % Int.MAX_VALUE).toInt()` or monotonic counter) and batch summary threshold (> 3 recent notifications).
- Monochrome notification small-icon vector drawable (`ic_stat_mudal`).
- Exact `MethodChannel` payload keys and JNI error-JSON schema.
