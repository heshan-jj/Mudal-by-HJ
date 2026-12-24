import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyyyy/features/rules/accounts_screen.dart';
import 'package:moneyyyy/features/rules/appearance_screen.dart';
import 'package:moneyyyy/features/rules/auto_rules_screen.dart';
import 'package:moneyyyy/features/rules/rules_screen.dart';
import 'package:moneyyyy/features/rules/sms_builder_screen.dart';
import 'package:moneyyyy/features/rules/sms_formats_screen.dart';
import 'package:moneyyyy/src/rust/api.dart';
import 'package:moneyyyy/state/app_state.dart';
import 'package:moneyyyy/theme/app_theme.dart';
import 'package:moneyyyy/theme/entity_badges.dart';

SpanAssignmentDto _spanFor(String body, String needle, String role) {
  final charStart = body.indexOf(needle);
  if (charStart < 0) {
    throw ArgumentError('Needle "$needle" not found in "$body"');
  }
  final start = utf8.encode(body.substring(0, charStart)).length;
  final end = start + utf8.encode(needle).length;
  return SpanAssignmentDto(start: start, end: end, role: role);
}

List<TokenSpanDto> _tokenize(String body) {
  final matches = RegExp(r'\S+').allMatches(body).toList();
  return [
    for (var i = 0; i < matches.length; i++)
      TokenSpanDto(
        index: i,
        start: utf8.encode(body.substring(0, matches[i].start)).length,
        end: utf8.encode(body.substring(0, matches[i].end)).length,
        text: matches[i].group(0)!,
      ),
  ];
}

class _RulesFakeRepository implements MoneyRepository {
  _RulesFakeRepository({
    List<UnparsedSmsDto>? unparsed,
    List<SmsTemplateDto>? templates,
    List<RuleDto>? rules,
    List<AccountDto>? accounts,
    List<CategoryDto>? categories,
    AutoGuessDto? guess,
  }) : unparsed = List.of(unparsed ?? _defaultUnparsed),
       templates = List.of(templates ?? _defaultTemplates),
       rules = List.of(rules ?? _defaultRules),
       accounts = List.of(accounts ?? _defaultAccounts),
       categories = List.of(categories ?? _defaultCategories),
       guess = guess ?? _defaultGuess();

  static const sampleSender = 'COMBANK';
  static const sampleBody =
      'Paid Rs. 2,450.00 at KEELLS COLOMBO using **4821 Bal Rs. 15,000.00';

  static AutoGuessDto _defaultGuess() => AutoGuessDto(
    sender: sampleSender,
    body: sampleBody,
    tokens: _tokenize(sampleBody),
    direction: 'expense',
    assignments: [
      _spanFor(sampleBody, 'Rs. 2,450.00', 'amount'),
      _spanFor(sampleBody, 'KEELLS', 'merchant'),
      _spanFor(sampleBody, '**4821', 'account'),
      _spanFor(sampleBody, 'Rs. 15,000.00', 'balance'),
    ],
    matchCount: 3,
  );

  static const _defaultUnparsed = <UnparsedSmsDto>[
    UnparsedSmsDto(
      id: 1,
      sender: sampleSender,
      body: sampleBody,
      receivedAtMs: 1743465600000,
      status: 'pending',
    ),
    UnparsedSmsDto(
      id: 2,
      sender: 'PROMO',
      body: 'Flash sale 20% off today',
      receivedAtMs: 1743465700000,
      status: 'pending',
    ),
  ];

  static const _defaultTemplates = <SmsTemplateDto>[
    SmsTemplateDto(
      id: 10,
      senderPattern: 'COMBANK',
      name: 'ComBank Builtin Card',
      direction: 'expense',
      anchorsJson: '[]',
      priority: 10,
      isBuiltin: true,
      isEnabled: true,
      sampleBody: 'Card purchase Rs. 100.00',
    ),
    SmsTemplateDto(
      id: 11,
      senderPattern: 'NTB',
      name: 'NTB Custom Alert',
      direction: 'expense',
      anchorsJson: '[]',
      priority: 50,
      isBuiltin: false,
      isEnabled: true,
      sampleBody: 'Debited Rs. 500.00 at Cafe',
    ),
  ];

