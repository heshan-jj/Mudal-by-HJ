# Flutter UI Redesign Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Redesign the entire Flutter UI in `lib/` into a warm, calm, high-contrast Material 3 experience with larger Google Sans typography, 48dp+ tap targets, plain everyday language, and recognizable merchant/category/bank icon badges on every transaction row and account card.

**Architecture:** Centralize warm Light/Dark/OLED surface tokens, semantic colors (`AppSemanticColors`), and enlarged typography in `lib/theme/app_theme.dart`; add one shared pure-Flutter vector badge module (`lib/theme/entity_badges.dart`) that resolves merchants, all 14 Rust-seeded category `iconKey`s, Sri Lankan banks, goals, and subscriptions without external assets; then refactor the 14 UI screens in `lib/features/` onto card-grouped plain-language layouts and update the matching widget tests in `test/`.

**Tech Stack:** Flutter, `material_ui`, `dynamic_color`, bundled `GoogleSans` font, Material rounded icons (`Icons.*`), `flutter_test`.

**Spec:** [2026-12-23-flutter-ui-redesign-design.md](../specs/2026-12-23-flutter-ui-redesign-design.md)

## Global Constraints

- Do NOT modify `rust/`, `android/`, `lib/src/rust/*`, `lib/platform/android_bridge.dart`, or `pubspec.yaml`.
- Do NOT add new dependencies or image/SVG assets.
- Keep `AppThemeMode` (`system`, `light`, `dark`, `oled`), `AccentSeed` (`cobalt`, `emerald`, `amber`, `rose`, `violet`), and `AppState` setting keys (`theme_mode`, `accent_seed`, `use_dynamic_color`, `onboarding_done`) unchanged.
- Keep `formatLkr`, `parseLkrMinor`, and `MoneyText` (GoogleSans + `FontFeature.tabularFigures()`) exact integer math.
- Keep `HomeShell` constructor parameters (`appState`, `homeBuilder`, `txnsBuilder`, `planBuilder`, `rulesBuilder`) and `HomeShellState` public methods (`selectTab`, `openTransactionsForAccount`, `clearTxnsAccountFilter`, `openUnparsedQueue`, `clearRulesOpenUnparsed`) intact.
- Keep all 25 existing widget `Key`s intact (`tx_amount_field`, `tx_merchant_field`, `tx_save_button`, `goal_contrib_amount`, `merge_target_dropdown`, `merge_confirm_button`, `merge_account_<id>`, `rule_name_field`, `rule_pattern_field`, `rule_save_button`, `delete_template_<id>`, `toggle_template_<id>`, `ignore_unparsed_<id>`, `ignore_sender_<id>`, `confirm_ignore_sender`, `unignore_sender_<sender>`, `paste_sms_sender`, `paste_sms_body`, `paste_sms_continue`, `sms_match_pill`, `sms_token_box`, `sms_token_<index>`, `field_row_direction`, `field_row_<role>`, `save_template_button`).
- Minimum 48dp touch targets on interactive controls, no body metadata smaller than 13sp, and zero technical jargon (`Cashflow`, `Txns`, `Cadence`, `Bank key`, `READ_SMS and RECEIVE_SMS`, `Rust auto-detected`).

## Review Focus

- **Narrow screen + large text scale:** 360dp width with `textScaler: TextScaler.linear(1.3)` on Home, Activity, and Plan cards with long merchant names and large `Rs.` balances must render without `RenderFlex` overflow (pinned in Tasks 4 & 5).
- **Empty/unknown merchant & malformed hex color:** `resolveTransactionBadge` and `resolveAccountBadge` with empty merchant, null `categoryId`, unknown `iconKey`, or malformed `colorHex` must return a valid fallback badge without throwing (pinned in Task 2).
- **Dark & OLED icon legibility:** Dark category colors seeded by Rust (e.g. `#1B5E20`, `#4E342E`) rendered inside `EntityBadge` on Dark/OLED surfaces must be lightened above readable luminance so icons never disappear on `#11100E` cards (pinned in Task 2).
- **Privacy mask parity:** Toggling `balanceMasked` hides all monetary amounts across Home, Activity, Budgets, Goals, and Subscriptions and restores them cleanly on tap (pinned in Task 4).
- **Archived accounts & linked transfers:** Editors and list rows handle archived accounts, missing categories, and linked vs unlinked transfers cleanly without dropdown assertion errors (pinned in Tasks 4 & 5).

