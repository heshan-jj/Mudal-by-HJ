# Flutter UI Redesign — Warm, Readable Material 3

**Date:** 2026-12-23  
**Scope:** `lib/` Flutter UI, bundled logo assets in `assets/logos/` (declared in `pubspec.yaml`), and matching widget tests in `test/`. `rust/`, `android/`, `lib/src/rust/`, and `lib/platform/android_bridge.dart` remain untouched.

## Intent & Why

Moneyyyy ("Mudal by HJ") already has a solid offline Rust + SQLite core that parses Sri Lankan bank SMS alerts, tracks accounts, budgets, goals, and subscriptions, and seeds 14 categories with icons and colors. However, the current Flutter UI feels dense and technical: flat hairline-separated lists, small text, tiny 8px account dots, no icons on transactions, and developer-facing terms (`Cashflow`, `Txns`, `Cadence`, `Bank key`, `READ_SMS and RECEIVE_SMS`, `Rust auto-detected`).

The redesign makes the app immediately calm, warm, scannable at a glance, and effortless for everyday users—without sacrificing speed, privacy, Light/Dark/OLED modes, accents, or offline simplicity.

## Goals, Non-Goals, and Anti-Goals

### Goals
- **Dead-simple readability:** Larger, high-contrast `GoogleSans` typography, tabular figures on all currency values, minimum 48dp touch targets on all interactive controls, and plain everyday wording across every screen.
- **Instant visual scanning:** Recognizable rounded-square icon badges (44×44) on every transaction row, account card/row, subscription row, goal/budget card, and account/category picker—resolved from merchant keywords, Rust's seeded category `iconKey` + `colorHex`, and Sri Lankan bank keys.
- **Warm, inviting Material 3 aesthetic:** Soft warm tonal surfaces across Light, Dark, and OLED modes, rounded grouped cards (`20px` radius), clear spacing, and preserved support for all 5 curated accents plus Android dynamic wallpaper color.
- **Full functional parity:** Preserve every existing workflow, repository call, settings persistence key, and widget `Key`, updating widget tests to match the new theme tokens and plain-language labels plus adding tests for the badge resolver.

### Non-Goals
- No edits to `rust/`, `android/`, `lib/src/rust/*`, or `lib/platform/android_bridge.dart`.
- No new packages in `pubspec.yaml`. Brand logos are bundled offline PNGs in `assets/logos/`; no SVGs or network images.
- No new database tables, FRB endpoints, or new business logic.

### Anti-Goals
- No raw Android permission names, technical parser jargon, or cryptic abbreviations in user-facing copy.
- No cramped tap targets (<48dp), tiny muted labels (<13sp), or harsh pure-gray hairlines dominating screens.
- No breaking of existing `AppState` setting keys (`theme_mode`, `accent_seed`, `use_dynamic_color`, `onboarding_done`), enum serialization names, or existing widget `Key`s.

## Constraints

- **Touch boundary:** Only files under `lib/` (excluding `lib/src/rust/` and `lib/platform/`), `test/`, `assets/logos/`, and the asset list in `pubspec.yaml` may change.
- **Zero new dependencies:** Use existing `material_ui`, `dynamic_color`, bundled `GoogleSans`, and standard Material rounded icons.
- **Exact money math:** Keep `formatLkr`, `parseLkrMinor`, and `MoneyText` (with `FontFeature.tabularFigures()`) intact.
- **Persisted enums unchanged:** `AppThemeMode` (`system`, `light`, `dark`, `oled`) and `AccentSeed` (`cobalt`, `emerald`, `amber`, `rose`, `violet`) keep their enum identifiers.
- **Shell compatibility:** `HomeShell` keeps its constructor parameters (`appState`, `homeBuilder`, `txnsBuilder`, `planBuilder`, `rulesBuilder`) and `HomeShellState` public methods (`selectTab`, `openTransactionsForAccount`, `clearTxnsAccountFilter`, `openUnparsedQueue`, `clearRulesOpenUnparsed`).
- **Existing widget keys preserved:** Keep all existing `Key(...)` identifiers (`tx_amount_field`, `tx_merchant_field`, `tx_save_button`, `goal_contrib_amount`, `merge_target_dropdown`, `merge_confirm_button`, `merge_account_<id>`, `rule_name_field`, `rule_pattern_field`, `rule_save_button`, `delete_template_<id>`, `toggle_template_<id>`, `ignore_unparsed_<id>`, `ignore_sender_<id>`, `confirm_ignore_sender`, `unignore_sender_<sender>`, `paste_sms_sender`, `paste_sms_body`, `paste_sms_continue`, `sms_match_pill`, `sms_token_box`, `sms_token_<index>`, `field_row_direction`, `field_row_<role>`, `save_template_button`).