  static const _defaultRules = <RuleDto>[
    RuleDto(
      id: 20,
      name: 'Keells Groceries',
      matchField: 'merchant',
      matchPattern: 'keells',
      setCategoryId: 10,
      addLabels: ['food'],
      priority: 50,
      isEnabled: true,
    ),
  ];

  static const _defaultAccounts = <AccountDto>[
    AccountDto(
      id: 1,
      bankKey: 'COMBANK',
      name: 'ComBank Savings',
      accountHint: '4821',
      accountType: 'savings',
      balanceMinor: 15000000,
      colorHex: '#5EA0FF',
      isArchived: false,
    ),
    AccountDto(
      id: 2,
      bankKey: 'HNB',
      name: 'HNB Current',
      accountHint: '9012',
      accountType: 'current',
      balanceMinor: 7500000,
      colorHex: '#2EA078',
      isArchived: false,
    ),
  ];

  static const _defaultCategories = <CategoryDto>[
    CategoryDto(id: 10, name: 'Groceries', isIncome: false, isSystem: true),
    CategoryDto(id: 11, name: 'Dining', isIncome: false, isSystem: true),
  ];

  List<UnparsedSmsDto> unparsed;
  List<SmsTemplateDto> templates;
  List<RuleDto> rules;
  List<AccountDto> accounts;
  List<CategoryDto> categories;
  AutoGuessDto guess;
  int previewResult = 5;
  final Map<String, String> settings = {};

  final List<(int, bool)> ignoredCalls = [];
  final List<(String, List<SpanAssignmentDto>, String?)> previewCalls = [];
  final List<(String, String, String, List<SpanAssignmentDto>, String?)>
  saveTemplateCalls = [];
  final List<(int, bool)> toggledTemplates = [];
  final List<int> deletedTemplates = [];
  final List<RuleUpsertDto> upsertedRules = [];
  final List<int> deletedRules = [];
  final List<AccountUpsertDto> upsertedAccounts = [];
  final List<(int, int)> mergeCalls = [];
  int reapplyAllPreviewResult = 0;
  int reapplyAllApplyResult = 0;
  final List<bool> reapplyAllCalls = [];
  Completer<int>? pendingReapplyCompleter;
  ApplyRuleResultDto applyRulePreviewResult = const ApplyRuleResultDto(
    updatedCount: 0,
  );
  ApplyRuleResultDto applyRuleResult = const ApplyRuleResultDto(
    updatedCount: 0,
  );
  final List<(int, bool)> applyRuleCalls = [];
  Completer<ApplyRuleResultDto>? pendingApplyRuleCompleter;
  int homeSummaryCalls = 0;

  @override
  Future<bool> hasSmsPermissions() async => true;

  @override
  Future<bool> requestSmsPermissions() async => true;

  @override
  Future<List<RawSmsDto>> readInboxSms({int sinceMs = 0}) async => const [];

  @override
  Future<List<RawSmsDto>> peekQueuedSms() async => const [];

  @override
  Future<void> ackQueuedSms(int count) async {}

  @override
  Future<IngestReportDto?> drainQueuedSms() async => null;

  @override
  Future<bool> hasNotificationPermission() async => false;

  @override
  Future<bool> requestNotificationPermission() async => false;

  @override
  Future<void> openNotificationSettings() async {}

  @override
  Future<String?> consumePendingTab() async => null;

  @override
  void setPlatformEventHandlers({
    VoidCallback? onTransactionsIngested,
    ValueChanged<String>? onOpenTabRequested,
  }) {}

  @override
  Future<WidgetSnapshotDto> getWidgetSnapshot(int nowMs) async =>
      const WidgetSnapshotDto(
        todaySpentMinor: 0,
        todayDateSlst: '2026-12-24',
        goals: [],
      );

  @override
  Future<bool> saveCsvWithPicker(String filename, String content) async => true;

