import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyyyy/features/onboarding/onboarding_screen.dart';
import 'package:moneyyyy/features/rules/rules_screen.dart';
import 'package:moneyyyy/src/rust/api.dart';
import 'package:moneyyyy/state/app_state.dart';
import 'package:moneyyyy/theme/app_theme.dart';

class _NotifFakeRepository implements MoneyRepository {
  _NotifFakeRepository({
    this.hasPermission = false,
    this.requestResult = false,
    Map<String, String>? initialSettings,
  }) : settings = Map<String, String>.from(initialSettings ?? const {});

  bool hasPermission;
  bool requestResult;
  int requestCalls = 0;
  int openSettingsCalls = 0;
  final Map<String, String> settings;

  @override
  Future<bool> hasNotificationPermission() async => hasPermission;

  @override
  Future<bool> requestNotificationPermission() async {
    requestCalls++;
    return requestResult;
  }

  @override
  Future<void> openNotificationSettings() async {
    openSettingsCalls++;
  }

  @override
  Future<List<SettingEntryDto>> getSettings() async => settings.entries
      .map((e) => SettingEntryDto(key: e.key, valueJson: e.value))
      .toList(growable: false);

  @override
  Future<void> setSetting(String key, String valueJson) async {
    settings[key] = valueJson;
  }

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
  }) async => 0;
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
  Future<HomeSummaryDto> getHomeSummary(int nowMs) async =>
      const HomeSummaryDto(
        netBalanceMinor: 0,
        monthSpentMinor: 0,
        monthIncomeMinor: 0,
        pendingUnparsedCount: 0,
        accounts: [],
        recentTransactions: [],
      );
  @override
  Future<List<AccountDto>> listAccounts({bool includeArchived = false}) async =>
      const [];
  @override
  Future<int> upsertAccount(AccountUpsertDto input) async => 1;
  @override
  Future<void> mergeAccounts(int sourceId, int targetId) async {}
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
  }) async => const ApplyRuleResultDto(updatedCount: 0);
  @override
  Future<int> reapplyAllRules({required bool dryRun}) async => 0;
  @override
  Future<void> deleteTransaction(int id) async {}
  @override
  Future<void> unlinkTransfer(String pairId) async {}
  @override
  Future<String> exportCsv(LedgerFilterDto filter) async => '';
  @override
  Future<List<CategoryDto>> listCategories() async => const [];
  @override
  Future<List<RuleDto>> listRules() async => const [];
  @override
  Future<int> upsertRule(RuleUpsertDto input) async => 1;
  @override
  Future<void> deleteRule(int id) async {}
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
}

Widget _wrap(Widget child) => MaterialApp(
  theme: buildAppTheme(
    brightness: Brightness.light,
    oled: false,
    accent: AccentSeed.cobalt,
  ),
  home: Scaffold(body: child),
);

void main() {
  testWidgets(
    'OnboardingScreen defaults Transaction alerts OFF and requests permission on toggle',
    (tester) async {
      final repo = _NotifFakeRepository(requestResult: true);
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(_wrap(OnboardingScreen(appState: state)));
      await tester.pumpAndSettle();

      final toggle = find.widgetWithText(SwitchListTile, 'Transaction alerts');
      await tester.scrollUntilVisible(
        toggle,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      expect(toggle, findsOneWidget);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(repo.requestCalls, 1);
      expect(state.notificationsEnabled, isTrue);
      expect(repo.settings['notifications_enabled'], 'true');
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    },
  );

  testWidgets(
    'OnboardingScreen keeps alerts OFF when declined or skipped',
    (tester) async {
      final repo = _NotifFakeRepository(requestResult: false);
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(_wrap(OnboardingScreen(appState: state)));
      await tester.pumpAndSettle();

      final toggle = find.widgetWithText(SwitchListTile, 'Transaction alerts');
      await tester.scrollUntilVisible(
        toggle,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(repo.requestCalls, 1);
      expect(state.notificationsEnabled, isFalse);
      expect(repo.settings['notifications_enabled'], 'false');

      final startBtn = find.widgetWithText(FilledButton, 'Get started');
      await tester.scrollUntilVisible(
        startBtn,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(startBtn);
      await tester.pumpAndSettle();

      expect(repo.settings['onboarding_done'], 'true');
      expect(repo.settings['notifications_enabled'], 'false');
    },
  );

  testWidgets(
    'RulesScreen shows effective state and redirects to settings on denial',
    (tester) async {
      final repo = _NotifFakeRepository(
        hasPermission: false,
        requestResult: false,
        initialSettings: {'notifications_enabled': 'true'},
      );
      final state = AppState(repository: repo);
      await state.loadInitial();

      await tester.pumpWidget(_wrap(RulesScreen(appState: state)));
      await tester.pumpAndSettle();

      final toggle = find.widgetWithText(SwitchListTile, 'Transaction alerts');
      expect(toggle, findsOneWidget);
      // Effective state is false when OS permission is false, even if setting is true.
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

      await tester.scrollUntilVisible(toggle, 120);
      await tester.tap(toggle);
      await tester.pumpAndSettle();

      expect(repo.openSettingsCalls, 1);
      expect(state.effectiveNotificationsEnabled, isFalse);
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);

      // Simulate returning from system settings with permission granted.
      state.handleAppPaused();
      repo.hasPermission = true;
      await state.handleAppResumed();
      await tester.pumpAndSettle();

      expect(state.effectiveNotificationsEnabled, isTrue);
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

      // Toggling OFF persists false.
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(state.notificationsEnabled, isFalse);
      expect(repo.settings['notifications_enabled'], 'false');
    },
  );
}
