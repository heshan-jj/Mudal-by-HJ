import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyyyy/features/home/home_screen.dart';
import 'package:moneyyyy/features/plan/plan_screen.dart';
import 'package:moneyyyy/features/transactions/tx_editor_sheet.dart';
import 'package:moneyyyy/features/transactions/txns_screen.dart';
import 'package:moneyyyy/src/rust/api.dart';
import 'package:moneyyyy/state/app_state.dart';
import 'package:moneyyyy/theme/app_theme.dart';
import 'package:moneyyyy/theme/entity_badges.dart';
import 'package:moneyyyy/theme/formatters.dart';

class _CoreFakeRepository implements MoneyRepository {
  _CoreFakeRepository({
    HomeSummaryDto? homeSummary,
    List<AccountDto>? accounts,
    List<CategoryDto>? categories,
    List<LedgerRowDto>? transactions,
    List<BudgetProgressDto>? budgets,
    List<GoalProgressDto>? goals,
    List<SubscriptionDto>? subscriptions,
  }) : homeSummary = homeSummary ?? _defaultSummary(),
       accounts = accounts ?? _defaultAccounts,
       categories = categories ?? _defaultCategories,
       transactions = transactions ?? _defaultTransactions,
       budgets = budgets ?? _defaultBudgets,
       goals = goals ?? _defaultGoals,
       subscriptions = subscriptions ?? _defaultSubscriptions;

  HomeSummaryDto homeSummary;
  List<AccountDto> accounts;
  List<CategoryDto> categories;
  List<LedgerRowDto> transactions;
  List<BudgetProgressDto> budgets;
  List<GoalProgressDto> goals;
  List<SubscriptionDto> subscriptions;
  String csvPayload = 'date,merchant,amount\n2026-12-01,Keells,-3450.50\n';
  bool throwOnReadInbox = false;
  bool throwOnShareCsv = false;
  bool throwOnSetSubStatus = false;
  bool throwOnDeleteBudget = false;
  bool throwOnDeleteGoal = false;
  List<RawSmsDto> inboxMessages = const [];
  int ingestDuplicates = 0;
  int homeSummaryCalls = 0;
  ApplyRuleResultDto previewRuleResult = const ApplyRuleResultDto(
    updatedCount: 0,
  );
  TxUpdateResultDto updateTxResult = const TxUpdateResultDto(updatedCount: 0);
  int previewMerchantRuleCalls = 0;

  bool notificationPermission = false;
  bool requestNotificationResult = false;
  int openNotificationSettingsCalls = 0;
  final Map<String, String> settings = {};

  final List<LedgerFilterDto> queriedFilters = [];
  final List<LedgerFilterDto> exportedFilters = [];
  final List<(String, String)> savedCsvCalls = [];
  final List<(String, String)> sharedCsvCalls = [];
  final List<ManualTxInputDto> manualTxCalls = [];
  final List<TxUpdateDto> updatedTxCalls = [];
  final List<int> deletedTxIds = [];
  final List<String> unlinkedPairs = [];
  final List<(int, String)> statusUpdates = [];
  final List<(int, int, String?)> contributionCalls = [];
  final List<BudgetUpsertDto> budgetUpserts = [];
  final List<GoalUpsertDto> goalUpserts = [];
  final List<SubscriptionUpsertDto> subUpserts = [];
  int refreshSubCalls = 0;

  static const _defaultAccounts = <AccountDto>[
    AccountDto(
      id: 1,
      bankKey: 'COMBANK',
      name: 'ComBank Savings',
      accountHint: '4821',
      accountType: 'savings',
      balanceMinor: 15000000,
      colorHex: '#2563EB',
      isArchived: false,
    ),
    AccountDto(
      id: 2,
      bankKey: 'HNB',
      name: 'HNB Current',
      accountHint: '9012',
      accountType: 'current',
      balanceMinor: 7500000,
      colorHex: '#059669',
      isArchived: false,
    ),
  ];

  static const _defaultCategories = <CategoryDto>[
    CategoryDto(id: 10, name: 'Groceries', isIncome: false, isSystem: true),
    CategoryDto(id: 11, name: 'Dining', isIncome: false, isSystem: true),
    CategoryDto(id: 20, name: 'Salary', isIncome: true, isSystem: true),
  ];

  static final _defaultTransactions = <LedgerRowDto>[
    LedgerRowDto(
      id: 100,
      accountId: 1,
      accountName: 'ComBank Savings',
      direction: 'expense',
      amountMinor: 345050,
      merchant: 'Keells Super',
      rawMerchant: 'KEELLS COLOMBO 03',
      categoryId: 10,
      categoryName: 'Groceries',
      labels: const [],
      occurredAtMs: DateTime.now()
          .subtract(const Duration(hours: 2))
          .millisecondsSinceEpoch,
      source: 'sms',
      isExcluded: false,
    ),
    LedgerRowDto(
      id: 101,
      accountId: 1,
      accountName: 'ComBank Savings',
      direction: 'transfer',
      amountMinor: 2500000,
      merchant: 'Transfer to HNB',
      categoryId: null,
      categoryName: 'Transfer',
      labels: const [],
      occurredAtMs: DateTime.now()
          .subtract(const Duration(days: 1))
          .millisecondsSinceEpoch,
      source: 'sms',
      transferPairId: 'pair-abc',
      isExcluded: false,
    ),
  ];