## Approaches Considered

1. **Selected — Unified Warm M3 Theme + Smart Badges + Full Plain-Language Overhaul (Option A / Approach 1):**
   Update `lib/theme/app_theme.dart` with warm tonal surfaces and larger typography, add one focused shared badge resolver (`lib/theme/entity_badges.dart`), redesign all 14 UI screens into card-grouped plain-language layouts, and update widget tests.
   *Why chosen:* No new dependencies, adapts cleanly across Light/Dark/OLED and dynamic color, handles local unrecognized shops gracefully, and delivers a cohesive everyday experience end-to-end.
2. **Adopted alongside Option A — Bundled PNG Brand Logo Pack:**
   Known merchants and banks show a bundled logo on a white tile, with a vector icon or monogram fallback. Costs: larger APK and trademark terms to review before public release.
3. **Rejected — Visual Refresh Keeping Old Technical Tab/Screen Names (Option B):**
   Leaves jargon (`Txns`, `Rules`, `Cashflow`, `Cadence`, `Bank key`) visible across the app and falls short of the plain-everyday-labels goal.

## Detailed Design

### 1. Warm Material 3 Theme (`lib/theme/app_theme.dart`)

#### Surface Palettes
- **Light:**
  - `scaffold`: `#F7F5F0` (warm alabaster)
  - `surface` (cards/sheets/nav): `#FFFFFF`
  - `surfaceHigh` (inputs/tracks/chips): `#EFECE5`
  - `divider` / hairline border: `#E6E0D6`
  - `onSurface`: `#1A1816`, `onSurfaceVariant`: `#5C564E`
- **Dark:**
  - `scaffold`: `#141311` (warm charcoal)
  - `surface`: `#1E1C19`
  - `surfaceHigh`: `#292622`
  - `divider`: `#332F2A`
  - `onSurface`: `#F5F2EC`, `onSurfaceVariant`: `#B8B1A6`
- **OLED:**
  - `scaffold`: `#000000` (true black)
  - `surface`: `#11100E`
  - `surfaceHigh`: `#1C1A17`
  - `divider`: `#26231F`
  - `onSurface`: `#F7F5F0`, `onSurfaceVariant`: `#B8B1A6`

#### Semantic Colors (`AppSemanticColors` `ThemeExtension`)
- `positive` (income / completed): `#1E7E58` (light) / `#5CD6A3` (dark & OLED)
- `warning` (ahead-of-pace budget / review alert): `#C86D14` (light) / `#F4AE5B` (dark & OLED)
- `neutralBadge` (transfers / fallback): `#526071` (light) / `#9AA7B8` (dark & OLED)

#### Typography (`GoogleSans`)
- `displayMedium`: `32`, `w700`, letterSpacing `-0.8` (hero monthly spent)
- `headlineMedium`: `24`, `w700`, letterSpacing `-0.4` (card totals, onboarding headline)
- `titleLarge`: `21`, `w600`, letterSpacing `-0.2` (screen headers)
- `titleMedium`: `16`, `w600` (merchant names, account names, card titles)
- `bodyLarge`: `15.5`, `w400`, height `1.45`
- `bodyMedium`: `14.5`, `w400`, height `1.4`
- `bodySmall`: `13`, `w500` (subtitles & dates — readable without squinting)
- `labelLarge`: `15`, `w600` (button labels)
- `labelMedium`: `13`, `w600` (pills & badges)