  @override
  Future<bool> shareCsv(String filename, String content) async => true;

  @override
  Future<IngestReportDto> ingestSmsBatch(List<RawSmsDto> batch) async =>
      const IngestReportDto(
        parsed: 0,
        queuedUnparsed: 0,
        ignored: 0,
        duplicates: 0,
      );

  @override
  Future<List<UnparsedSmsDto>> listPendingUnparsed() async => unparsed;

  @override
  Future<void> ignoreUnparsed(int id, {required bool ignoreSender}) async {
    ignoredCalls.add((id, ignoreSender));
    unparsed.removeWhere((u) => u.id == id);
  }

  @override
  Future<AutoGuessDto> autoGuessSms(String sender, String body) async => guess;

  @override
  Future<int> previewTemplateMatches({
    required String sender,
    required String body,
    required String direction,
    required List<SpanAssignmentDto> assignments,
    String? regexOverride,
  }) async {
    previewCalls.add((direction, List.of(assignments), regexOverride));
    return previewResult;
  }

  @override
  Future<TemplateSaveResultDto> saveTemplateAndBackfill({
    required String name,
    required String senderPattern,
    required String sampleBody,
    required String direction,
    required List<SpanAssignmentDto> assignments,
    String? regexOverride,
  }) async {
    saveTemplateCalls.add((
      name,
      senderPattern,
      direction,
      List.of(assignments),
      regexOverride,
    ));
    return TemplateSaveResultDto(
      templateId: 99,
      backfilledCount: previewResult,
    );
  }

  @override
  Future<List<SmsTemplateDto>> listTemplates() async => templates;

  @override
  Future<void> toggleTemplate(int id, {required bool enabled}) async {
    toggledTemplates.add((id, enabled));
    templates = [
      for (final t in templates)
        if (t.id == id)
          SmsTemplateDto(
            id: t.id,
            senderPattern: t.senderPattern,
            name: t.name,
            direction: t.direction,
            anchorsJson: t.anchorsJson,
            regexOverride: t.regexOverride,
            priority: t.priority,
            isBuiltin: t.isBuiltin,
            isEnabled: enabled,
            sampleBody: t.sampleBody,
          )
        else
          t,
    ];
  }

  @override
  Future<void> deleteTemplate(int id) async {
    deletedTemplates.add(id);
    templates.removeWhere((t) => t.id == id);
  }

  @override
  Future<HomeSummaryDto> getHomeSummary(int nowMs) async {
    homeSummaryCalls++;
    return HomeSummaryDto(
      netBalanceMinor: 22500000,
      monthSpentMinor: 0,
      monthIncomeMinor: 0,
      pendingUnparsedCount: unparsed.length,
      accounts: accounts,
      recentTransactions: const [],
    );
  }

  @override
  Future<List<AccountDto>> listAccounts({bool includeArchived = false}) async =>
      includeArchived
      ? accounts
      : accounts.where((a) => !a.isArchived).toList();

  @override
  Future<int> upsertAccount(AccountUpsertDto input) async {
    upsertedAccounts.add(input);
    return input.id ?? 55;
  }

  @override
  Future<void> mergeAccounts(int sourceId, int targetId) async {
    mergeCalls.add((sourceId, targetId));
  }

  @override
  Future<List<LedgerRowDto>> queryTransactions(LedgerFilterDto filter) async =>
      const [];

  @override
  Future<int> upsertManualTransaction(ManualTxInputDto input) async => 1;

  @override
  Future<TxUpdateResultDto> updateTransaction(TxUpdateDto input) async =>
      const TxUpdateResultDto(updatedCount: 0);

  @override
  Future<ApplyRuleResultDto> previewMerchantRuleMatches({
    required int txId,
    required String direction,
    int? categoryId,
    required String merchant,
  }) async => const ApplyRuleResultDto(updatedCount: 0);

  @override
  Future<ApplyRuleResultDto> applyRuleToExisting(
    int ruleId, {
    required bool dryRun,
  }) async {
    applyRuleCalls.add((ruleId, dryRun));
    if (pendingApplyRuleCompleter != null && dryRun) {
      return pendingApplyRuleCompleter!.future;
    }
    return dryRun ? applyRulePreviewResult : applyRuleResult;
  }