  static HomeSummaryDto _defaultSummary({int pendingUnparsed = 0}) =>
      HomeSummaryDto(
        netBalanceMinor: 22500000,
        monthSpentMinor: 4215000,
        monthIncomeMinor: 18500000,
        monthBudgetLimitMinor: 6500000,
        pendingUnparsedCount: pendingUnparsed,
        accounts: _defaultAccounts,
        recentTransactions: _defaultTransactions,
      );

  static final _defaultBudgets = <BudgetProgressDto>[
    BudgetProgressDto(
      budgetId: 1,
      name: 'Monthly Groceries',
      period: 'monthly',
      limitMinor: 5000000,
      spentMinor: 3200000,
      remainingMinor: 1800000,
      paceRatio: 0.9,
      isOver: false,
      categoryIds: Int64List.fromList([10]),
      accountIds: Int64List(0),
      isEnabled: true,
    ),
  ];

  static final _defaultGoals = <GoalProgressDto>[
    GoalProgressDto(
      goalId: 7,
      name: 'Emergency Fund',
      targetMinor: 100000000,
      currentMinor: 45000000,
      percent: 45.0,
      requiredMonthlyMinor: 5000000,
      isCompleted: false,
      targetDateMs: DateTime.now()
          .add(const Duration(days: 330))
          .millisecondsSinceEpoch,
      linkedAccountId: 1,
    ),
  ];

  static final _defaultSubscriptions = <SubscriptionDto>[
    SubscriptionDto(
      id: 31,
      merchantKey: 'netflix',
      displayName: 'Netflix',
      amountMinor: 290000,
      cadence: 'monthly',
      monthlyEquivalentMinor: 290000,
      nextDueAtMs: DateTime.now()
          .add(const Duration(days: 4))
          .millisecondsSinceEpoch,
      status: 'active',
    ),
    SubscriptionDto(
      id: 32,
      merchantKey: 'spotify',
      displayName: 'Spotify',
      amountMinor: 150000,
      cadence: 'monthly',
      monthlyEquivalentMinor: 150000,
      nextDueAtMs: DateTime.now()
          .add(const Duration(days: 10))
          .millisecondsSinceEpoch,
      status: 'candidate',
    ),
  ];

  @override
  Future<bool> hasSmsPermissions() async => true;

  @override
  Future<bool> requestSmsPermissions() async => true;

  @override
  Future<List<RawSmsDto>> readInboxSms({int sinceMs = 0}) async {
    if (throwOnReadInbox) {
      throw Exception('SMS read blocked');
    }
    return inboxMessages;
  }

  @override
  Future<List<RawSmsDto>> peekQueuedSms() async => const [];

  @override
  Future<void> ackQueuedSms(int count) async {}

  @override
  Future<IngestReportDto?> drainQueuedSms() async => null;

  @override
  Future<bool> hasNotificationPermission() async => notificationPermission;

  @override
  Future<bool> requestNotificationPermission() async =>
      requestNotificationResult;

  @override
  Future<void> openNotificationSettings() async {
    openNotificationSettingsCalls++;
  }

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
  Future<bool> saveCsvWithPicker(String filename, String content) async {
    savedCsvCalls.add((filename, content));
    return true;
  }

  @override
  Future<bool> shareCsv(String filename, String content) async {
    if (throwOnShareCsv) {
      throw Exception('Share failed');
    }
    sharedCsvCalls.add((filename, content));
    return true;
  }

  @override
  Future<IngestReportDto> ingestSmsBatch(List<RawSmsDto> batch) async =>
      IngestReportDto(
        parsed: 0,
        queuedUnparsed: 0,
        ignored: 0,
        duplicates: ingestDuplicates,
      );

  @override
  Future<List<UnparsedSmsDto>> listPendingUnparsed() async => const [];

  @override
  Future<void> ignoreUnparsed(int id, {required bool ignoreSender}) async {}

  @override
  Future<AutoGuessDto> autoGuessSms(String sender, String body) =>
      throw UnimplementedError();

  @override
  Future<int> previewTemplateMatches({
    required String sender,
    required String body,
    required String direction,
    required List<SpanAssignmentDto> assignments,
    String? regexOverride,
  }) => throw UnimplementedError();

  @override
  Future<TemplateSaveResultDto> saveTemplateAndBackfill({
    required String name,
    required String senderPattern,
    required String sampleBody,
    required String direction,
    required List<SpanAssignmentDto> assignments,
    String? regexOverride,
  }) => throw UnimplementedError();

  @override
  Future<List<SmsTemplateDto>> listTemplates() async => const [];

  @override
  Future<void> toggleTemplate(int id, {required bool enabled}) async {}

  @override
  Future<void> deleteTemplate(int id) async {}

  @override
  Future<HomeSummaryDto> getHomeSummary(int nowMs) async {
    homeSummaryCalls++;
    return homeSummary;
  }

  @override
  Future<List<AccountDto>> listAccounts({bool includeArchived = false}) async =>
      accounts;

  @override
  Future<int> upsertAccount(AccountUpsertDto input) async => 1;

  @override
  Future<void> mergeAccounts(int sourceId, int targetId) async {}

  @override
  Future<List<LedgerRowDto>> queryTransactions(LedgerFilterDto filter) async {
    queriedFilters.add(filter);
    return transactions.where((tx) {
      if (filter.accountId != null && tx.accountId != filter.accountId) {
        return false;
      }
      if (filter.categoryId != null && tx.categoryId != filter.categoryId) {
        return false;
      }
      if (filter.direction != null && tx.direction != filter.direction) {
        return false;
      }
      if (filter.uncategorizedOnly && tx.categoryId != null) {
        return false;
      }
      if (filter.search != null && filter.search!.isNotEmpty) {
        final q = filter.search!.toLowerCase();
        if (!tx.merchant.toLowerCase().contains(q)) return false;
      }
      return true;
    }).toList();
  }