#### Component Defaults
- `CardThemeData`: `BorderRadius.circular(20)`, `elevation: 0`, `surface` color, `1px` warm border (`divider`).
- `NavigationBarThemeData`: height `74`, `surface` background, pill indicator (`scheme.primary` at `0.15` light / `0.24` dark), `24dp` icons, `13sp` labels.
- `FilledButton` / `OutlinedButton`: `minimumSize: Size(0, 50)`, `BorderRadius.circular(14)`.
- `TextButton`: `minimumSize: Size(48, 44)`.
- `IconButton`: `minimumSize: Size(48, 48)`.
- `ChipThemeData`: `BorderRadius.circular(12)`, `padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8)`, `13.5sp` label.
- `InputDecorationTheme`: `BorderRadius.circular(14)`, filled (`surfaceHigh` or `surface`), `contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 15)`.
- `BottomSheetThemeData`: `backgroundColor: surface`, `surfaceTintColor: Colors.transparent`, top corners `Radius.circular(24)`.

### 2. Shared Icon & Badge System (`lib/theme/entity_badges.dart`)

A single, pure-Flutter badge module with no package dependencies. The keyword lists and colors below are a summary; `entity_badges.dart` is the source of truth.

- **`BadgeVisual`**: `{IconData? icon, String? monogram, String? assetPath, Color color}`. When `assetPath` is set, `EntityBadge` shows the logo and falls back to the icon or monogram if it fails to load.
- **`EntityBadge`**: renders a rounded square (`size`, default `44`, radius `size * 0.32`) with a soft tinted background (`color` at `0.13` light / `0.22` dark) and a high-contrast foreground icon or bold 2-letter monogram (lightened automatically in dark/OLED mode when luminance is too low).
- **`resolveTransactionBadge(LedgerRowDto tx, List<CategoryDto> categories)`**:
  1. If `tx.direction == 'transfer'` or `tx.transferPairId != null` → `Icons.swap_horiz_rounded`, `#526071`.
  2. Keyword match (case-insensitive against `${tx.merchant} ${tx.rawMerchant ?? ''}`):
     - Groceries (`keells`, `cargills`, `food city`, `arpico`, `glomark`, `spar`, `laugfs`, `supermarket`, `minimart`) → `Icons.shopping_cart_rounded`, `#2E7D32`
     - Coffee / Bakery (`barista`, `coffee`, `cafe`, `bakery`, `bakers`, `perera & sons`, `delifrance`) → `Icons.local_cafe_rounded`, `#8D5524`
     - Dining / Food delivery (`pickme food`, `uber eats`, `pizza`, `kfc`, `mcdonald`, `domino`, `burger`, `popeyes`, `taco`, `restaurant`) → `Icons.restaurant_rounded`, `#D96B16`
     - Ride / Transport (`pickme`, `uber`, `kangaroo`, `taxi`, `train`, `bus`, `expressway`, `toll`) → `Icons.directions_car_rounded`, `#1D63B8`
     - Fuel (`ceypetco`, `ioc`, `lioc`, `fuel`, `petrol`, `filling`) → `Icons.local_gas_station_rounded`, `#C84B24`
     - Telecom (`dialog`, `mobitel`, `hutch`, `airtel`, `slt`, `reload`, `topup`, `fiber`) → `Icons.wifi_rounded`, `#007F8C`
     - Electricity (`ceb`, `leco`, `electricity`) → `Icons.bolt_rounded`, `#7B3FA0`
     - Water (`nwsdb`, `water board`) → `Icons.water_drop_rounded`, `#0277BD`
     - Streaming (`netflix`, `youtube`, `prime video`) → `Icons.play_circle_rounded`, `#C62828`
     - Music (`spotify`, `apple music`) → `Icons.music_note_rounded`, `#1B8A5A`
     - Cloud / AI / Apps (`icloud`, `google one`, `apple`, `google`, `openai`, `chatgpt`, `claude`) → `Icons.cloud_rounded`, `#5E49C9`
     - Health (`pharmacy`, `hospital`, `asiri`, `nawaloka`, `durdans`, `clinic`, `medical`, `health`) → `Icons.medical_services_rounded`, `#C62828`
     - ATM / Cash (`atm`, `withdrawal`) → `Icons.atm_rounded`, `#5D4037`
  3. Category match by `tx.categoryId` or case-insensitive `tx.categoryName` → maps all 14 Rust `iconKey` values (`shopping_basket`, `restaurant`, `directions_car`, `local_gas_station`, `receipt_long`, `cell_tower`, `autorenew`, `medical_services`, `shopping_bag`, `local_atm`, `payments`, `trending_up`, `swap_horiz`, `help_outline`) and uses `CategoryDto.colorHex` if present.
  4. Fallback: `tx.direction == 'income'` → `Icons.payments_rounded` (`#1E7E58`), else `Icons.receipt_long_rounded` (`#6D675E`).