  @override
  Future<int> reapplyAllRules({required bool dryRun}) async {
    reapplyAllCalls.add(dryRun);
    if (pendingReapplyCompleter != null && dryRun) {
      return pendingReapplyCompleter!.future;
    }
    return dryRun ? reapplyAllPreviewResult : reapplyAllApplyResult;
  }

  @override
  Future<void> deleteTransaction(int id) async {}

  @override
  Future<void> unlinkTransfer(String pairId) async {}

  @override
  Future<String> exportCsv(LedgerFilterDto filter) async => '';

  @override
  Future<List<CategoryDto>> listCategories() async => categories;

  @override
  Future<List<RuleDto>> listRules() async => rules;

  @override
  Future<int> upsertRule(RuleUpsertDto input) async {
    upsertedRules.add(input);
    return input.id ?? 33;
  }

  @override
  Future<void> deleteRule(int id) async {
    deletedRules.add(id);
    rules.removeWhere((r) => r.id == id);
  }

  @override
  Future<List<SubscriptionDto>> listSubscriptions() async => const [];

  @override
  Future<int> refreshSubscriptions() async => 0;

  @override
  Future<int> upsertSubscription(SubscriptionUpsertDto input) async => 1;

  @override
  Future<void> setSubscriptionStatus(int id, String status) async {}

  @override
  Future<List<BudgetProgressDto>> listBudgets(int nowMs) async => const [];

  @override
  Future<int> upsertBudget(BudgetUpsertDto input) async => 1;

  @override
  Future<void> deleteBudget(int id) async {}

  @override
  Future<List<GoalProgressDto>> listGoals(int nowMs) async => const [];

  @override
  Future<int> upsertGoal(GoalUpsertDto input) async => 1;

  @override
  Future<void> addGoalContribution({
    required int goalId,
    required int amountMinor,
    String? note,
    required int createdAtMs,
  }) async {}

  @override
  Future<void> deleteGoal(int id) async {}

  @override
  Future<List<SettingEntryDto>> getSettings() async => settings.entries
      .map((e) => SettingEntryDto(key: e.key, valueJson: e.value))
      .toList();

  @override
  Future<void> setSetting(String key, String valueJson) async {
    settings[key] = valueJson;
  }
}

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: buildAppTheme(
      brightness: Brightness.dark,
      oled: false,
      accent: AccentSeed.cobalt,
    ),
    home: child,
  );
}

