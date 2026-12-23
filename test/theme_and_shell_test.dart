import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyyyy/features/onboarding/onboarding_screen.dart';
import 'package:moneyyyy/features/shell/home_shell.dart';
import 'package:moneyyyy/main.dart';
import 'package:moneyyyy/src/rust/api.dart';
import 'package:moneyyyy/state/app_state.dart';
import 'package:moneyyyy/theme/app_theme.dart';
import 'package:moneyyyy/theme/money_text.dart';

class FakeMoneyRepository implements MoneyRepository {
  FakeMoneyRepository({
    Map<String, String>? initialSettings,
    this.smsPermission = true,
    this.inboxMessages = const [],
    this.queuedMessages = const [],
    HomeSummaryDto? homeSummary,
  })  : settings = Map<String, String>.from(initialSettings ?? const {}),
        _homeSummary = homeSummary ??
            const HomeSummaryDto(
              netBalanceMinor: 2500000,
              monthSpentMinor: 450000,
              monthIncomeMinor: 18500000,
              monthBudgetLimitMinor: 1000000,
              pendingUnparsedCount: 2,
              accounts: [],
              recentTransactions: [],
            );

  final Map<String, String> settings;
  bool smsPermission;
  List<RawSmsDto> inboxMessages;
  List<RawSmsDto> queuedMessages;
  final List<List<RawSmsDto>> ingestedBatches = [];
  int requestPermissionCalls = 0;
  int? lastReadSinceMs;
  final HomeSummaryDto _homeSummary;

  @override
  Future<bool> hasSmsPermissions() async => smsPermission;

  @override
  Future<bool> requestSmsPermissions() async {
    requestPermissionCalls++;
    return smsPermission;
  }

  @override
  Future<List<RawSmsDto>> readInboxSms({int sinceMs = 0}) async {
    lastReadSinceMs = sinceMs;
    return inboxMessages;
  }

  @override
  Future<List<RawSmsDto>> drainQueuedSms() async {
    final drained = List<RawSmsDto>.from(queuedMessages);
    queuedMessages = const [];
    return drained;
  }

  @override
  Future<bool> saveCsvWithPicker(String filename, String content) async => true;

  @override
  Future<bool> shareCsv(String filename, String content) async => true;

  @override
  Future<IngestReportDto> ingestSmsBatch(List<RawSmsDto> batch) async {
    ingestedBatches.add(List<RawSmsDto>.from(batch));
    return IngestReportDto(
      parsed: batch.length,
      queuedUnparsed: 0,
      ignored: 0,
      duplicates: 0,
    );
  }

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
  }) =>
      throw UnimplementedError();

  @override
  Future<TemplateSaveResultDto> saveTemplateAndBackfill({
    required String name,
    required String senderPattern,
    required String sampleBody,
    required String direction,
    required List<SpanAssignmentDto> assignments,
    String? regexOverride,
  }) =>
      throw UnimplementedError();

  @override
  Future<List<SmsTemplateDto>> listTemplates() async => const [];

  @override
  Future<void> toggleTemplate(int id, {required bool enabled}) async {}

  @override
  Future<void> deleteTemplate(int id) async {}

  @override
  Future<HomeSummaryDto> getHomeSummary(int nowMs) async => _homeSummary;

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
  Future<void> updateTransaction(TxUpdateDto input) async {}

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

  @override
  Future<List<SettingEntryDto>> getSettings() async => settings.entries
      .map((e) => SettingEntryDto(key: e.key, valueJson: e.value))
      .toList(growable: false);

  @override
  Future<void> setSetting(String key, String valueJson) async {
    settings[key] = valueJson;
  }
}