---

### Task 1: Warm Material 3 Theme & Semantic Colors

**Files:**
- Modify: `lib/theme/app_theme.dart`
- Test: `test/theme_and_shell_test.dart`

**Interfaces:**
- Produces:
  - `class AppSemanticColors extends ThemeExtension<AppSemanticColors>` with `Color positive`, `Color warning`, `Color neutralBadge`, plus `static AppSemanticColors of(BuildContext context)` fallback helper.
  - Updated `ThemeData buildAppTheme({required Brightness brightness, required bool oled, required AccentSeed accent, ColorScheme? dynamicScheme})` returning warm Light (`#F7F5F0` / `#FFFFFF` / `#EFECE5` / `#E6E0D6`), Dark (`#141311` / `#1E1C19` / `#292622` / `#332F2A`), and OLED (`#000000` / `#11100E` / `#1C1A17` / `#26231F`) palettes, `AppSemanticColors` extension, enlarged `GoogleSans` text scale, `20px` rounded cards, `74px` nav bar, `50px` min button height, `48px` min icon button size, and `24px` bottom sheets.

- [ ] **Step 1: Update theme assertions in `test/theme_and_shell_test.dart` to specify the new warm surface hex codes, `AppSemanticColors` extension, and typography floor**

Update the `buildAppTheme` test group in `test/theme_and_shell_test.dart` to assert:
- Light: scaffold `#F7F5F0`, surface `#FFFFFF`, divider `#E6E0D6`, `AppSemanticColors` extension `positive == Color(0xFF1E7E58)`.
- Dark: scaffold `#141311`, surface `#1E1C19`, divider `#332F2A`, `AppSemanticColors` extension `positive == Color(0xFF5CD6A3)`.
- OLED: scaffold `#000000`, surface `#11100E`, divider `#26231F`.
- `GoogleSans` font family, `bodySmall.fontSize >= 13`, `titleMedium.fontSize >= 16`.

- [ ] **Step 2: Run `flutter test test/theme_and_shell_test.dart` to verify the new theme test fails**

Run: `flutter test test/theme_and_shell_test.dart`
Expected: FAIL on surface color mismatches and missing `AppSemanticColors`.

- [ ] **Step 3: Implement `AppSemanticColors` and updated warm M3 `buildAppTheme` in `lib/theme/app_theme.dart`**

Update surface constants, `ColorScheme` overrides (`onSurface`, `onSurfaceVariant`, `surfaceContainer*`, `outlineVariant`), `AppSemanticColors` `ThemeExtension` with `copyWith`/`lerp`/`of`, enlarged `textTheme`, and warm component themes (`CardThemeData`, `NavigationBarThemeData`, `FilledButtonThemeData`, `OutlinedButtonThemeData`, `TextButtonThemeData`, `IconButtonThemeData`, `ChipThemeData`, `InputDecorationTheme`, `BottomSheetThemeData`, `DialogThemeData`).

- [ ] **Step 4: Run `flutter test test/theme_and_shell_test.dart` to verify it passes**