  @override
  Future<int> upsertManualTransaction(ManualTxInputDto input) async {
    manualTxCalls.add(input);
    return 999;
  }

  @override
  Future<TxUpdateResultDto> updateTransaction(TxUpdateDto input) async {
    updatedTxCalls.add(input);
    return updateTxResult;
  }

  @override
  Future<ApplyRuleResultDto> previewMerchantRuleMatches({
    required int txId,
    required String direction,
    int? categoryId,
    required String merchant,
  }) async {
    previewMerchantRuleCalls++;
    return previewRuleResult;
  }

  @override
  Future<ApplyRuleResultDto> applyRuleToExisting(
    int ruleId, {
    required bool dryRun,
  }) async => const ApplyRuleResultDto(updatedCount: 0);

  @override
  Future<int> reapplyAllRules({required bool dryRun}) async => 0;

  @override
  Future<void> deleteTransaction(int id) async {
    deletedTxIds.add(id);
  }

  @override
  Future<void> unlinkTransfer(String pairId) async {
    unlinkedPairs.add(pairId);
  }

  @override
  Future<String> exportCsv(LedgerFilterDto filter) async {
    exportedFilters.add(filter);
    return csvPayload;
  }

  @override
  Future<List<CategoryDto>> listCategories() async => categories;

  @override
  Future<List<RuleDto>> listRules() async => const [];

  @override
  Future<int> upsertRule(RuleUpsertDto input) async => 1;

  @override
  Future<void> deleteRule(int id) async {}

  @override
  Future<List<SubscriptionDto>> listSubscriptions() async => subscriptions;

  @override
  Future<int> refreshSubscriptions() async {
    refreshSubCalls++;
    return 1;
  }

  @override
  Future<int> upsertSubscription(SubscriptionUpsertDto input) async {
    subUpserts.add(input);
    return 50;
  }

  @override
  Future<void> setSubscriptionStatus(int id, String status) async {
    if (throwOnSetSubStatus) {
      throw Exception('Status update failed');
    }
    statusUpdates.add((id, status));
    subscriptions = [
      for (final s in subscriptions)
        if (s.id == id)
          SubscriptionDto(
            id: s.id,
            merchantKey: s.merchantKey,
            displayName: s.displayName,
            amountMinor: s.amountMinor,
            cadence: s.cadence,
            monthlyEquivalentMinor: s.monthlyEquivalentMinor,
            nextDueAtMs: s.nextDueAtMs,
            accountId: s.accountId,
            categoryId: s.categoryId,
            status: status,
            lastPaidAtMs: s.lastPaidAtMs,
          )
        else
          s,
    ];
  }

  @override
  Future<List<BudgetProgressDto>> listBudgets(int nowMs) async => budgets;

  @override
  Future<int> upsertBudget(BudgetUpsertDto input) async {
    budgetUpserts.add(input);
    return 10;
  }

  @override
  Future<void> deleteBudget(int id) async {
    if (throwOnDeleteBudget) {
      throw Exception('Budget delete failed');
    }
  }

  @override
  Future<List<GoalProgressDto>> listGoals(int nowMs) async => goals;

  @override
  Future<int> upsertGoal(GoalUpsertDto input) async {
    goalUpserts.add(input);
    return 20;
  }

  @override
  Future<void> addGoalContribution({
    required int goalId,
    required int amountMinor,
    String? note,
    required int createdAtMs,
  }) async {
    contributionCalls.add((goalId, amountMinor, note));
  }

  @override
  Future<void> deleteGoal(int id) async {
    if (throwOnDeleteGoal) {
      throw Exception('Goal delete failed');
    }
  }

  @override
  Future<List<SettingEntryDto>> getSettings() async => settings.entries
      .map((e) => SettingEntryDto(key: e.key, valueJson: e.value))
      .toList(growable: false);

  @override
  Future<void> setSetting(String key, String valueJson) async {
    settings[key] = valueJson;
  }
}

Widget _wrap(Widget child, {double textScale = 1.0}) {
  return MaterialApp(
    theme: buildAppTheme(
      brightness: Brightness.dark,
      oled: false,
      accent: AccentSeed.cobalt,
    ),
    builder: (context, appChild) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: appChild!,
    ),
    home: Scaffold(body: child),
  );
}

