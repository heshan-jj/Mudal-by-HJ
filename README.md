<p align="center">
  <img src="docs/media/banner.png" alt="Mudal by HJ — Private offline Sri Lankan bank SMS expense tracker" width="100%"/>
</p>

<p align="center">
  <a href="#how-it-works">How It Works</a> •
  <a href="#supported-banks">Supported Banks</a> •
  <a href="#privacy--architecture">Privacy &amp; Architecture</a> •
  <a href="#build--test">Build &amp; Test</a> •
  <a href="https://github.com/heshan-jj/Mudal-by-HJ/releases">Releases</a>
</p>

<p align="center">
  <strong>Mudal</strong> turns Sri Lankan bank SMS alerts into a clean, encrypted on-device ledger.<br/>
  Zero internet permission. Zero cloud sync. Zero sign-up.
</p>

---

## How It Works

<p align="center">
  <table>
    <tr>
      <td align="center" width="33%">
        <img src="docs/media/screen_sms_formats.png" alt="1. Capture Bank SMS" width="235"/><br/><br/>
        <strong>1. Capture</strong><br/>
        <sub>Parses bank alerts locally.<br/>Teach any new format with zero regex.</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/media/screen_activity.png" alt="2. Organize Activity" width="235"/><br/><br/>
        <strong>2. Organize</strong><br/>
        <sub>Auto-categorized LKR ledger with<br/>34 offline Sri Lankan &amp; global logos.</sub>
      </td>
      <td align="center" width="33%">
        <img src="docs/media/screen_home.png" alt="3. Understand Home" width="235"/><br/><br/>
        <strong>3. Understand</strong><br/>
        <sub>Live multi-bank balances, monthly<br/>totals, budgets, goals &amp; subscriptions.</sub>
      </td>
    </tr>
  </table>
</p>

---

## What's Inside

<p align="center">
  <img src="docs/media/feature_grid.png" alt="Mudal Features — Zero-Regex SMS Builder, Smart Rules, Budgets &amp; Goals, Warm Material 3 UI" width="100%"/>
</p>

---

## Supported Banks

Built-in templates work out of the box for common Sri Lankan bank alerts, and any unrecognized alert is queued in **Messages to review** for one-tap visual mapping:

| Bank | Senders | Covered Alerts |
| :--- | :--- | :--- |
| **Sampath Bank** | `SAMPATHTXN`, `SAMPCCTXN` | POS, ATM, eCom, transfers, credit card auth, credits |
| **Commercial Bank** | `COMBANK`, `COMB`, `ComBank_Q+` | Debit card, ATM, JustPay, Q+ merchant &amp; transfers |
| **NDB Bank** | `NDBALERT` | POS purchases, CEFTS inward/outward transfers |
| **Nations Trust Bank** | `NTB`, `NationsSMS` | Card approvals &amp; account debits |
| **NSB** | `NSB` | ATM/POS debits &amp; CEFT credits |
| **HNB &amp; BOC** | `HNB`, `HNBANK`, `BOC` | ATM withdrawals &amp; transfers |

---

## Privacy &amp; Architecture

<p align="center">
  <img src="docs/media/architecture.png" alt="Mudal Offline Architecture" width="100%"/>
</p>

- **Zero Network Surface:** No `INTERNET` permission in release builds, `android:allowBackup="false"`, Android 12+ device-transfer exclusion, and `FLAG_SECURE` recents protection.
- **Hardware-Backed Vault:** Database key is wrapped by Android Keystore AES-GCM and stored inside an encrypted `sqlite3mc` SQLite database.
- **Rust Core (`rust/`):** Integer-cent LKR accounting, noise/OTP/promo filtering, declarative SMS template engine, Auto-Guess span compiler, transfer pairing, subscription detection, and RFC 4180 CSV export.
- **Flutter Material 3 (`lib/`):** Warm Light, Dark, and true-black OLED themes with Google Sans tabular numerals, 5 accent presets, and Android Dynamic Color.

---

## Build &amp; Test

```powershell
# Run Rust core tests
cargo test --manifest-path rust/Cargo.toml

# Run Flutter widget & bridge tests
flutter test

# Build Android Rust libraries (.so)
powershell -ExecutionPolicy Bypass -File scripts/build-rust-android.ps1 -Targets arm64-v8a

# Build split-per-ABI release APKs (~20-25 MB for arm64-v8a)
flutter build apk --release --split-per-abi
```

> **Note:** Add `android/key.properties` before distributing public builds; without it, Gradle falls back to the debug keystore.

---

## Attribution

- **Font:** Includes Google Sans (`assets/fonts/GoogleSans.ttf`) under the SIL Open Font License 1.1 (`assets/fonts/OFL.txt`).
- **Logos:** Merchant logos in `assets/logos/` are trademarks of their respective owners, bundled strictly offline to help identify transactions inside the app. Banks use monograms. Not affiliated with or endorsed by any bank or merchant; logos will be removed on the owner's request.