Run: `flutter test test/theme_and_shell_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```powershell
git add lib/theme/app_theme.dart test/theme_and_shell_test.dart
git commit -m "feat(ui): warm Material 3 palettes, semantic colors, and readable type scale"
```

---

### Task 2: Shared Merchant, Category, Bank, Subscription & Goal Badge System

**Files:**
- Create: `lib/theme/entity_badges.dart`
- Create: `test/entity_badges_test.dart`

**Interfaces:**
- Consumes: `AccountDto`, `CategoryDto`, `GoalProgressDto`, `LedgerRowDto`, `SubscriptionDto` from `lib/src/rust/api.dart`; `parseHexColor` from `lib/theme/formatters.dart`.
- Produces:
  - `class BadgeVisual { const BadgeVisual({this.icon, this.monogram, required this.color}); final IconData? icon; final String? monogram; final Color color; }`
  - `BadgeVisual resolveTransactionBadge(LedgerRowDto tx, List<CategoryDto> categories)`
  - `BadgeVisual resolveCategoryBadge(CategoryDto category)`
  - `BadgeVisual resolveAccountBadge(AccountDto account, {Color? fallbackColor})`
  - `BadgeVisual resolveBankSenderBadge(String senderPattern, {Color? fallbackColor})`
  - `BadgeVisual resolveSubscriptionBadge(SubscriptionDto sub, List<CategoryDto> categories)`
  - `BadgeVisual resolveGoalBadge(GoalProgressDto goal, {Color? fallbackColor})`
  - `class EntityBadge extends StatelessWidget` (`visual`, `size = 44`) — renders rounded-square tinted badge and automatically lifts dark foreground colors when `Theme.of(context).brightness == Brightness.dark` so luminance stays >= 0.35.
  - Convenience widgets: `TransactionBadge`, `CategoryBadge`, `AccountBadge`, `SubscriptionBadge`, `GoalBadge`.

- [ ] **Step 1: Write failing unit & widget tests in `test/entity_badges_test.dart`**

Cover:
- Merchant keyword recognition: `Keells Super` → `Icons.shopping_cart_rounded`, `PickMe Food` → `Icons.restaurant_rounded`, `PickMe` → `Icons.directions_car_rounded`, `Dialog Axiata` → `Icons.wifi_rounded`, `CEB` → `Icons.bolt_rounded`, `Netflix` → `Icons.play_circle_rounded`, `Spotify` → `Icons.music_note_rounded`.
- Transfer priority: `direction == 'transfer'` or non-null `transferPairId` → `Icons.swap_horiz_rounded`.
- All 14 Rust-seeded category `iconKey`s map to distinct rounded Material icons and respect `colorHex`.
- Account badges: `COMBANK` → `'CB'`, `SAMPATH` → `'SB'`, `HNB` → `'HN'`, `BOC` → `'BO'`, `NTB` → `'NT'`, `NDB` → `'ND'`, `NSB` → `'NS'`, `CASH` / `accountType == 'cash'` → `Icons.wallet_rounded`; custom `colorHex` overrides default color.
- Edge cases (Review Focus): empty merchant + null category + invalid `colorHex` falls back safely without throwing; `EntityBadge` on OLED dark theme lifts dark `#1B5E20` foreground color so `computeLuminance() >= 0.30`.

- [ ] **Step 2: Run `flutter test test/entity_badges_test.dart` to verify it fails**

Run: `flutter test test/entity_badges_test.dart`
Expected: FAIL because `lib/theme/entity_badges.dart` does not exist.

- [ ] **Step 3: Implement `lib/theme/entity_badges.dart`**

Implement `BadgeVisual`, keyword matchers (putting multi-word matches like `pickme food` / `uber eats` before single-word `pickme` / `uber`), the 14 Rust `iconKey` mappings, bank monogram & color resolver, goal/subscription resolvers, dark-mode HSL luminance lift helper, and `EntityBadge` + convenience wrapper widgets.

- [ ] **Step 4: Run `flutter test test/entity_badges_test.dart` to verify it passes**

