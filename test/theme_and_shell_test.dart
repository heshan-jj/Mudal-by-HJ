import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moneyyyy/features/onboarding/onboarding_screen.dart';
import 'package:moneyyyy/features/shell/home_shell.dart';
import 'package:moneyyyy/main.dart';
import 'package:moneyyyy/platform/android_bridge.dart';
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
  }) : settings = Map<String, String>.from(initialSettings ?? const {}),
       _homeSummary =
           homeSummary ??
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
  final List<int> ackedCounts = [];
  bool throwOnIngest = false;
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
  Future<List<RawSmsDto>> peekQueuedSms() async =>
      List<RawSmsDto>.from(queuedMessages);

  @override
  Future<void> ackQueuedSms(int count) async {
    ackedCounts.add(count);
    final drop = count.clamp(0, queuedMessages.length);
    queuedMessages = queuedMessages.sublist(drop);
  }

  @override
  Future<bool> saveCsvWithPicker(String filename, String content) async => true;

  @override
  Future<bool> shareCsv(String filename, String content) async => true;

  @override
  Future<IngestReportDto> ingestSmsBatch(List<RawSmsDto> batch) async {
    if (throwOnIngest) {
      throw Exception('Simulated ingest failure');
    }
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
    test('uses warm Material 3 surface colors, semantic colors, and readable type scale for Light, Dark, and OLED', () {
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

      expect(light.scaffoldBackgroundColor, const Color(0xFFF7F5F0));
      expect(light.colorScheme.surface, const Color(0xFFFFFFFF));
      expect(light.dividerTheme.color, const Color(0xFFE6E0D6));
      expect(
        light.extension<AppSemanticColors>()?.positive,
        const Color(0xFF1E7E58),
      );

      expect(dark.scaffoldBackgroundColor, const Color(0xFF141311));
      expect(dark.colorScheme.surface, const Color(0xFF1E1C19));
      expect(dark.dividerTheme.color, const Color(0xFF332F2A));
      expect(
        dark.extension<AppSemanticColors>()?.positive,
        const Color(0xFF5CD6A3),
      );

      expect(oled.scaffoldBackgroundColor, const Color(0xFF000000));
      expect(oled.colorScheme.surface, const Color(0xFF11100E));
      expect(oled.dividerTheme.color, const Color(0xFF26231F));
      expect(
        oled.extension<AppSemanticColors>()?.positive,
        const Color(0xFF5CD6A3),
      );

      expect(light.useMaterial3, isTrue);
      expect(light.textTheme.bodyMedium?.fontFamily, 'GoogleSans');
      expect(dark.textTheme.bodyMedium?.fontFamily, 'GoogleSans');
      expect(oled.textTheme.bodyMedium?.fontFamily, 'GoogleSans');
      expect(light.textTheme.bodySmall?.fontSize, greaterThanOrEqualTo(13));
      expect(light.textTheme.labelSmall?.fontSize, greaterThanOrEqualTo(13));
      expect(light.textTheme.titleMedium?.fontSize, greaterThanOrEqualTo(16));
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
          home: const Scaffold(body: MoneyText(345005)),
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
    test(
      'loads and persists theme settings and onboarding completion',
      () async {
        final repo = FakeMoneyRepository(
          initialSettings: {
            'theme_mode': '"oled"',
            'accent_seed': '"emerald"',
            'use_dynamic_color': 'true',
            'onboarding_done': 'false',
            'user_name': '"Kasun Perera"',
          },
        );
        final state = AppState(repository: repo);
        await state.loadInitial();

        expect(state.themeMode, AppThemeMode.oled);
        expect(state.accentSeed, AccentSeed.emerald);
        expect(state.useDynamicColor, isTrue);
        expect(state.onboardingDone, isFalse);
        expect(state.userName, 'Kasun Perera');
        expect(state.firstName, 'Kasun');
        expect(state.homeSummary?.netBalanceMinor, 2500000);

        await state.setThemeMode(AppThemeMode.light);
        await state.setAccentSeed(AccentSeed.rose);
        await state.setUseDynamicColor(false);
        await state.setUserName('  Nimali Silva  ');
        state.toggleBalanceMask();
        await state.completeOnboarding();

        expect(repo.settings['theme_mode'], '"light"');
        expect(repo.settings['accent_seed'], '"rose"');
        expect(repo.settings['use_dynamic_color'], 'false');
        expect(repo.settings['user_name'], '"Nimali Silva"');
        expect(repo.settings['onboarding_done'], 'true');
        expect(state.firstName, 'Nimali');
        expect(state.balanceMasked, isTrue);
        expect(state.onboardingDone, isTrue);
      },
    );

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
      expect(repo.ackedCounts, [1]);
      expect(repo.queuedMessages, isEmpty);
    });

    test('does not ack queued SMS when ingestSmsBatch throws', () async {
      final repo = FakeMoneyRepository(
        queuedMessages: const [
          RawSmsDto(
            sender: 'HNB',
            body: 'Credited Rs. 2,000.00',
            receivedAtMs: 2000,
          ),
        ],
      )..throwOnIngest = true;
      final state = AppState(repository: repo);

      final report = await state.drainQueuedSmsAndIngest();
      expect(report, isNull);
      expect(state.lastError, contains('Simulated ingest failure'));
      expect(repo.ackedCounts, isEmpty);
      expect(repo.queuedMessages.length, 1);

      repo.throwOnIngest = false;
      final retry = await state.drainQueuedSmsAndIngest();
      expect(retry?.parsed, 1);
      expect(repo.ackedCounts, [1]);
      expect(repo.queuedMessages, isEmpty);
    });

    test('single-flight guard prevents concurrent ingest overlap', () async {
      final gate = Completer<List<RawSmsDto>>();
      var drainCalls = 0;
      var readCalls = 0;
      final repo = _GatedIngestRepository(
        onDrain: () {
          drainCalls++;
          return gate.future;
        },
        onRead: () {
          readCalls++;
          return gate.future;
        },
      );
      final state = AppState(repository: repo);

      final first = state.drainQueuedSmsAndIngest();
      final second = state.scanInboxAndIngest();
      expect(identical(first, second), isTrue);
      expect(drainCalls, 1);
      expect(readCalls, 0);

      gate.complete(const [
        RawSmsDto(sender: 'COMBANK', body: 'Paid Rs. 100.00', receivedAtMs: 1),
      ]);
      final results = await Future.wait([first, second]);
      expect(results[0]?.parsed, 1);
      expect(results[1]?.parsed, 1);
      expect(repo.ingestedBatches.length, 1);

      // Guard releases after completion so a later scan runs normally.
      await state.scanInboxAndIngest();
      expect(readCalls, 1);
    });
  });

  group('RustMoneyRepository SMS mapping', () {
    const channel = AndroidBridge.defaultChannel;

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test(
      'maps valid bridge rows and throws FormatException on malformed row',
      () async {
        var malformed = false;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'peekQueuedSms') {
                if (!malformed) {
                  return <Map<String, dynamic>>[
                    {
                      'sender': 'COMBANK',
                      'body': 'Debited Rs. 500.00',
                      'receivedAtMs': 1743465600000,
                    },
                  ];
                }
                return <Map<String, dynamic>>[
                  {
                    'sender': 'COMBANK',
                    'body': 'Debited Rs. 500.00',
                    'date': 1743465600000, // wrong key
                  },
                ];
              }
              return null;
            });

        final repo = RustMoneyRepository();
        final valid = await repo.peekQueuedSms();
        expect(valid.single.sender, 'COMBANK');
        expect(valid.single.body, 'Debited Rs. 500.00');
        expect(valid.single.receivedAtMs, 1743465600000);

        malformed = true;
        await expectLater(
          repo.peekQueuedSms(),
          throwsA(isA<FormatException>()),
        );
      },
    );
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
      final dockBox = tester.widget<DecoratedBox>(
        find
            .ancestor(
              of: find.byType(NavigationBar),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final dockDecoration = dockBox.decoration as BoxDecoration;
      expect(dockDecoration.borderRadius, BorderRadius.circular(28));
      expect(dockDecoration.border, isNull);
      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Activity'), findsOneWidget);
      expect(find.text('Plan'), findsOneWidget);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('Home Body'), findsOneWidget);

      await tester.tap(find.text('Activity'));
      await tester.pumpAndSettle();
      expect(find.text('Txns Body'), findsOneWidget);

      await tester.tap(find.text('Plan'));
      await tester.pumpAndSettle();
      expect(find.text('Plan Body'), findsOneWidget);

      await tester.tap(find.text('Settings'));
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
        expect(find.textContaining('READ_SMS'), findsNothing);
        expect(find.text('Match phone wallpaper'), findsOneWidget);

        await tester.enterText(
          find.byKey(const Key('onboarding_name_field')),
          'Heshan Jayasuriya',
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('OLED'));
        await tester.pumpAndSettle();
        expect(state.themeMode, AppThemeMode.oled);
        expect(repo.settings['theme_mode'], '"oled"');

        await tester.ensureVisible(find.text('Emerald'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Emerald'));
        await tester.pumpAndSettle();
        expect(state.accentSeed, AccentSeed.emerald);
        expect(repo.settings['accent_seed'], '"emerald"');

        await tester.scrollUntilVisible(
          find.text('Scan SMS inbox'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Scan SMS inbox'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Scan SMS inbox'));
        await tester.pumpAndSettle();
        expect(repo.requestPermissionCalls, 1);
        expect(find.textContaining('1 parsed'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Get started'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('Get started'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Get started'));
        await tester.pumpAndSettle();

        expect(state.onboardingDone, isTrue);
        expect(state.firstName, 'Heshan');
        expect(repo.settings['user_name'], '"Heshan Jayasuriya"');
        expect(repo.settings['onboarding_done'], 'true');
        expect(find.byType(HomeShell), findsOneWidget);
        expect(find.textContaining(', Heshan'), findsOneWidget);
      },
    );

    testWidgets(
      'drains queued SMS on cold start and resume only when onboarding is done',
      (WidgetTester tester) async {
        final onboardingRepo = FakeMoneyRepository(
          initialSettings: {'onboarding_done': 'false'},
          queuedMessages: const [
            RawSmsDto(
              sender: 'HNB',
              body: 'Paid Rs. 250.00',
              receivedAtMs: 1000,
            ),
          ],
        );
        final onboardingState = AppState(repository: onboardingRepo);
        await onboardingState.loadInitial();

        await tester.pumpWidget(MoneyyyyApp(appState: onboardingState));
        await tester.pumpAndSettle();
        expect(onboardingRepo.ingestedBatches, isEmpty);

        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(onboardingRepo.ingestedBatches, isEmpty);

        final readyRepo = FakeMoneyRepository(
          initialSettings: {'onboarding_done': 'true'},
          queuedMessages: const [
            RawSmsDto(
              sender: 'HNB',
              body: 'Paid Rs. 300.00',
              receivedAtMs: 2000,
            ),
          ],
        );
        final readyState = AppState(repository: readyRepo);
        await readyState.loadInitial();

        await tester.pumpWidget(
          MoneyyyyApp(key: UniqueKey(), appState: readyState),
        );
        await tester.pumpAndSettle();
        expect(readyRepo.ingestedBatches.length, 1);
        expect(readyRepo.ingestedBatches.single.single.receivedAtMs, 2000);

        readyRepo.queuedMessages = const [
          RawSmsDto(
            sender: 'COMBANK',
            body: 'Paid Rs. 400.00',
            receivedAtMs: 3000,
          ),
        ];
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pumpAndSettle();
        expect(readyRepo.ingestedBatches.length, 2);
        expect(readyRepo.ingestedBatches.last.single.receivedAtMs, 3000);
      },
    );
  });

  group('Android home-screen widget snapshot helpers', () {
    test('slstDayBounds rolls over at UTC+05:30 midnight', () {
      // 2026-12-23 18:35 UTC == 2026-12-24 00:05 SLST.
      final utcAfterSlstMidnight = DateTime.utc(2026, 12, 23, 18, 35);
      final bounds = slstDayBounds(utcAfterSlstMidnight);
      expect(bounds.slstDate, '2026-12-24');
      expect(
        bounds.startMs,
        DateTime.utc(2026, 12, 23, 18, 30).millisecondsSinceEpoch,
      );
      expect(
        bounds.endMs,
        DateTime.utc(2026, 12, 24, 18, 29, 59, 999).millisecondsSinceEpoch,
      );
    });

    test('buildWidgetSnapshotPayload sums expenses and picks top 3 goals', () {
      final payload = buildWidgetSnapshotPayload(
        slstDate: '2026-12-24',
        expenses: const [
          LedgerRowDto(
            id: 1,
            accountId: 1,
            accountName: 'Sampath',
            direction: 'expense',
            amountMinor: 120000,
            merchant: 'Keells',
            categoryName: 'Groceries',
            labels: [],
            occurredAtMs: 1000,
            source: 'sms',
            isExcluded: false,
          ),
          LedgerRowDto(
            id: 2,
            accountId: 1,
            accountName: 'Sampath',
            direction: 'expense',
            amountMinor: 50000,
            merchant: 'Excluded',
            categoryName: 'Other',
            labels: [],
            occurredAtMs: 2000,
            source: 'manual',
            isExcluded: true,
          ),
          LedgerRowDto(
            id: 3,
            accountId: 1,
            accountName: 'Sampath',
            direction: 'income',
            amountMinor: 90000,
            merchant: 'Refund',
            categoryName: 'Income',
            labels: [],
            occurredAtMs: 3000,
            source: 'manual',
            isExcluded: false,
          ),
        ],
        goals: const [
          GoalProgressDto(
            goalId: 1,
            name: 'Done Goal',
            targetMinor: 100000,
            currentMinor: 100000,
            percent: 100,
            isCompleted: true,
          ),
          GoalProgressDto(
            goalId: 2,
            name: 'Laptop',
            targetMinor: 25000000,
            currentMinor: 8000000,
            percent: 32,
            isCompleted: false,
          ),
          GoalProgressDto(
            goalId: 3,
            name: 'Emergency',
            targetMinor: 10000000,
            currentMinor: 6500000,
            percent: 65,
            isCompleted: false,
          ),
          GoalProgressDto(
            goalId: 4,
            name: 'Trip',
            targetMinor: 5000000,
            currentMinor: 1000000,
            percent: 20,
            isCompleted: false,
          ),
        ],
      );

      expect(payload.todaySpentMinor, 120000);
      expect(payload.todayDateSlst, '2026-12-24');
      expect(payload.goals.length, 3);
      expect(payload.goals.map((g) => g['name']), [
        'Emergency',
        'Laptop',
        'Trip',
      ]);
    });

    test('AndroidBridge.updateWidgetSnapshot invokes platform channel', () async {
      MethodCall? recorded;
      const channel = MethodChannel('com.heshanj.moneyyyy/test_widget_bridge');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            recorded = call;
            return true;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final bridge = AndroidBridge(channel: channel);
      await bridge.updateWidgetSnapshot(
        todaySpentMinor: 485000,
        todayDateSlst: '2026-12-24',
        goals: const [
          {
            'name': 'Emergency',
            'currentMinor': 4500000,
            'targetMinor': 10000000,
            'percent': 45.0,
          },
        ],
      );

      expect(recorded?.method, 'updateWidgetSnapshot');
      final args = Map<String, dynamic>.from(recorded!.arguments as Map);
      expect(args['todaySpentMinor'], 485000);
      expect(args['todayDateSlst'], '2026-12-24');
      expect((args['goals'] as List).length, 1);
    });
  });
}

class _GatedIngestRepository extends FakeMoneyRepository {
  _GatedIngestRepository({required this.onDrain, required this.onRead});

  final Future<List<RawSmsDto>> Function() onDrain;
  final Future<List<RawSmsDto>> Function() onRead;

  @override
  Future<List<RawSmsDto>> peekQueuedSms() => onDrain();

  @override
  Future<List<RawSmsDto>> readInboxSms({int sinceMs = 0}) => onRead();
}