- **`resolveAccountBadge(AccountDto account)`**:
  - Uses `account.colorHex` if provided; otherwise defaults by `bankKey`:
    - `COMBANK` → monogram `CB`, `#1E64C8`
    - `SAMPATH` → monogram `SB`, `#D96B16`
    - `HNB` → monogram `HN`, `#1565C0`
    - `BOC` → monogram `BO`, `#B87D00`
    - `NTB` → monogram `NT`, `#6A35A5`
    - `NDB` → monogram `ND`, `#B8293D`
    - `NSB` → monogram `NS`, `#C88A04`
    - `PEOPLES` / `PB` → monogram `PB`, `#B71C1C`
    - `SEYLAN` → monogram `SY`, `#00796B`
    - `CASH` or `account.accountType == 'cash'` → `Icons.wallet_rounded`, `#1E7E58`
    - Other → `Icons.account_balance_rounded`, fallback accent color.
- **`resolveCategoryBadge(CategoryDto category)`**, **`resolveSubscriptionBadge(SubscriptionDto sub, List<CategoryDto> categories)`**, and **`resolveGoalBadge(GoalProgressDto goal)`** reuse the same clean visual grammar.

### 3. Navigation & Screen Layouts (Plain Everyday Copy)

- **Shell (`lib/features/shell/home_shell.dart`)**:
  4 destinations: `Home`, `Activity`, `Plan`, `Settings`.
- **Home (`lib/features/home/home_screen.dart`)**:
  - Top row: `<Month> summary` (e.g., `Dec summary` / `December`) + tonal `+ Add` button (menu: `Add transaction`, `Add bank SMS format`).
  - **Monthly Summary Card** (tappable to toggle privacy mask):
    - Header row with `Spent` label and clear `Hide` / `Show` pill icon.
    - Large `displayMedium` `MoneyText` for spent.
    - When `monthBudgetLimitMinor != null`: rounded `8px` progress bar + `Spent Rs. X of Rs. Y budget`.
    - Clean divider or soft tonal inset showing `Income` label + `MoneyText` in `semantic.positive` green.
  - **Review Banner Card** (when `pendingUnparsedCount > 0`): warm amber-tinted card with `Icons.mark_chat_unread_rounded` badge, `$unparsedCount bank SMS to review — Tap to teach`, chevron.
  - **Your accounts**: Grouped rounded card listing active accounts, each row (`minHeight >= 64`) with `AccountBadge`, account name, `Savings · ••4821` (or `Cash`), and right-aligned `MoneyText` balance.
  - **Recent activity**: Header with `See all` button (switches to `Activity` tab via `HomeShell.maybeOf(context)?.selectTab(1)`), grouped rounded card listing recent transactions with `TransactionBadge`, merchant, `Category · 2h ago`, and signed `MoneyText` (income colored with `semantic.positive`).
- **Activity (`lib/features/transactions/txns_screen.dart`)**:
  - Header `Activity` with `Export` (CSV) and `+` (`Add transaction`) buttons.
  - Rounded search bar (`Search places or notes`).
  - Filter chips: Account, Category, `All` / `Spent` / `Income` / `Transfers`, `Needs category`, Date preset (`All dates`, `This month`, `Last 30 days`), `Clear`.
  - Account & Category bottom-sheet pickers display `AccountBadge` / `CategoryBadge` on each option.
  - Transactions grouped by day (`Today`, `Yesterday`, `12 Dec 2026`) in rounded cards with `TransactionBadge`, merchant, `Category · Account` (+ `Excluded` pill when excluded), signed `MoneyText`, and a clean `Transfer` chip + `Unlink` button when linked.