Run: `flutter test test/entity_badges_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```powershell
git add lib/theme/entity_badges.dart test/entity_badges_test.dart
git commit -m "feat(ui): add merchant, category, bank, goal, and subscription icon badges"
```

---

### Task 3: Navigation Shell & Onboarding Redesign

**Files:**
- Modify: `lib/features/shell/home_shell.dart`
- Modify: `lib/features/onboarding/onboarding_screen.dart`
- Test: `test/theme_and_shell_test.dart`

**Interfaces:**
- Consumes: `AppSemanticColors` from `lib/theme/app_theme.dart`; `EntityBadge` / `BadgeVisual` from `lib/theme/entity_badges.dart`.
- Produces:
  - `HomeShell` with 4 destinations labeled `Home`, `Activity`, `Plan`, `Settings` (unchanged constructor and `HomeShellState` methods).
  - Warm, card-grouped `OnboardingScreen` with plain copy (`Track your spending, privately on your phone.`, no `READ_SMS`/`RECEIVE_SMS`), theme & accent cards, `Match phone wallpaper`, `Scan SMS inbox`, `Get started`, and `Skip for now`.

- [ ] **Step 1: Update `HomeShell` and `OnboardingScreen` tests in `test/theme_and_shell_test.dart`**

Update `HomeShell` assertions to expect `Home`, `Activity`, `Plan`, `Settings` (and verify switching tabs, `openTransactionsForAccount`, `openUnparsedQueue` still work). Verify `OnboardingScreen` contains no `READ_SMS` jargon and still supports tapping `OLED`, `Emerald`, `Scan SMS inbox`, and `Get started`.

- [ ] **Step 2: Run `flutter test test/theme_and_shell_test.dart` to verify it fails**

Run: `flutter test test/theme_and_shell_test.dart`
Expected: FAIL on `'Activity'` / `'Settings'` destination labels.

- [ ] **Step 3: Redesign `lib/features/shell/home_shell.dart` and `lib/features/onboarding/onboarding_screen.dart`**

- In `HomeShell`: update destination labels to `Home`, `Activity`, `Plan`, `Settings` with crisp rounded icons and warm subtle top border.
- In `OnboardingScreen`: warm hero header with wallet `EntityBadge`, `MUDAL` kicker, plain privacy message, grouped `Card` for **Look & feel** (theme chips, accent chips with larger color dots, `Match phone wallpaper` switch), grouped `Card` for **Automatic bank SMS** (`Scan SMS inbox` button + friendly summary card), and full-width `Get started` + `Skip for now`.

- [ ] **Step 4: Run `flutter test test/theme_and_shell_test.dart` to verify it passes**

Run: `flutter test test/theme_and_shell_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```powershell
git add lib/features/shell/home_shell.dart lib/features/onboarding/onboarding_screen.dart test/theme_and_shell_test.dart
git commit -m "feat(ui): redesign HomeShell navigation and Onboarding screen"
```

---

### Task 4: Home, Activity & Transaction Editor Redesign

**Files:**
- Modify: `lib/features/home/home_screen.dart`
- Modify: `lib/features/transactions/txns_screen.dart`
- Modify: `lib/features/transactions/tx_editor_sheet.dart`
- Test: `test/core_screens_test.dart`

**Interfaces:**
- Consumes: `AppSemanticColors` from `lib/theme/app_theme.dart`; `AccountBadge`, `CategoryBadge`, `TransactionBadge`, `EntityBadge` from `lib/theme/entity_badges.dart`.
- Produces:
  - Redesigned `HomeScreen` (`<Month> summary`, `+ Add` quick menu, tappable Monthly Summary Card with `Spent`, `Income`, budget progress bar, privacy eye toggle, warm amber unparsed SMS review card, `Your accounts` card with `AccountBadge`, `Recent activity` card with `TransactionBadge` + `See all`).
  - Redesigned `TxnsScreen` (`Activity` header, `Export` CSV + `+` add actions, rounded search field, friendly filter chips `All` / `Spent` / `Income` / `Transfers` / `Needs category` / date presets, badge-enriched Account & Category picker sheets, day-grouped rounded cards with `TransactionBadge`, transfer pill + `Unlink`).
  - Redesigned `TxEditorSheet` (preserving `tx_amount_field`, `tx_merchant_field`, `tx_save_button`, adding category/account badge icons in dropdowns and plain everyday labels).

- [ ] **Step 1: Update Home, Txns, and TxEditor tests in `test/core_screens_test.dart` and add narrow-viewport + badge assertions**

Update assertions in `test/core_screens_test.dart`:
- Home banner text matches `bank SMS to review` (and hidden when 0), budget progress shows `Spent Rs. 42,150.00 of Rs. 65,000.00 budget`, privacy mask toggle hides & restores amounts, and `AccountBadge` + `TransactionBadge` render on Home.
- Activity screen: tapping `ChoiceChip` `'Spent'` filters `direction == 'expense'`, tapping `'Export'` invokes CSV export, and `TransactionBadge` renders on rows.
- Add narrow viewport (`Size(360, 780)`) + `TextScaler.linear(1.3)` test for `HomeScreen` and `TxnsScreen` asserting zero Flutter overflow exceptions.

