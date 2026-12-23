# Mudal by HJ

An offline-first, privacy-first Sri Lankan bank SMS expense tracker built with **Flutter** (warm Material 3) and a **Rust** core (`flutter_rust_bridge` v2 + `sqlite3mc` encrypted SQLite).

## Highlights

- **100% Offline & Encrypted:** Zero `INTERNET` permission in release builds, `android:allowBackup="false"`, Android 12+ device-transfer exclusion, `FLAG_SECURE` recents protection, Android Keystore AES-GCM key wrapping, and `sqlite3mc` encrypted SQLite.
- **User-Owned SMS Format Builder:** Auto-Guess & Confirm (+ Tap to Fix) lets you teach the app any bank SMS format without writing regex, then imports matching past SMS.
- **Multi-Bank Accounts & Smart Organization:** Integer-cent `LKR` accounting, merchant normalization, auto-sort rules, internal transfer pairing/unlinking, auto-detected subscriptions, budgets, goals, and RFC 4180 CSV export.
- **Warm, Readable Material 3 UI:** Calm card-based layouts, large high-contrast bundled Google Sans (`SIL OFL 1.1`) with tabular numerals, 48dp+ tap targets, and plain everyday labels (`Home`, `Activity`, `Plan`, `Settings`).
- **Logos & Icons on Every Row:** Transactions, accounts, subscriptions, and goals show recognizable badges. 34 bundled offline logos cover Sri Lankan and global merchants (Keells, Cargills, PickMe, Dialog, SLT, CEB, Netflix, Spotify, Uber and more). Banks use monograms, and everything else falls back to tinted icons.
- **Personal Greeting:** Optional name at onboarding, then Home greets you with "Good morning/afternoon/evening, <first name>".
- **Light, Dark & OLED:** 5 preset accent colors plus optional Android wallpaper Dynamic Color.

## Architecture

- `rust/` (`moneyyyy_core`) — Encrypted SQLite (`sqlite3mc`), SMS filter, declarative template engine, Auto-Guess compiler, classification/transfers, subscription detection, budgets/goals, and CSV export.
- `android/app/src/main/kotlin/` — Thin OS bridge for `READ_SMS`, `RECEIVE_SMS` (encrypted staging queue), Android Keystore, SAF CSV export, and `FLAG_SECURE`.
- `lib/` — Thin Flutter UI over generated `flutter_rust_bridge` bindings (`lib/src/rust/`). Theme tokens live in `lib/theme/app_theme.dart`; merchant logos, bank monograms, and category badges in `lib/theme/entity_badges.dart`.
- `assets/logos/` — Bundled merchant logo PNGs (34 files).

## Build & Test

```powershell
# Run Rust core tests (no emulator required)
cargo test --manifest-path rust/Cargo.toml

# Run Flutter widget & bridge tests
flutter test

# Build Android Rust libraries (.so)
powershell -ExecutionPolicy Bypass -File scripts/build-rust-android.ps1 -Targets arm64-v8a

# Build release APK (add android/key.properties for a permanent release signing key)
flutter build apk --release --target-platform android-arm64
```

## Font Attribution

Includes Google Sans (`assets/fonts/GoogleSans.ttf`) under the SIL Open Font License 1.1 (`assets/fonts/OFL.txt`).

## Logo Attribution

Merchant logos in `assets/logos/` are trademarks of their respective owners, bundled only to help identify transactions inside the app. Banks use monograms. Not affiliated with or endorsed by any bank or merchant. Trademarks belong to their owners. Logos will be removed on the owner's request.