void main() {
  test('parseLkrMinor parses integer cents cleanly without floats', () {
    expect(parseLkrMinor('3,450.50'), 345050);
    expect(parseLkrMinor('5000'), 500000);
    expect(parseLkrMinor('Rs. 1,234.5'), 123450);
    expect(parseLkrMinor('0.05'), 5);
    expect(parseLkrMinor('0'), 0);
    expect(parseLkrMinor('.75'), 75);
    expect(parseLkrMinor(''), isNull);
    expect(parseLkrMinor('-100'), isNull);
    expect(parseLkrMinor('12.345'), isNull);
    expect(parseLkrMinor('abc'), isNull);
    expect(parseLkrMinor('99999999999999999999'), isNull);
  });

  testWidgets('home_hides_unparsed_banner_when_zero_and_shows_when_nonzero', (
    tester,
  ) async {
    final repo = _CoreFakeRepository(
      homeSummary: _CoreFakeRepository._defaultSummary(pendingUnparsed: 0),
    );
    final state = AppState(repository: repo);
    await state.loadInitial();

    var unparsedTapped = 0;
    await tester.pumpWidget(
      _wrap(
        HomeScreen(appState: state, onOpenUnparsedSms: () => unparsedTapped++),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('bank SMS to review'), findsNothing);
    expect(find.textContaining('summary'), findsNothing);
    expect(homeGreeting(8), 'Good morning');
    expect(homeGreeting(14), 'Good afternoon');
    expect(homeGreeting(20), 'Good evening');
    expect(homeGreeting(9, firstName: 'Heshan Perera'), 'Good morning, Heshan');
    expect(homeGreeting(20, firstName: '   '), 'Good evening');
    expect(find.text(homeGreeting(DateTime.now().hour)), findsOneWidget);

    await state.setUserName('Heshan Perera');
    await tester.pumpAndSettle();
    expect(
      find.text(homeGreeting(DateTime.now().hour, firstName: 'Heshan')),
      findsOneWidget,
    );
    expect(
      find.textContaining('Spent Rs. 42,150.00 of Rs. 65,000.00 budget'),
      findsOneWidget,
    );
    expect(find.byType(AccountBadge), findsNWidgets(2));
    expect(find.byType(TransactionBadge), findsNWidgets(2));

    repo.homeSummary = _CoreFakeRepository._defaultSummary(pendingUnparsed: 2);
    await state.refreshAll();
    await tester.pumpAndSettle();

    final banner = find.textContaining('2 bank SMS to review');
    expect(banner, findsOneWidget);
    await tester.tap(banner);
    expect(unparsedTapped, 1);
  });

  testWidgets('home_tap_balance_toggles_privacy_mask', (tester) async {
    final repo = _CoreFakeRepository();
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(_wrap(HomeScreen(appState: state)));
    await tester.pumpAndSettle();

    expect(find.text('Net total'), findsNothing);
    expect(find.text('Spent'), findsOneWidget);
    expect(find.text('Income'), findsOneWidget);
    expect(find.text('Rs. 42,150.00'), findsOneWidget);
    expect(find.text('Rs. 185,000.00'), findsOneWidget);
    await tester.tap(find.text('Rs. 42,150.00'));
    await tester.pumpAndSettle();

    expect(state.balanceMasked, isTrue);
    expect(find.text('Rs. 42,150.00'), findsNothing);
    expect(find.text('Rs. 185,000.00'), findsNothing);
    expect(find.text('Rs. •••••'), findsWidgets);

    await tester.tap(find.text('Rs. •••••').first);
    await tester.pumpAndSettle();
    expect(state.balanceMasked, isFalse);
    expect(find.text('Rs. 42,150.00'), findsOneWidget);
    expect(find.text('Rs. 185,000.00'), findsOneWidget);
  });

  testWidgets('txns_filter_and_export_csv_invokes_platform_saver', (
    tester,
  ) async {
    final repo = _CoreFakeRepository();
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(_wrap(TxnsScreen(appState: state)));
    await tester.pumpAndSettle();

    expect(find.text('Keells Super'), findsOneWidget);
    expect(find.text('Transfer to HNB'), findsOneWidget);
    expect(find.byType(TransactionBadge), findsNWidgets(2));

    await tester.tap(find.widgetWithText(ChoiceChip, 'Spent'));
    await tester.pumpAndSettle();

    expect(find.text('Keells Super'), findsOneWidget);
    expect(find.text('Transfer to HNB'), findsNothing);
    expect(repo.queriedFilters.last.direction, 'expense');

    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();

    expect(repo.exportedFilters.length, 1);
    expect(repo.exportedFilters.single.direction, 'expense');
    expect(repo.savedCsvCalls.length, 1);
    expect(repo.savedCsvCalls.single.$2, repo.csvPayload);
    expect(repo.savedCsvCalls.single.$1, endsWith('.csv'));
  });

  testWidgets(
    'tx_editor_creates_manual_tx_and_recategorizes_with_merchant_rule',
    (tester) async {
      final repo = _CoreFakeRepository();
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => Column(
              children: [
                ElevatedButton(
                  onPressed: () => TxEditorSheet.show(context, appState: state),
                  child: const Text('Open Create'),
                ),
                ElevatedButton(
                  onPressed: () => TxEditorSheet.show(
                    context,
                    appState: state,
                    existing: repo.transactions.first,
                  ),
                  child: const Text('Open Edit'),
                ),
              ],
            ),
          ),
        ),
      );

      // Create manual transaction
      await tester.tap(find.text('Open Create'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const Key('tx_amount_field')),
        '3,450.50',
      );
      await tester.enterText(
        find.byKey(const Key('tx_merchant_field')),
        'Cargills Food City',
      );
      await tester.tap(find.byKey(const Key('tx_save_button')));
      await tester.pumpAndSettle();

      expect(repo.manualTxCalls.length, 1);
      expect(repo.manualTxCalls.single.direction, 'expense');
      expect(repo.manualTxCalls.single.amountMinor, 345050);
      expect(repo.manualTxCalls.single.merchant, 'Cargills Food City');
      expect(repo.manualTxCalls.single.accountId, 1);

      // Edit existing transaction and save merchant rule
      await tester.tap(find.text('Open Edit'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.textContaining('Always sort'));
      await tester.tap(find.textContaining('Always sort'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('tx_save_button')));
      await tester.tap(find.byKey(const Key('tx_save_button')));
      await tester.pumpAndSettle();

      expect(repo.updatedTxCalls.length, 1);
      expect(repo.updatedTxCalls.single.id, 100);
      expect(repo.updatedTxCalls.single.saveMerchantRule, isTrue);
      expect(repo.updatedTxCalls.single.categoryId, 10);
    },
  );

  testWidgets(
    'plan_switches_between_budgets_goals_and_subscriptions_with_candidates',
    (tester) async {
      final repo = _CoreFakeRepository();
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(_wrap(PlanScreen(appState: state)));
      await tester.pumpAndSettle();

      // Default tab: Budgets
      expect(find.text('Monthly Groceries'), findsOneWidget);

      // Switch to Goals and add contribution
      await tester.tap(find.text('Goals'));
      await tester.pumpAndSettle();
      expect(find.text('Emergency Fund'), findsOneWidget);
      expect(find.byType(GoalBadge), findsOneWidget);

      await tester.tap(find.text('Add money'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('goal_contrib_amount')),
        '5,000.00',
      );
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect(repo.contributionCalls.length, 1);
      expect(repo.contributionCalls.single.$1, 7);
      expect(repo.contributionCalls.single.$2, 500000);

      // Switch to Subscriptions and track candidate
      await tester.tap(find.text('Subscriptions'));
      await tester.pumpAndSettle();
      expect(find.text('Found automatically'), findsOneWidget);
      expect(find.text('Spotify'), findsOneWidget);
      expect(find.text('Netflix'), findsOneWidget);
      expect(find.byType(SubscriptionBadge), findsNWidgets(2));
      expect(find.textContaining('Renews in 4 days'), findsOneWidget);

      await tester.tap(find.text('Track'));
      await tester.pumpAndSettle();

      expect(repo.statusUpdates, [(32, 'active')]);
    },
  );

  testWidgets(
    'goal_and_subscription_editors_handle_overdue_date_and_archived_account',
    (tester) async {
      final repo = _CoreFakeRepository(
        accounts: const [
          AccountDto(
            id: 1,
            bankKey: 'COMBANK',
            name: 'ComBank Savings',
            accountType: 'savings',
            balanceMinor: 15000000,
            isArchived: false,
          ),
          AccountDto(
            id: 99,
            bankKey: 'HNB',
            name: 'Old Closed Savings',
            accountType: 'savings',
            balanceMinor: 0,
            isArchived: true,
          ),
        ],
        goals: [
          GoalProgressDto(
            goalId: 8,
            name: 'Laptop',
            targetMinor: 20000000,
            currentMinor: 5000000,
            percent: 25.0,
            isCompleted: false,
            targetDateMs: DateTime(2020, 5, 10).millisecondsSinceEpoch,
            linkedAccountId: 99,
          ),
        ],
        subscriptions: const [
          SubscriptionDto(
            id: 41,
            merchantKey: 'cloud',
            displayName: 'Cloud Storage',
            amountMinor: 90000,
            cadence: 'monthly',
            monthlyEquivalentMinor: 90000,
            accountId: 99,
            categoryId: 999,
            status: 'active',
          ),
        ],
      );
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(_wrap(PlanScreen(appState: state)));
      await tester.pumpAndSettle();

      // Overdue goal with archived linked account opens and opens DatePicker cleanly.
      await tester.tap(find.text('Goals'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit goal'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Old Closed Savings'), findsOneWidget);

      await tester.ensureVisible(find.textContaining('10 May 2020'));
      await tester.tap(find.textContaining('10 May 2020'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(DatePickerDialog), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('Edit goal'))).pop();
      await tester.pumpAndSettle();

      // Subscription with archived account and missing category opens cleanly.
      await tester.tap(find.text('Subscriptions'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Edit subscription'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Old Closed Savings'), findsOneWidget);
      expect(find.text('Category #999'), findsOneWidget);
    },
  );

  testWidgets(
    'tx_editor_guards_linked_transfer_and_allows_fixing_unlinked_transfer',
    (tester) async {
      const linked = LedgerRowDto(
        id: 201,
        accountId: 1,
        accountName: 'ComBank Savings',
        direction: 'transfer',
        amountMinor: 500000,
        merchant: 'Linked Transfer',
        categoryName: 'Transfer',
        labels: [],
        occurredAtMs: 1743465600000,
        source: 'sms',
        transferPairId: 'trf_201_202',
        isExcluded: false,
      );
      final unlinked = LedgerRowDto(
        id: 202,
        accountId: 1,
        accountName: 'ComBank Savings',
        direction: 'transfer',
        amountMinor: 500000,
        merchant: 'Unlinked Transfer',
        categoryName: 'Transfer',
        labels: const [],
        occurredAtMs: DateTime.now().millisecondsSinceEpoch,
        source: 'sms',
        transferPairId: null,
        isExcluded: false,
      );
      final repo = _CoreFakeRepository(transactions: [linked, unlinked]);
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => Column(
              children: [
                ElevatedButton(
                  onPressed: () => TxEditorSheet.show(
                    context,
                    appState: state,
                    existing: linked,
                  ),
                  child: const Text('Open Linked'),
                ),
                ElevatedButton(
                  onPressed: () => TxEditorSheet.show(
                    context,
                    appState: state,
                    existing: unlinked,
                  ),
                  child: const Text('Open Unlinked'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Linked'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(SegmentedButton<String>), findsNothing);
      expect(find.textContaining('Unlink the pair'), findsOneWidget);
      Navigator.of(tester.element(find.text('Edit transaction'))).pop();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Unlinked'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final seg = tester.widget<SegmentedButton<String>>(
        find.byType(SegmentedButton<String>),
      );
      expect(seg.selected, {'expense'});
    },
  );

  testWidgets(
    'plan_views_refresh_silently_when_app_state_home_summary_changes',
    (tester) async {
      final repo = _CoreFakeRepository();
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(_wrap(PlanScreen(appState: state)));
      await tester.pumpAndSettle();
      expect(find.text('Monthly Groceries'), findsOneWidget);

      repo.budgets = [
        BudgetProgressDto(
          budgetId: 2,
          name: 'Dining Cap',
          period: 'monthly',
          limitMinor: 3000000,
          spentMinor: 500000,
          remainingMinor: 2500000,
          paceRatio: 0.4,
          isOver: false,
          categoryIds: Int64List(0),
          accountIds: Int64List(0),
          isEnabled: true,
        ),
      ];
      repo.goals = [
        const GoalProgressDto(
          goalId: 9,
          name: 'Travel Fund',
          targetMinor: 50000000,
          currentMinor: 10000000,
          percent: 20.0,
          isCompleted: false,
        ),
      ];
      repo.subscriptions = [
        const SubscriptionDto(
          id: 42,
          merchantKey: 'icloud',
          displayName: 'iCloud+',
          amountMinor: 90000,
          cadence: 'monthly',
          monthlyEquivalentMinor: 90000,
          status: 'active',
        ),
      ];

      repo.homeSummary = _CoreFakeRepository._defaultSummary(
        pendingUnparsed: 1,
      );
      await state.refreshAll();
      await tester.pumpAndSettle();

      expect(find.text('Dining Cap'), findsOneWidget);
      await tester.tap(find.text('Goals'));
      await tester.pumpAndSettle();
      expect(find.text('Travel Fund'), findsOneWidget);
      await tester.tap(find.text('Subscriptions'));
      await tester.pumpAndSettle();
      expect(find.text('iCloud+'), findsOneWidget);
    },
  );

  testWidgets('home_pull_to_refresh_falls_back_on_error_and_duplicates', (
    tester,
  ) async {
    final repo = _CoreFakeRepository();
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(_wrap(HomeScreen(appState: state)));
    await tester.pumpAndSettle();

    final callsAfterLoad = repo.homeSummaryCalls;

    // Failure in readInboxSms -> scanInboxAndIngest returns null -> refreshAll runs.
    repo.throwOnReadInbox = true;
    await tester.fling(find.text('Spent'), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(repo.homeSummaryCalls, callsAfterLoad + 1);

    // Duplicates-only ingest -> refreshAll still runs.
    repo.throwOnReadInbox = false;
    repo.inboxMessages = const [
      RawSmsDto(sender: 'COMBANK', body: 'Debited Rs. 500.00', receivedAtMs: 1),
    ];
    repo.ingestDuplicates = 1;
    await tester.fling(find.text('Spent'), const Offset(0, 300), 1000);
    await tester.pumpAndSettle();
    expect(repo.homeSummaryCalls, callsAfterLoad + 2);
  });

  testWidgets('plan_and_share_errors_surface_snackbars', (tester) async {
    final repo = _CoreFakeRepository()
      ..throwOnDeleteBudget = true
      ..throwOnDeleteGoal = true
      ..throwOnSetSubStatus = true
      ..throwOnShareCsv = true;
    final state = AppState(repository: repo);
    await state.loadInitial();

    await tester.pumpWidget(_wrap(PlanScreen(appState: state)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Delete budget'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not delete budget'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(PlanScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Goals'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete goal'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not delete goal'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(PlanScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Subscriptions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Track'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not update subscription'),
      findsOneWidget,
    );
    ScaffoldMessenger.of(tester.element(find.byType(PlanScreen)))
        .clearSnackBars();
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      _wrap(TxnsScreen(key: UniqueKey(), appState: state)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Export'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CSV share failed'), findsOneWidget);
  });

  testWidgets(
    'tx_editor_handles_missing_category_id_without_dropdown_assertion',
    (tester) async {
      const missingCatTx = LedgerRowDto(
        id: 301,
        accountId: 1,
        accountName: 'ComBank Savings',
        direction: 'expense',
        amountMinor: 125000,
        merchant: 'Old Merchant',
        categoryId: 999,
        categoryName: 'Legacy Category',
        labels: [],
        occurredAtMs: 1743465600000,
        source: 'sms',
        isExcluded: false,
      );
      final repo = _CoreFakeRepository(transactions: [missingCatTx]);
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => TxEditorSheet.show(
                context,
                appState: state,
                existing: missingCatTx,
              ),
              child: const Text('Open Missing Cat'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Missing Cat'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Legacy Category'), findsOneWidget);
    },
  );

  testWidgets(
    'home_and_activity_render_without_overflow_on_narrow_screen_and_large_text',
    (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const longAccounts = <AccountDto>[
        AccountDto(
          id: 1,
          bankKey: 'COMBANK',
          name: 'Commercial Bank Primary Savings Account',
          accountHint: '4821',
          accountType: 'savings',
          balanceMinor: 1250000000,
          colorHex: '#2563EB',
          isArchived: false,
        ),
        AccountDto(
          id: 2,
          bankKey: 'CASH',
          name: 'Cash',
          accountType: 'cash',
          balanceMinor: 15000000,
          isArchived: false,
        ),
      ];
      final longTxns = <LedgerRowDto>[
        LedgerRowDto(
          id: 500,
          accountId: 1,
          accountName: 'Commercial Bank Primary Savings Account',
          direction: 'expense',
          amountMinor: 125000050,
          merchant: 'Very Long Colombo Supermarket & Cafe Branch 03',
          categoryId: 10,
          categoryName: 'Groceries',
          labels: const [],
          occurredAtMs: DateTime.now()
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch,
          source: 'sms',
          isExcluded: false,
        ),
        LedgerRowDto(
          id: 501,
          accountId: 2,
          accountName: 'Cash',
          direction: 'expense',
          amountMinor: 15000000,
          merchant: 'KFC',
          categoryId: 11,
          categoryName: 'Dining',
          labels: const [],
          occurredAtMs: DateTime.now()
              .subtract(const Duration(hours: 2))
              .millisecondsSinceEpoch,
          source: 'sms',
          isExcluded: false,
        ),
      ];
      final repo = _CoreFakeRepository(
        accounts: longAccounts,
        transactions: longTxns,
        homeSummary: HomeSummaryDto(
          netBalanceMinor: 1265000000,
          monthSpentMinor: 140000050,
          monthIncomeMinor: 185000000,
          monthBudgetLimitMinor: 200000000,
          pendingUnparsedCount: 2,
          accounts: longAccounts,
          recentTransactions: longTxns,
        ),
      );
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(
        _wrap(HomeScreen(appState: state), textScale: 1.3),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        _wrap(TxnsScreen(appState: state), textScale: 1.3),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        _wrap(PlanScreen(appState: state), textScale: 1.3),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Goals'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Subscriptions'));
      await tester.pumpAndSettle();
    },
  );

  test('formatAccountTitle strips embedded masked digits cleanly', () {
    const ntb = AccountDto(
      id: 99,
      bankKey: 'NTB',
      name: 'Nations Trust ••123456******1234',
      accountHint: '123456******1234',
      accountType: 'savings',
      balanceMinor: 1234573,
      colorHex: '#7D66F0',
      isArchived: false,
    );
    expect(formatAccountTitle(ntb), 'Nations Trust');
    expect(formatAccountSubtitle(ntb), 'Savings · ••1234');
    expect(formatAccountCompact(ntb), 'NTB ••1234');
    expect(formatSenderPattern('ComBank_Q+|ComBank Q+'), 'ComBank Q+');
  });

  group('AppState notification preferences and resume flow', () {
    test('defaults notificationsEnabled and effectiveNotificationsEnabled to false', () async {
      final repo = _CoreFakeRepository()..notificationPermission = true;
      final state = AppState(repository: repo);
      await state.loadInitial();

      expect(state.notificationsEnabled, isFalse);
      expect(state.hasNotificationPermission, isTrue);
      expect(state.effectiveNotificationsEnabled, isFalse);
    });

    test('effectiveNotificationsEnabled is false when OS permission is revoked', () async {
      final repo = _CoreFakeRepository()
        ..notificationPermission = false
        ..settings['notifications_enabled'] = 'true';
      final state = AppState(repository: repo);
      await state.loadInitial();

      expect(state.notificationsEnabled, isTrue);
      expect(state.hasNotificationPermission, isFalse);
      expect(state.effectiveNotificationsEnabled, isFalse);
    });

    test('enableNotificationsFromSettings opens settings and flips ON on resume when granted', () async {
      final repo = _CoreFakeRepository()
        ..notificationPermission = false
        ..requestNotificationResult = false;
      final state = AppState(repository: repo);
      await state.loadInitial();

      final enabled = await state.enableNotificationsFromSettings();
      expect(enabled, isFalse);
      expect(repo.openNotificationSettingsCalls, 1);
      expect(state.notificationsEnabled, isFalse);

      // Simulate Android pause entering system settings, then return with permission granted.
      state.handleAppPaused();
      repo.notificationPermission = true;
      await state.handleAppResumed();

      expect(state.hasNotificationPermission, isTrue);
      expect(state.notificationsEnabled, isTrue);
      expect(state.effectiveNotificationsEnabled, isTrue);
      expect(repo.settings['notifications_enabled'], 'true');
    });

    test('enableNotificationsFromSettings ignores premature resume before settings pause', () async {
      final repo = _CoreFakeRepository()
        ..notificationPermission = false
        ..requestNotificationResult = false
        ..settings['notifications_enabled'] = 'true';
      final state = AppState(repository: repo);
      await state.loadInitial();

      await state.enableNotificationsFromSettings();
      // Denial branch must persist false so SQLite matches in-memory state.
      expect(repo.settings['notifications_enabled'], 'false');

      // Premature resume from permission dialog dismissal before settings opens.
      await state.handleAppResumed();
      // Real pause into system settings, then return with permission granted.
      state.handleAppPaused();
      repo.notificationPermission = true;
      await state.handleAppResumed();

      expect(state.notificationsEnabled, isTrue);
      expect(repo.settings['notifications_enabled'], 'true');
    });

    test('handleAppResumed clears pending enable flag if permission stays denied', () async {
      final repo = _CoreFakeRepository()
        ..notificationPermission = false
        ..requestNotificationResult = false;
      final state = AppState(repository: repo);
      await state.loadInitial();

      await state.enableNotificationsFromSettings();
      expect(repo.openNotificationSettingsCalls, 1);

      // First resume after real settings pause: still denied -> flag cleared, stays false.
      state.handleAppPaused();
      await state.handleAppResumed();
      expect(state.notificationsEnabled, isFalse);

      // Later resume after user independently grants OS permission -> must NOT auto-enable.
      state.handleAppPaused();
      repo.notificationPermission = true;
      await state.handleAppResumed();
      expect(state.hasNotificationPermission, isTrue);
      expect(state.notificationsEnabled, isFalse);
    });

    test('completeOnboarding triggers queued SMS drain', () async {
      var peekCalls = 0;
      final drainingRepo = _TrackingDrainRepository(
        onPeek: () {
          peekCalls++;
          return const [];
        },
      );
      final state = AppState(repository: drainingRepo);
      await state.loadInitial();
      await state.completeOnboarding();
      await Future<void>.delayed(Duration.zero);

      expect(state.onboardingDone, isTrue);
      expect(peekCalls, 1);
    });
  });

  testWidgets(
    'tx_editor_shows_single_uncategorized_option_and_disables_always_sort',
    (tester) async {
      final repo = _CoreFakeRepository(
        categories: const [
          CategoryDto(
            id: 1,
            name: 'Groceries',
            isIncome: false,
            isSystem: true,
          ),
          CategoryDto(
            id: 99,
            name: 'Uncategorized',
            isIncome: false,
            isSystem: true,
          ),
        ],
      );
      final state = AppState(repository: repo);
      await state.loadInitial();

      final tx = LedgerRowDto(
        id: 10,
        accountId: 1,
        accountName: 'COMBANK',
        direction: 'expense',
        amountMinor: 150000,
        merchant: 'Keells',
        categoryId: 1,
        categoryName: 'Groceries',
        labels: const [],
        occurredAtMs: DateTime(2026, 12, 1).millisecondsSinceEpoch,
        source: 'sms',
        isExcluded: false,
      );

      await tester.pumpWidget(_wrap(TxEditorSheet(appState: state, existing: tx)));
      await tester.pumpAndSettle();

      // Open category picker.
      await tester.tap(find.text('Groceries'));
      await tester.pumpAndSettle();

      // Only one "Uncategorized" option should exist.
      expect(find.text('Uncategorized'), findsOneWidget);

      await tester.tap(find.text('Uncategorized'));
      await tester.pumpAndSettle();

      final alwaysSort = find.widgetWithText(
        SwitchListTile,
        'Always sort "Keells"',
      );
      await tester.ensureVisible(alwaysSort);
      expect(tester.widget<SwitchListTile>(alwaysSort).onChanged, isNull);
    },
  );

  testWidgets(
    'tx_editor_previews_and_confirms_bulk_update_and_surfaces_blocking_rule',
    (tester) async {
      final repo = _CoreFakeRepository()
        ..previewRuleResult = const ApplyRuleResultDto(updatedCount: 5)
        ..updateTxResult = const TxUpdateResultDto(updatedCount: 5);
      final state = AppState(repository: repo);
      await state.loadInitial();

      final tx = repo.transactions.first;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) => FilledButton(
              onPressed: () => TxEditorSheet.show(
                ctx,
                appState: state,
                existing: tx,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final alwaysSort = find.widgetWithText(
        SwitchListTile,
        'Always sort "${tx.merchant}"',
      );
      await tester.ensureVisible(alwaysSort);
      await tester.tap(alwaysSort);
      await tester.pumpAndSettle();

      // Save -> preview dialog mentions 5 matching transactions; Cancel aborts.
      await tester.tap(find.byKey(const Key('tx_save_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('5'), findsWidgets);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.updatedTxCalls, isEmpty);

      // Save again -> confirm applies update and shows SnackBar count.
      await tester.tap(find.byKey(const Key('tx_save_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save & update'));
      await tester.pumpAndSettle();
      expect(repo.updatedTxCalls.length, 1);
      expect(find.textContaining('updated 5 other transaction'), findsOneWidget);

      ScaffoldMessenger.of(tester.element(find.text('Open'))).clearSnackBars();
      await tester.pumpAndSettle();

      // Blocked by higher-priority rule -> SnackBar names blocking rule.
      repo.updateTxResult = const TxUpdateResultDto(
        updatedCount: 0,
        blockedByRuleName: 'High prio Keells',
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(alwaysSort);
      await tester.tap(alwaysSort);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tx_save_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save & update'));
      await tester.pumpAndSettle();
      expect(find.textContaining('High prio Keells'), findsOneWidget);
    },
  );

  testWidgets(
    'subscriptions_view_refreshes_app_state_on_track_dismiss_and_refresh',
    (tester) async {
      final repo = _CoreFakeRepository();
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(_wrap(PlanScreen(appState: state)));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Subscriptions'));
      await tester.pumpAndSettle();

      var baseline = repo.homeSummaryCalls;
      await tester.tap(find.byTooltip('Refresh detection'));
      await tester.pumpAndSettle();
      expect(repo.homeSummaryCalls, baseline + 1);

      baseline = repo.homeSummaryCalls;
      await tester.tap(find.text('Track'));
      await tester.pumpAndSettle();
      expect(repo.homeSummaryCalls, baseline + 1);

      // Add a fresh candidate and dismiss it.
      repo.subscriptions = [
        ...repo.subscriptions,
        const SubscriptionDto(
          id: 99,
          merchantKey: 'canva',
          displayName: 'Canva',
          amountMinor: 200000,
          cadence: 'monthly',
          monthlyEquivalentMinor: 200000,
          status: 'candidate',
        ),
      ];
      repo.homeSummary = _CoreFakeRepository._defaultSummary(pendingUnparsed: 1);
      await state.refreshAll();
      await tester.pumpAndSettle();
      baseline = repo.homeSummaryCalls;
      await tester.tap(find.text('Dismiss'));
      await tester.pumpAndSettle();
      expect(repo.homeSummaryCalls, baseline + 1);
    },
  );
}

class _TrackingDrainRepository extends _CoreFakeRepository {
  _TrackingDrainRepository({required this.onPeek});
  final List<RawSmsDto> Function() onPeek;

  @override
  Future<List<RawSmsDto>> peekQueuedSms() async => onPeek();
}