void main() {
  testWidgets(
    'sms_builder_renders_autoguess_tap_to_fix_updates_preview_and_saves',
    (tester) async {
      final repo = _RulesFakeRepository();
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(
        _wrap(
          SmsBuilderScreen(
            appState: state,
            sender: _RulesFakeRepository.sampleSender,
            body: _RulesFakeRepository.sampleBody,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Teach COMBANK'), findsOneWidget);
      expect(find.text('3 matches'), findsOneWidget);
      expect(find.text('Amount'), findsOneWidget);
      expect(find.text('Rs. 2,450.00'), findsOneWidget);
      expect(find.text('Merchant'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('field_row_merchant')),
          matching: find.text('KEELLS'),
        ),
        findsOneWidget,
      );
      expect(find.text('Account'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('field_row_account')),
          matching: find.text('**4821'),
        ),
        findsOneWidget,
      );
      expect(find.text('Balance after'), findsOneWidget);
      expect(find.text('Rs. 15,000.00'), findsOneWidget);

      // Inline colored spans are rendered inside the SMS preview box.
      final tokenBox = find.byKey(const Key('sms_token_box'));
      expect(
        find.descendant(of: tokenBox, matching: find.text('KEELLS')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: tokenBox, matching: find.text('COLOMBO')),
        findsOneWidget,
      );

      // Tap Merchant row to activate tap-to-tag token picker.
      await tester.tap(find.byKey(const Key('field_row_merchant')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Tap a token'), findsOneWidget);

      // Tap COLOMBO token to replace Merchant span and trigger preview.
      repo.previewResult = 5;
      await tester.tap(
        find.descendant(of: tokenBox, matching: find.text('COLOMBO')),
      );
      await tester.pumpAndSettle();

      expect(find.text('5 matches'), findsOneWidget);
      expect(repo.previewCalls, isNotEmpty);
      final updatedMerchant = repo.previewCalls.last.$2.firstWhere(
        (a) => a.role == 'merchant',
      );
      final sliced = utf8.decode(
        utf8
            .encode(_RulesFakeRepository.sampleBody)
            .sublist(updatedMerchant.start, updatedMerchant.end),
      );
      expect(sliced, 'COLOMBO');

      // Save & scan sends updated assignments.
      await tester.tap(find.text('Looks right — Save & scan'));
      await tester.pumpAndSettle();

      expect(repo.saveTemplateCalls.length, 1);
      final savedAssignments = repo.saveTemplateCalls.single.$4;
      final savedMerchant = savedAssignments.firstWhere(
        (a) => a.role == 'merchant',
      );
      expect(savedMerchant, updatedMerchant);
    },
  );

  testWidgets('rules_screen_navigates_to_appearance_and_updates_theme', (
    tester,
  ) async {
    final repo = _RulesFakeRepository();
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(
      _wrap(Scaffold(body: RulesScreen(appState: state))),
    );
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    expect(find.byType(AppearanceScreen), findsOneWidget);

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(state.themeMode, AppThemeMode.light);

    await tester.tap(find.text('OLED'));
    await tester.pumpAndSettle();
    expect(state.themeMode, AppThemeMode.oled);

    await tester.tap(find.text('Emerald'));
    await tester.pumpAndSettle();
    expect(state.accentSeed, AccentSeed.emerald);

    await tester.tap(find.text('Match phone wallpaper'));
    await tester.pumpAndSettle();
    expect(state.useDynamicColor, isTrue);
    expect(find.textContaining('Wallpaper colors override'), findsOneWidget);
  });

  testWidgets('rules_screen_navigates_to_accounts_and_merges_accounts', (
    tester,
  ) async {
    final repo = _RulesFakeRepository();
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(
      _wrap(Scaffold(body: RulesScreen(appState: state))),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Bank accounts'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountsScreen), findsOneWidget);
    expect(find.byType(AccountBadge), findsNWidgets(2));
    expect(find.text('ComBank Savings'), findsOneWidget);
    expect(find.text('HNB Current'), findsOneWidget);

    await tester.tap(find.byKey(const Key('merge_account_1')));
    await tester.pumpAndSettle();

    expect(find.text('Merge account'), findsOneWidget);
    await tester.tap(find.byKey(const Key('merge_confirm_button')));
    await tester.pumpAndSettle();

    expect(repo.mergeCalls, [(1, 2)]);
  });

  testWidgets('rules_screen_formats_rules_and_unparsed_queue_actions', (
    tester,
  ) async {
    final repo = _RulesFakeRepository();
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(
      _wrap(Scaffold(body: RulesScreen(appState: state))),
    );
    await tester.pumpAndSettle();

    // SMS Formats: toggle builtin and delete user template
    await tester.tap(find.text('Bank SMS formats'));
    await tester.pumpAndSettle();
    expect(find.byType(SmsFormatsScreen), findsOneWidget);
    expect(find.text('ComBank Builtin Card'), findsOneWidget);
    expect(find.text('NTB Custom Alert'), findsOneWidget);

    await tester.tap(find.byKey(const Key('delete_template_11')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(repo.deletedTemplates, [11]);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Auto-Rules: open and add a rule
    await tester.tap(find.text('Auto-sort rules'));
    await tester.pumpAndSettle();
    expect(find.byType(AutoRulesScreen), findsOneWidget);
    expect(find.text('Keells Groceries'), findsOneWidget);

    await tester.tap(find.byTooltip('Add rule'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('rule_name_field')), 'Uber');
    await tester.enterText(find.byKey(const Key('rule_pattern_field')), 'uber');
    await tester.ensureVisible(find.byKey(const Key('rule_save_button')));
    await tester.tap(find.byKey(const Key('rule_save_button')));
    await tester.pumpAndSettle();
    expect(repo.upsertedRules.length, 1);
    expect(repo.upsertedRules.single.name, 'Uber');
    expect(repo.upsertedRules.single.matchPattern, 'uber');

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Unparsed SMS queue: ignore promo and tap bank SMS -> SmsBuilderScreen
    await tester.tap(find.text('Messages to review'));
    await tester.pumpAndSettle();
    expect(find.text('PROMO'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ignore_unparsed_2')));
    await tester.pumpAndSettle();
    expect(repo.ignoredCalls, [(2, false)]);

    await tester.tap(find.text('COMBANK'));
    await tester.pumpAndSettle();
    expect(find.byType(SmsBuilderScreen), findsOneWidget);
  });

  testWidgets(
    'rules_screen_updates_counts_when_app_state_home_summary_changes',
    (tester) async {
      final repo = _RulesFakeRepository();
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(
        _wrap(Scaffold(body: RulesScreen(appState: state))),
      );
      await tester.pumpAndSettle();

      expect(
        find.text('2'),
        findsNWidgets(3),
      ); // unparsed=2, templates=2, accounts=2

      // Simulate background sync adding an unparsed SMS, template, and rule.
      repo.unparsed.add(
        const UnparsedSmsDto(
          id: 3,
          sender: 'SAMP',
          body: 'Paid Rs. 999.00 at Shop',
          receivedAtMs: 1743465800000,
          status: 'pending',
        ),
      );
      repo.templates.add(
        const SmsTemplateDto(
          id: 12,
          senderPattern: 'SAMP',
          name: 'Sampath Custom',
          direction: 'expense',
          anchorsJson: '[]',
          priority: 50,
          isBuiltin: false,
          isEnabled: true,
          sampleBody: 'Paid Rs. 999.00 at Shop',
        ),
      );
      repo.rules.add(
        const RuleDto(
          id: 21,
          name: 'Sampath Rule',
          matchField: 'sender',
          matchPattern: 'SAMP',
          addLabels: [],
          priority: 40,
          isEnabled: true,
        ),
      );

      await state.refreshAll();
      await tester.pumpAndSettle();

      expect(find.text('3'), findsNWidgets(2)); // unparsed=3, templates=3
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Auto-sort rules'),
            matching: find.byType(InkWell),
          ),
          matching: find.text('2'),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('merged_account_shows_badge_and_cannot_open_editor', (
    tester,
  ) async {
    final repo = _RulesFakeRepository(
      accounts: const [
        AccountDto(
          id: 1,
          bankKey: 'COMBANK',
          name: 'ComBank Main',
          accountType: 'savings',
          balanceMinor: 10000000,
          isArchived: false,
        ),
        AccountDto(
          id: 2,
          bankKey: 'COMBANK',
          name: 'ComBank Old',
          accountType: 'savings',
          balanceMinor: 0,
          isArchived: true,
          mergedIntoId: 1,
        ),
      ],
    );
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(_wrap(AccountsScreen(appState: state)));
    await tester.pumpAndSettle();

    expect(find.text('Merged'), findsOneWidget);
    await tester.tap(find.text('ComBank Old'));
    await tester.pumpAndSettle();
    expect(find.text('Edit account'), findsNothing);
  });

  testWidgets('ignore_sender_confirms_and_ignored_senders_screen_restores', (
    tester,
  ) async {
    final repo = _RulesFakeRepository();
    repo.settings['ignored_senders'] = '["OLD_SPAM"]';
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(
      _wrap(Scaffold(body: RulesScreen(appState: state))),
    );
    await tester.pumpAndSettle();

    // Confirm dialog guards Ignore Sender.
    await tester.tap(find.text('Messages to review'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ignore_sender_2')));
    await tester.pumpAndSettle();
    expect(find.text('Ignore sender "PROMO"?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(repo.ignoredCalls, isEmpty);

    await tester.tap(find.byKey(const Key('ignore_sender_2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm_ignore_sender')));
    await tester.pumpAndSettle();
    expect(repo.ignoredCalls, [(2, true)]);

    await tester.pageBack();
    await tester.pumpAndSettle();

    // Ignored Senders sub-screen lists and removes entries via setSetting.
    await tester.tap(find.text('Blocked senders'));
    await tester.pumpAndSettle();
    expect(find.text('OLD_SPAM'), findsOneWidget);
    await tester.tap(find.byKey(const Key('unignore_sender_OLD_SPAM')));
    await tester.pumpAndSettle();
    expect(find.text('No blocked senders.'), findsOneWidget);
    expect(repo.settings['ignored_senders'], '[]');
  });

  testWidgets(
    'sms_builder_pops_cleanly_even_if_refresh_all_throws_after_save',
    (tester) async {
      final repo = _RulesFakeRepository();
      final state = _ThrowingRefreshAppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () => SmsBuilderScreen.open(
                  context,
                  appState: state,
                  sender: _RulesFakeRepository.sampleSender,
                  body: _RulesFakeRepository.sampleBody,
                ),
                child: const Text('Open Builder'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Builder'));
      await tester.pumpAndSettle();
      expect(find.byType(SmsBuilderScreen), findsOneWidget);

      await tester.tap(find.text('Looks right — Save & scan'));
      await tester.pumpAndSettle();

      expect(repo.saveTemplateCalls.length, 1);
      expect(find.byType(SmsBuilderScreen), findsNothing);
      expect(find.text('Open Builder'), findsOneWidget);
      expect(find.textContaining('Saved format · 5 imported'), findsOneWidget);
      expect(find.textContaining('refresh will retry'), findsOneWidget);
    },
  );

  testWidgets(
    'settings_appearance_accounts_and_builder_render_cleanly_at_360dp_1_3x',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = _RulesFakeRepository();
      repo.settings['use_dynamic_color'] = 'true';
      final state = AppState(repository: repo);
      await state.loadInitial();

      Widget narrowWrap(Widget child) => MaterialApp(
        theme: buildAppTheme(
          brightness: Brightness.dark,
          oled: false,
          accent: AccentSeed.cobalt,
        ),
        builder: (context, appChild) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.3)),
          child: appChild!,
        ),
        home: child,
      );

      await tester.pumpWidget(
        narrowWrap(Scaffold(body: RulesScreen(appState: state))),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(narrowWrap(AppearanceScreen(appState: state)));
      await tester.pumpAndSettle();

      await tester.pumpWidget(narrowWrap(AccountsScreen(appState: state)));
      await tester.pumpAndSettle();

      // Render AutoRulesScreen on a pushed route (with BackButton) at 360dp @ 1.3x
      // and verify the AppBar title keeps ample horizontal space (no truncation).
      await tester.pumpWidget(
        narrowWrap(
          Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => AutoRulesScreen(appState: state),
                  ),
                ),
                child: const Text('Open Rules'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Rules'));
      await tester.pumpAndSettle();
      final titleBox = tester.renderObject<RenderBox>(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Auto-sort rules'),
        ),
      );
      expect(titleBox.size.width, greaterThanOrEqualTo(220));
      expect(find.text('Re-apply all'), findsOneWidget);

      await tester.pumpWidget(
        narrowWrap(
          SmsBuilderScreen(
            appState: state,
            sender: _RulesFakeRepository.sampleSender,
            body: _RulesFakeRepository.sampleBody,
          ),
        ),
      );
      await tester.pumpAndSettle();
    },
  );

  testWidgets('auto_rules_reapply_all_previews_confirms_and_refreshes', (
    tester,
  ) async {
    final repo = _RulesFakeRepository()
      ..reapplyAllPreviewResult = 4
      ..reapplyAllApplyResult = 4;
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(_wrap(AutoRulesScreen(appState: state)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Re-apply all'));
    await tester.pumpAndSettle();
    expect(repo.reapplyAllCalls, [true]);
    expect(find.textContaining('4'), findsWidgets);

    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(repo.reapplyAllCalls, [true, false]);
    expect(repo.homeSummaryCalls, greaterThan(1));
    expect(find.textContaining('Updated 4 transaction'), findsOneWidget);

    ScaffoldMessenger.of(tester.element(find.byType(AutoRulesScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();

    // When dryRun returns 0 -> SnackBar without dialog or write.
    repo.reapplyAllCalls.clear();
    repo.reapplyAllPreviewResult = 0;
    await tester.tap(find.text('Re-apply all'));
    await tester.pumpAndSettle();
    expect(repo.reapplyAllCalls, [true]);
    expect(find.text('All transactions already match'), findsOneWidget);
  });

  testWidgets(
    'auto_rules_apply_single_rule_previews_confirms_and_reports_blocking_rule',
    (tester) async {
      final repo = _RulesFakeRepository()
        ..applyRulePreviewResult = const ApplyRuleResultDto(
          updatedCount: 2,
          blockedByRuleName: 'Top Rule',
        )
        ..applyRuleResult = const ApplyRuleResultDto(
          updatedCount: 2,
          blockedByRuleName: 'Top Rule',
        );
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(_wrap(AutoRulesScreen(appState: state)));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Apply to existing').first);
      await tester.pumpAndSettle();
      expect(repo.applyRuleCalls.single.$2, isTrue);
      expect(find.textContaining('2'), findsWidgets);
      expect(find.textContaining('Top Rule'), findsOneWidget);

      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(repo.applyRuleCalls.length, 2);
      expect(repo.applyRuleCalls.last.$2, isFalse);
      expect(repo.homeSummaryCalls, greaterThan(1));
      expect(find.textContaining('Top Rule'), findsOneWidget);
    },
  );

  testWidgets('auto_rules_busy_guard_prevents_double_tap_reapply_and_single_apply', (
    tester,
  ) async {
    final repo = _RulesFakeRepository();
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(_wrap(AutoRulesScreen(appState: state)));
    await tester.pumpAndSettle();

    // Hold first reapplyAll call in flight; second tap & single-rule tap must be ignored.
    final reapplyCompleter = Completer<int>();
    repo.pendingReapplyCompleter = reapplyCompleter;
    await tester.tap(find.text('Re-apply all'));
    await tester.pump();
    await tester.tap(find.text('Re-apply all'));
    await tester.tap(find.byTooltip('Apply to existing').first);
    await tester.pump();
    expect(repo.reapplyAllCalls, [true]);
    expect(repo.applyRuleCalls, isEmpty);

    reapplyCompleter.complete(0);
    await tester.pumpAndSettle();
    repo.pendingReapplyCompleter = null;

    // Hold single-rule apply in flight; double tap & reapply tap must be ignored.
    final applyCompleter = Completer<ApplyRuleResultDto>();
    repo.pendingApplyRuleCompleter = applyCompleter;
    await tester.tap(find.byTooltip('Apply to existing').first);
    await tester.pump();
    await tester.tap(find.byTooltip('Apply to existing').first);
    await tester.tap(find.text('Re-apply all'));
    await tester.pump();
    expect(repo.applyRuleCalls.length, 1);
    expect(repo.reapplyAllCalls.length, 1);

    applyCompleter.complete(const ApplyRuleResultDto(updatedCount: 0));
    await tester.pumpAndSettle();
  });

  testWidgets('rule_editor_shows_raw_sms_forward_only_note', (tester) async {
    final repo = _RulesFakeRepository();
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(_wrap(AutoRulesScreen(appState: state)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Add rule'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Place / merchant'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full SMS text'));
    await tester.pumpAndSettle();

    expect(find.textContaining('new incoming SMS only'), findsOneWidget);
  });
}

class _ThrowingRefreshAppState extends AppState {
  _ThrowingRefreshAppState({required super.repository});

  @override
  Future<void> refreshAll() async {
    throw Exception('simulated refresh failure');
  }
}