void main() {
  group('buildAppTheme', () {
    test('uses exact Editorial M3 surface colors for Light, Dark, and OLED', () {
      final light = buildAppTheme(
        brightness: Brightness.light,
        oled: false,
        accent: AccentSeed.cobalt,
      );
      final dark = buildAppTheme(
        brightness: Brightness.dark,
        oled: false,
        accent: AccentSeed.cobalt,
      );
      final oled = buildAppTheme(
        brightness: Brightness.dark,
        oled: true,
        accent: AccentSeed.cobalt,
      );

      expect(light.scaffoldBackgroundColor, const Color(0xFFFAFAF8));
      expect(light.colorScheme.surface, const Color(0xFFFFFFFF));
      expect(light.dividerTheme.color, const Color(0xFFE4E4E7));

      expect(dark.scaffoldBackgroundColor, const Color(0xFF121316));
      expect(dark.colorScheme.surface, const Color(0xFF1A1C21));
      expect(dark.dividerTheme.color, const Color(0xFF282B33));

      expect(oled.scaffoldBackgroundColor, const Color(0xFF0A0A0B));
      expect(oled.colorScheme.surface, const Color(0xFF121215));
      expect(oled.dividerTheme.color, const Color(0xFF1E1E24));

      expect(light.useMaterial3, isTrue);
      expect(light.textTheme.bodyMedium?.fontFamily, 'GoogleSans');
      expect(dark.textTheme.bodyMedium?.fontFamily, 'GoogleSans');
      expect(oled.textTheme.bodyMedium?.fontFamily, 'GoogleSans');
    });

    test('all 5 accent seeds produce distinct primary colors', () {
      final primaries = AccentSeed.values
          .map(
            (seed) => buildAppTheme(
              brightness: Brightness.dark,
              oled: false,
              accent: seed,
            ).colorScheme.primary,
          )
          .toSet();

      expect(AccentSeed.values.length, 5);
      expect(primaries.length, 5);
    });
  });

  group('formatLkr and MoneyText', () {
    test('formats integer minor units accurately without floats', () {
      expect(formatLkr(345005), 'Rs. 3,450.05');
      expect(formatLkr(0), 'Rs. 0.00');
      expect(formatLkr(5), 'Rs. 0.05');
      expect(formatLkr(-120000, signed: true), '-Rs. 1,200.00');
      expect(formatLkr(-120000), '-Rs. 1,200.00');
      expect(formatLkr(18500000, signed: true), '+Rs. 185,000.00');
      expect(formatLkr(0, signed: true), 'Rs. 0.00');
      expect(formatLkr(500000, masked: true), 'Rs. •••••');
    });

    testWidgets('MoneyText applies GoogleSans and tabularFigures', (
      WidgetTester tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.light,
            oled: false,
            accent: AccentSeed.cobalt,
          ),
          home: const Scaffold(
            body: MoneyText(345005),
          ),
        ),
      );

      final text = tester.widget<Text>(find.text('Rs. 3,450.05'));
      expect(text.style?.fontFamily, 'GoogleSans');
      expect(
        text.style?.fontFeatures,
        contains(const FontFeature.tabularFigures()),
      );
    });
  });

  group('AppState', () {
    test('loads and persists theme settings and onboarding completion', () async {
      final repo = FakeMoneyRepository(
        initialSettings: {
          'theme_mode': '"oled"',
          'accent_seed': '"emerald"',
          'use_dynamic_color': 'true',
          'onboarding_done': 'false',
        },
      );
      final state = AppState(repository: repo);
      await state.loadInitial();

      expect(state.themeMode, AppThemeMode.oled);
      expect(state.accentSeed, AccentSeed.emerald);
      expect(state.useDynamicColor, isTrue);
      expect(state.onboardingDone, isFalse);
      expect(state.homeSummary?.netBalanceMinor, 2500000);

      await state.setThemeMode(AppThemeMode.light);
      await state.setAccentSeed(AccentSeed.rose);
      await state.setUseDynamicColor(false);
      state.toggleBalanceMask();
      await state.completeOnboarding();

      expect(repo.settings['theme_mode'], '"light"');
      expect(repo.settings['accent_seed'], '"rose"');
      expect(repo.settings['use_dynamic_color'], 'false');
      expect(repo.settings['onboarding_done'], 'true');
      expect(state.balanceMasked, isTrue);
      expect(state.onboardingDone, isTrue);
    });

    test('scans inbox and drains queued SMS into Rust ingest', () async {
      final repo = FakeMoneyRepository(
        inboxMessages: const [
          RawSmsDto(
            sender: 'COMBANK',
            body: 'Debited Rs. 500.00',
            receivedAtMs: 1000,
          ),
        ],
        queuedMessages: const [
          RawSmsDto(
            sender: 'HNB',
            body: 'Credited Rs. 2,000.00',
            receivedAtMs: 2000,
          ),
        ],
      );
      final state = AppState(repository: repo);

      final scanReport = await state.scanInboxAndIngest(sinceMs: 500);
      expect(repo.lastReadSinceMs, 500);
      expect(scanReport?.parsed, 1);

      final drainReport = await state.drainQueuedSmsAndIngest();
      expect(drainReport?.parsed, 1);
      expect(repo.ingestedBatches.length, 2);
    });
  });

  group('HomeShell', () {
    testWidgets('renders 4 destinations and switches tabs cleanly', (
      WidgetTester tester,
    ) async {
      final state = AppState(repository: FakeMoneyRepository());
      await state.loadInitial();

      final shellKey = GlobalKey<HomeShellState>();
      int? observedAccountId;
      bool observedUnparsed = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(
            brightness: Brightness.dark,
            oled: true,
            accent: AccentSeed.cobalt,
          ),
          home: HomeShell(
            key: shellKey,
            appState: state,
            homeBuilder: (context) => const Text('Home Body'),
            txnsBuilder: (context) {
              observedAccountId = HomeShell.maybeOf(context)?.txnsAccountFilter;
              return const Text('Txns Body');
            },
            planBuilder: (context) => const Text('Plan Body'),
            rulesBuilder: (context) {
              observedUnparsed =
                  HomeShell.maybeOf(context)?.rulesOpenUnparsed ?? false;
              return const Text('Rules Body');
            },
          ),
        ),
      );

      expect(find.byType(NavigationDestination), findsNWidgets(4));
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Txns'), findsOneWidget);
      expect(find.text('Plan'), findsOneWidget);
      expect(find.text('Rules'), findsOneWidget);
      expect(find.text('Home Body'), findsOneWidget);

      await tester.tap(find.text('Txns'));
      await tester.pumpAndSettle();
      expect(find.text('Txns Body'), findsOneWidget);

      await tester.tap(find.text('Plan'));
      await tester.pumpAndSettle();
      expect(find.text('Plan Body'), findsOneWidget);

      await tester.tap(find.text('Rules'));
      await tester.pumpAndSettle();
      expect(find.text('Rules Body'), findsOneWidget);

      shellKey.currentState!.openTransactionsForAccount(42);
      await tester.pumpAndSettle();
      expect(shellKey.currentState!.selectedIndex, 1);
      expect(observedAccountId, 42);

      shellKey.currentState!.openUnparsedQueue();
      await tester.pumpAndSettle();
      expect(shellKey.currentState!.selectedIndex, 3);
      expect(observedUnparsed, isTrue);
    });
  });

  group('OnboardingScreen and MoneyyyyApp', () {
    testWidgets(
      'lets user toggle theme/accent, scan SMS, and complete onboarding into HomeShell',
      (WidgetTester tester) async {
        final repo = FakeMoneyRepository(
          inboxMessages: const [
            RawSmsDto(
              sender: 'COMBANK',
              body: 'Paid Rs. 1,200.00',
              receivedAtMs: 1743465600000,
            ),
          ],
        );
        final state = AppState(repository: repo);
        await state.loadInitial();

        await tester.pumpWidget(MoneyyyyApp(appState: state));
        await tester.pumpAndSettle();

        expect(find.byType(OnboardingScreen), findsOneWidget);
        expect(find.byType(HomeShell), findsNothing);

        await tester.tap(find.text('OLED'));
        await tester.pumpAndSettle();
        expect(state.themeMode, AppThemeMode.oled);
        expect(repo.settings['theme_mode'], '"oled"');

        await tester.tap(find.text('Emerald'));
        await tester.pumpAndSettle();
        expect(state.accentSeed, AccentSeed.emerald);
        expect(repo.settings['accent_seed'], '"emerald"');

        await tester.scrollUntilVisible(
          find.text('Scan SMS inbox'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Scan SMS inbox'));
        await tester.pumpAndSettle();
        expect(repo.requestPermissionCalls, 1);
        expect(find.textContaining('1 parsed'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Get started'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Get started'));
        await tester.pumpAndSettle();

        expect(state.onboardingDone, isTrue);
        expect(repo.settings['onboarding_done'], 'true');
        expect(find.byType(HomeShell), findsOneWidget);
      },
    );
  });
}