- [ ] **Step 2: Run `flutter test test/core_screens_test.dart` to verify updated expectations fail**

Run: `flutter test test/core_screens_test.dart`
Expected: FAIL on new plain labels / badge finders.

- [ ] **Step 3: Implement redesigned `home_screen.dart`, `txns_screen.dart`, and `tx_editor_sheet.dart`**

Keep every callback, filter query, CSV save/share flow, transfer guard, and widget `Key` intact while upgrading layout, typography, cards, badges, and plain labels.

- [ ] **Step 4: Run `flutter test test/core_screens_test.dart` to verify all Home, Activity, and TxEditor tests pass**

Run: `flutter test test/core_screens_test.dart`
Expected: PASS (note: Plan tests in the same file remain green until Task 5 updates them).

- [ ] **Step 5: Commit**

```powershell
git add lib/features/home/home_screen.dart lib/features/transactions/txns_screen.dart lib/features/transactions/tx_editor_sheet.dart test/core_screens_test.dart
git commit -m "feat(ui): redesign Home, Activity, and Transaction editor with icon badges"
```

---

### Task 5: Plan Hub Redesign (Budgets, Goals, Subscriptions)

**Files:**
- Modify: `lib/features/plan/plan_screen.dart`
- Modify: `lib/features/plan/budgets_view.dart`
- Modify: `lib/features/plan/goals_view.dart`
- Modify: `lib/features/plan/subscriptions_view.dart`
- Test: `test/core_screens_test.dart`

**Interfaces:**
- Consumes: `AppSemanticColors` from `lib/theme/app_theme.dart`; `CategoryBadge`, `GoalBadge`, `SubscriptionBadge`, `EntityBadge` from `lib/theme/entity_badges.dart`.
- Produces:
  - Card-grouped `PlanScreen` (`Budgets` / `Goals` / `Subscriptions`).
  - `BudgetsView`: rounded cards with category/budget icon badge, status pill (`On track`, `Spending fast`, `Over budget`), `8px` progress bar, spent/limit/remaining `MoneyText`, 48dp Edit/Delete actions.
  - `GoalsView`: rounded cards with `GoalBadge`, progress `%` pill, `8px` progress bar, saved/target `MoneyText`, monthly save hint, and tonal `Add money` button (preserving `goal_contrib_amount`).
  - `SubscriptionsView`: summary card with `Monthly total`, `Found automatically` cards (`SubscriptionBadge`, `Dismiss` / `Track`), `Tracked` cards (`SubscriptionBadge`, renewal pill, pause/edit), and `Repeats` label in editor.

- [ ] **Step 1: Update Plan widget tests in `test/core_screens_test.dart`**

Update assertions for `Add money` (replaces `+ Contribute`), `Found automatically` (replaces `Auto-detected`), and verify `GoalBadge` and `SubscriptionBadge` render, plus narrow-viewport (`360×780`, `1.3x` text scale) check for `PlanScreen`.

- [ ] **Step 2: Run `flutter test test/core_screens_test.dart` to verify updated Plan assertions fail**

Run: `flutter test test/core_screens_test.dart`
Expected: FAIL on `'Add money'` / `'Found automatically'`.

- [ ] **Step 3: Implement redesigned `plan_screen.dart`, `budgets_view.dart`, `goals_view.dart`, and `subscriptions_view.dart`**

Preserve all repository calls, archived-account & missing-category guards, overdue date picker bounds, and `goal_contrib_amount` key.

- [ ] **Step 4: Run `flutter test test/core_screens_test.dart` to verify all tests pass**

Run: `flutter test test/core_screens_test.dart`
Expected: PASS.

- [ ] **Step 5: Commit**