- **Transaction Editor (`lib/features/transactions/tx_editor_sheet.dart`)**:
  - Plain labels: `Add transaction` / `Edit transaction`, `Expense` / `Income` toggle, `Amount (LKR)`, `Place or merchant`, `Account`, `Category`, `Date`, `Notes (optional)`, `Always sort "<merchant>" this way`, `Exclude from totals & budgets`.
- **Plan (`lib/features/plan/plan_screen.dart`, `budgets_view.dart`, `goals_view.dart`, `subscriptions_view.dart`)**:
  - Header `Plan` + full-width segmented tabs: `Budgets`, `Goals`, `Subscriptions`.
  - **Budgets**: Rounded cards with category/budget badge, period & status pill (`On track`, `Spending fast`, `Over budget`), `8px` rounded progress bar, spent/limit `MoneyText`, left/over label, Edit & Delete icon buttons.
  - **Goals**: Rounded cards with `GoalBadge`, `%` or `Done` pill, `8px` progress bar, saved/target `MoneyText`, monthly save hint, and tonal `Add money` button.
  - **Subscriptions**: Summary card showing `Monthly total` + `Scan` & `Add` actions; `Found automatically` cards (`SubscriptionBadge`, `Dismiss` / `Track`); `Tracked` cards (`SubscriptionBadge`, cadence + renewal cue, pause/resume & edit). Editor uses `Repeats` instead of `Cadence`.
- **Settings (`lib/features/rules/rules_screen.dart` & sub-screens)**:
  - Header `Settings` + `Paste SMS` button.
  - Grouped cards with tinted icon badges:
    - Card 1 (`Bank SMS & sorting`): `Messages to review` (with highlighted count pill), `Bank SMS formats`, `Auto-sort rules`, `Blocked senders`.
    - Card 2 (`Accounts & look`): `Bank accounts`, `Appearance`.
  - Plain footer: `Private & offline · Encrypted on this device`.
  - **`AppearanceScreen`**: Theme chips (`System`, `Light`, `Dark`, `OLED`), larger accent color swatches, `Match phone wallpaper` toggle, plus a compact live preview card showing sample balance & transaction row.
  - **`AccountsScreen`**: Grouped cards with `AccountBadge`, type/hint/bank subtitle, balance, merge button, archived section. Editor uses `Bank name` (instead of `Bank key`) and `Last 4 digits (optional)`.
  - **`AutoRulesScreen`**: Grouped cards with category icon badge, plain summary, enable switch; editor uses `Look in`, `Contains text`, `Type`, `Set category`.
  - **`SmsFormatsScreen`**: Grouped `Your formats` and `Built-in` cards with bank badges, switches, delete for custom formats.
  - **`SmsBuilderScreen`**: Warm card for tappable SMS tokens, plain guidance (`Auto-detected fields · tap any row to fix`), high-contrast role rows, collapsible `Advanced pattern & regex`, bottom `Looks right — Save & scan` button.
- **Onboarding (`lib/features/onboarding/onboarding_screen.dart`)**:
  - Warm welcome header with wallet badge, `MUDAL · MONEYYYY` kicker, `Track your spending, privately on your phone.`, plain description without `READ_SMS`/`RECEIVE_SMS` jargon, grouped cards for **Look & feel** (theme + accent + wallpaper colors) and **Automatic bank SMS** (`Scan SMS inbox`), and prominent `Get started` + `Skip for now` actions.

## What's Left to the Builder

- Internal private helper widgets within each screen file (keep code minimal and idiomatic—avoid over-abstracting).
- Exact spacing/wrapping adjustments to guarantee zero `RenderFlex` overflows across small (360dp) screens and elevated text scales.
- Keeping test fixtures and assertions clean and readable when updating `test/theme_and_shell_test.dart`, `test/core_screens_test.dart`, and `test/sms_builder_screen_test.dart`.