```powershell
git add lib/features/plan/plan_screen.dart lib/features/plan/budgets_view.dart lib/features/plan/goals_view.dart lib/features/plan/subscriptions_view.dart test/core_screens_test.dart
git commit -m "feat(ui): redesign Plan hub (Budgets, Goals, Subscriptions) with badges and cards"
```

---

### Task 6: Settings Hub & Sub-screens Redesign

**Files:**
- Modify: `lib/features/rules/rules_screen.dart`
- Modify: `lib/features/rules/appearance_screen.dart`
- Modify: `lib/features/rules/accounts_screen.dart`
- Modify: `lib/features/rules/auto_rules_screen.dart`
- Modify: `lib/features/rules/sms_formats_screen.dart`
- Modify: `lib/features/rules/sms_builder_screen.dart`
- Test: `test/sms_builder_screen_test.dart`

**Interfaces:**
- Consumes: `AppSemanticColors` from `lib/theme/app_theme.dart`; `AccountBadge`, `CategoryBadge`, `EntityBadge`, `resolveBankSenderBadge` from `lib/theme/entity_badges.dart`.
- Produces:
  - `RulesScreen`: `Settings` header, `Paste SMS` button, two grouped M3 cards (`Messages to review`, `Bank SMS formats`, `Auto-sort rules`, `Blocked senders`; `Bank accounts`, `Appearance`) with tinted icon badges, plain privacy footer.
  - `AppearanceScreen`: live preview card, warm theme chips, larger accent swatches, `Match phone wallpaper` toggle.
  - `AccountsScreen`: grouped cards with `AccountBadge`, plain editor (`Bank name`, `Last 4 digits (optional)`), archived section, merge flow (preserving `merge_account_<id>`, `merge_target_dropdown`, `merge_confirm_button`).
  - `AutoRulesScreen`: grouped cards with category icon badge, plain summary & editor (preserving `rule_name_field`, `rule_pattern_field`, `rule_save_button`).
  - `SmsFormatsScreen`: grouped `Your formats` and `Built-in` cards with bank badges (preserving `delete_template_<id>`, `toggle_template_<id>`).
  - `SmsBuilderScreen`: warm token card, plain guidance (`Auto-detected fields · tap any row to fix`), high-contrast role rows, `Looks right — Save & scan` button (preserving all `sms_*`, `field_row_*`, `paste_sms_*`, `save_template_button` keys).

- [ ] **Step 1: Update `test/sms_builder_screen_test.dart` for the new plain Settings labels**

Update text finders in `test/sms_builder_screen_test.dart`:
- `'Messages to review'`, `'Bank SMS formats'`, `'Auto-sort rules'`, `'Bank accounts'`, `'Blocked senders'`, `'Appearance'`, `'Match phone wallpaper'`, `'Looks right — Save & scan'`.
- Keep all `Key(...)` checks and behavioral assertions identical; add assertion that `AccountBadge` renders on `AccountsScreen`.

- [ ] **Step 2: Run `flutter test test/sms_builder_screen_test.dart` to verify updated expectations fail**

Run: `flutter test test/sms_builder_screen_test.dart`
Expected: FAIL on updated Settings labels.

- [ ] **Step 3: Implement redesigned Settings hub and all 5 sub-screens**

Refactor `rules_screen.dart`, `appearance_screen.dart`, `accounts_screen.dart`, `auto_rules_screen.dart`, `sms_formats_screen.dart`, and `sms_builder_screen.dart` with grouped cards, tinted icon badges, plain copy, and 48dp+ touch targets while preserving every key, dialog, and error guard.

- [ ] **Step 4: Run full Flutter test suite & analyzer, and hot-restart live emulator**

Run: `flutter analyze; flutter test`
Expected: 0 analyzer issues, 100% of tests PASS.
Verify `git diff --name-only` shows zero changes to `rust/`, `android/`, `lib/src/rust/`, `lib/platform/`, or `pubspec.yaml`.

- [ ] **Step 5: Commit**

```powershell
git add lib/features/rules/ test/sms_builder_screen_test.dart
git commit -m "feat(ui): redesign Settings hub, Appearance, Accounts, Rules, and SMS Builder"
```
