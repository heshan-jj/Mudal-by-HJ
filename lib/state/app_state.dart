import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../platform/android_bridge.dart';
import '../src/rust/api.dart' as api;
import '../theme/app_theme.dart';

/// Injectable facade over the Rust FRB API and Android platform bridge.
abstract class MoneyRepository {
  Future<bool> hasSmsPermissions();
  Future<bool> requestSmsPermissions();
  Future<List<api.RawSmsDto>> readInboxSms({int sinceMs = 0});
  Future<List<api.RawSmsDto>> peekQueuedSms();
  Future<void> ackQueuedSms(int count);
  Future<api.IngestReportDto?> drainQueuedSms();
  Future<bool> hasNotificationPermission();
  Future<bool> requestNotificationPermission();
  Future<void> openNotificationSettings();
  Future<String?> consumePendingTab();
  void setPlatformEventHandlers({
    VoidCallback? onTransactionsIngested,
    ValueChanged<String>? onOpenTabRequested,
  });
  Future<api.WidgetSnapshotDto> getWidgetSnapshot(int nowMs);
  Future<bool> saveCsvWithPicker(String filename, String content);
  Future<bool> shareCsv(String filename, String content);

  Future<api.IngestReportDto> ingestSmsBatch(List<api.RawSmsDto> batch);
  Future<List<api.UnparsedSmsDto>> listPendingUnparsed();
  Future<void> ignoreUnparsed(int id, {required bool ignoreSender});
  Future<api.AutoGuessDto> autoGuessSms(String sender, String body);
  Future<int> previewTemplateMatches({
    required String sender,
    required String body,
    required String direction,
    required List<api.SpanAssignmentDto> assignments,
    String? regexOverride,
  });
  Future<api.TemplateSaveResultDto> saveTemplateAndBackfill({
    required String name,
    required String senderPattern,
    required String sampleBody,
    required String direction,
    required List<api.SpanAssignmentDto> assignments,
    String? regexOverride,
  });
  Future<List<api.SmsTemplateDto>> listTemplates();
  Future<void> toggleTemplate(int id, {required bool enabled});
  Future<void> deleteTemplate(int id);

  Future<api.HomeSummaryDto> getHomeSummary(int nowMs);
  Future<List<api.AccountDto>> listAccounts({bool includeArchived = false});
  Future<int> upsertAccount(api.AccountUpsertDto input);
  Future<void> mergeAccounts(int sourceId, int targetId);

  Future<List<api.LedgerRowDto>> queryTransactions(api.LedgerFilterDto filter);
  Future<int> upsertManualTransaction(api.ManualTxInputDto input);
  Future<api.TxUpdateResultDto> updateTransaction(api.TxUpdateDto input);
  Future<api.ApplyRuleResultDto> previewMerchantRuleMatches({
    required int txId,
    required String direction,
    int? categoryId,
    required String merchant,
  });
  Future<api.ApplyRuleResultDto> applyRuleToExisting(
    int ruleId, {
    required bool dryRun,
  });
  Future<int> reapplyAllRules({required bool dryRun});
  Future<void> deleteTransaction(int id);
  Future<void> unlinkTransfer(String pairId);
  Future<String> exportCsv(api.LedgerFilterDto filter);

  Future<List<api.CategoryDto>> listCategories();
  Future<List<api.RuleDto>> listRules();
  Future<int> upsertRule(api.RuleUpsertDto input);
  Future<void> deleteRule(int id);

  Future<List<api.SubscriptionDto>> listSubscriptions();
  Future<int> refreshSubscriptions();
  Future<int> upsertSubscription(api.SubscriptionUpsertDto input);
  Future<void> setSubscriptionStatus(int id, String status);

  Future<List<api.BudgetProgressDto>> listBudgets(int nowMs);
  Future<int> upsertBudget(api.BudgetUpsertDto input);
  Future<void> deleteBudget(int id);

  Future<List<api.GoalProgressDto>> listGoals(int nowMs);
  Future<int> upsertGoal(api.GoalUpsertDto input);
  Future<void> addGoalContribution({
    required int goalId,
    required int amountMinor,
    String? note,
    required int createdAtMs,
  });
  Future<void> deleteGoal(int id);

  Future<List<api.SettingEntryDto>> getSettings();
  Future<void> setSetting(String key, String valueJson);
}

/// Default production implementation backed by FRB and `AndroidBridge`.
class RustMoneyRepository implements MoneyRepository {
  RustMoneyRepository({AndroidBridge? bridge})
    : _bridge = bridge ?? AndroidBridge();

  final AndroidBridge _bridge;

  @override
  Future<bool> hasSmsPermissions() => _bridge.hasSmsPermissions();

  @override
  Future<bool> requestSmsPermissions() => _bridge.requestSmsPermissions();

  @override
  Future<List<api.RawSmsDto>> readInboxSms({int sinceMs = 0}) async {
    final rows = await _bridge.readInboxSms(sinceMs: sinceMs);
    return _mapRawSms(rows);
  }

  @override
  Future<List<api.RawSmsDto>> peekQueuedSms() async {
    final rows = await _bridge.peekQueuedSms();
    return _mapRawSms(rows);
  }

  @override
  Future<void> ackQueuedSms(int count) => _bridge.ackQueuedSms(count);

  @override
  Future<api.IngestReportDto?> drainQueuedSms() async {
    final map = await _bridge.drainQueuedSms();
    if (map == null) return null;
    return api.IngestReportDto(
      parsed: map['parsed'] ?? 0,
      queuedUnparsed: map['queuedUnparsed'] ?? 0,
      ignored: map['ignored'] ?? 0,
      duplicates: map['duplicates'] ?? 0,
    );
  }

  @override
  Future<bool> hasNotificationPermission() =>
      _bridge.hasNotificationPermission();

  @override
  Future<bool> requestNotificationPermission() =>
      _bridge.requestNotificationPermission();

  @override
  Future<void> openNotificationSettings() => _bridge.openNotificationSettings();

  @override
  Future<String?> consumePendingTab() => _bridge.consumePendingTab();

  @override
  void setPlatformEventHandlers({
    VoidCallback? onTransactionsIngested,
    ValueChanged<String>? onOpenTabRequested,
  }) => _bridge.setEventHandlers(
    onTransactionsIngested: onTransactionsIngested,
    onOpenTabRequested: onOpenTabRequested,
  );

  @override
  Future<api.WidgetSnapshotDto> getWidgetSnapshot(int nowMs) =>
      api.getWidgetSnapshot(nowMs: nowMs);

  static List<api.RawSmsDto> _mapRawSms(List<Map<String, dynamic>> rows) {
    final result = <api.RawSmsDto>[];
    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final sender = row['sender'];
      final body = row['body'];
      final receivedAtMs = row['receivedAtMs'];
      if (sender is! String || body is! String || receivedAtMs is! int) {
        throw FormatException(
          'Malformed SMS row at index $i: expected String sender, String body, '
          'and int receivedAtMs, got keys ${row.keys.toList()}',
        );
      }
      result.add(
        api.RawSmsDto(sender: sender, body: body, receivedAtMs: receivedAtMs),
      );
    }
    return result;
  }

  @override
  Future<bool> saveCsvWithPicker(String filename, String content) =>
      _bridge.saveCsvWithPicker(filename, content);

  @override
  Future<bool> shareCsv(String filename, String content) =>
      _bridge.shareCsv(filename, content);

  @override
  Future<api.IngestReportDto> ingestSmsBatch(List<api.RawSmsDto> batch) =>
      api.ingestSmsBatch(batch: batch);

  @override
  Future<List<api.UnparsedSmsDto>> listPendingUnparsed() =>
      api.listPendingUnparsed();

  @override
  Future<void> ignoreUnparsed(int id, {required bool ignoreSender}) =>
      api.ignoreUnparsed(id: id, ignoreSender: ignoreSender);

  @override
  Future<api.AutoGuessDto> autoGuessSms(String sender, String body) =>
      api.autoGuessSms(sender: sender, body: body);

  @override
  Future<int> previewTemplateMatches({
    required String sender,
    required String body,
    required String direction,
    required List<api.SpanAssignmentDto> assignments,
    String? regexOverride,
  }) => api.previewTemplateMatches(
    sender: sender,
    body: body,
    direction: direction,
    assignments: assignments,
    regexOverride: regexOverride,
  );

  @override
  Future<api.TemplateSaveResultDto> saveTemplateAndBackfill({
    required String name,
    required String senderPattern,
    required String sampleBody,
    required String direction,
    required List<api.SpanAssignmentDto> assignments,
    String? regexOverride,
  }) => api.saveTemplateAndBackfill(
    name: name,
    senderPattern: senderPattern,
    sampleBody: sampleBody,
    direction: direction,
    assignments: assignments,
    regexOverride: regexOverride,
  );

  @override
  Future<List<api.SmsTemplateDto>> listTemplates() => api.listTemplates();

  @override
  Future<void> toggleTemplate(int id, {required bool enabled}) =>
      api.toggleTemplate(id: id, enabled: enabled);

  @override
  Future<void> deleteTemplate(int id) => api.deleteTemplate(id: id);

  @override
  Future<api.HomeSummaryDto> getHomeSummary(int nowMs) =>
      api.getHomeSummary(nowMs: nowMs);

  @override
  Future<List<api.AccountDto>> listAccounts({bool includeArchived = false}) =>
      api.listAccounts(includeArchived: includeArchived);

  @override
  Future<int> upsertAccount(api.AccountUpsertDto input) =>
      api.upsertAccount(input: input);

  @override
  Future<void> mergeAccounts(int sourceId, int targetId) =>
      api.mergeAccounts(sourceId: sourceId, targetId: targetId);

  @override
  Future<List<api.LedgerRowDto>> queryTransactions(
    api.LedgerFilterDto filter,
  ) => api.queryTransactions(filter: filter);

  @override
  Future<int> upsertManualTransaction(api.ManualTxInputDto input) =>
      api.upsertManualTransaction(input: input);

  @override
  Future<api.TxUpdateResultDto> updateTransaction(api.TxUpdateDto input) =>
      api.updateTransaction(input: input);

  @override
  Future<api.ApplyRuleResultDto> previewMerchantRuleMatches({
    required int txId,
    required String direction,
    int? categoryId,
    required String merchant,
  }) => api.previewMerchantRuleMatches(
    txId: txId,
    direction: direction,
    categoryId: categoryId,
    merchant: merchant,
  );

  @override
  Future<api.ApplyRuleResultDto> applyRuleToExisting(
    int ruleId, {
    required bool dryRun,
  }) => api.applyRuleToExisting(ruleId: ruleId, dryRun: dryRun);

  @override
  Future<int> reapplyAllRules({required bool dryRun}) =>
      api.reapplyAllRules(dryRun: dryRun);

  @override
  Future<void> deleteTransaction(int id) => api.deleteTransaction(id: id);

  @override
  Future<void> unlinkTransfer(String pairId) =>
      api.unlinkTransfer(pairId: pairId);

  @override
  Future<String> exportCsv(api.LedgerFilterDto filter) =>
      api.exportCsv(filter: filter);

  @override
  Future<List<api.CategoryDto>> listCategories() => api.listCategories();

  @override
  Future<List<api.RuleDto>> listRules() => api.listRules();

  @override
  Future<int> upsertRule(api.RuleUpsertDto input) =>
      api.upsertRule(input: input);

  @override
  Future<void> deleteRule(int id) => api.deleteRule(id: id);

  @override
  Future<List<api.SubscriptionDto>> listSubscriptions() =>
      api.listSubscriptions();

  @override
  Future<int> refreshSubscriptions() => api.refreshSubscriptions();

  @override
  Future<int> upsertSubscription(api.SubscriptionUpsertDto input) =>
      api.upsertSubscription(input: input);

  @override
  Future<void> setSubscriptionStatus(int id, String status) =>
      api.setSubscriptionStatus(id: id, status: status);

  @override
  Future<List<api.BudgetProgressDto>> listBudgets(int nowMs) =>
      api.listBudgets(nowMs: nowMs);

  @override
  Future<int> upsertBudget(api.BudgetUpsertDto input) =>
      api.upsertBudget(input: input);

  @override
  Future<void> deleteBudget(int id) => api.deleteBudget(id: id);

  @override
  Future<List<api.GoalProgressDto>> listGoals(int nowMs) =>
      api.listGoals(nowMs: nowMs);

  @override
  Future<int> upsertGoal(api.GoalUpsertDto input) =>
      api.upsertGoal(input: input);

  @override
  Future<void> addGoalContribution({
    required int goalId,
    required int amountMinor,
    String? note,
    required int createdAtMs,
  }) => api.addGoalContribution(
    goalId: goalId,
    amountMinor: amountMinor,
    note: note,
    createdAtMs: createdAtMs,
  );

  @override
  Future<void> deleteGoal(int id) => api.deleteGoal(id: id);

  @override
  Future<List<api.SettingEntryDto>> getSettings() => api.getSettings();

  @override
  Future<void> setSetting(String key, String valueJson) =>
      api.setSetting(key: key, valueJson: valueJson);
}

/// Top-level application state shared across theme, onboarding, and tabs.
class AppState extends ChangeNotifier {
  AppState({required this.repository});

  static const String _keyThemeMode = 'theme_mode';
  static const String _keyAccentSeed = 'accent_seed';
  static const String _keyUseDynamicColor = 'use_dynamic_color';
  static const String _keyOnboardingDone = 'onboarding_done';
  static const String _keyNotificationsEnabled = 'notifications_enabled';
  static const String _keyUserName = 'user_name';

  final MoneyRepository repository;

  AppThemeMode _themeMode = AppThemeMode.system;
  AccentSeed _accentSeed = AccentSeed.cobalt;
  bool _useDynamicColor = false;
  bool _onboardingDone = false;
  bool _notificationsEnabled = false;
  bool _hasNotificationPermission = false;
  bool _pendingEnableNotifications = false;
  bool _awaitingSettingsPause = false;
  String _userName = '';
  bool _balanceMasked = false;
  api.HomeSummaryDto? _homeSummary;
  List<api.AccountDto> _accounts = const [];
  List<api.CategoryDto> _categories = const [];
  bool _loading = false;
  String? _lastError;
  bool _disposed = false;
  Future<api.IngestReportDto?>? _inFlightIngest;
  final List<ValueChanged<String>> _tabRequestListeners = [];

  AppThemeMode get themeMode => _themeMode;
  AccentSeed get accentSeed => _accentSeed;
  bool get useDynamicColor => _useDynamicColor;
  bool get onboardingDone => _onboardingDone;
  bool get notificationsEnabled => _notificationsEnabled;
  bool get hasNotificationPermission => _hasNotificationPermission;
  bool get effectiveNotificationsEnabled =>
      _notificationsEnabled && _hasNotificationPermission;
  String get userName => _userName;
  String? get firstName {
    final trimmed = _userName.trim();
    if (trimmed.isEmpty) return null;
    return trimmed.split(RegExp(r'\s+')).first;
  }

  bool get balanceMasked => _balanceMasked;
  api.HomeSummaryDto? get homeSummary => _homeSummary;
  List<api.AccountDto> get accounts => List.unmodifiable(_accounts);
  List<api.CategoryDto> get categories => List.unmodifiable(_categories);
  bool get loading => _loading;
  String? get lastError => _lastError;

  Future<void> loadInitial() async {
    _loading = true;
    _lastError = null;
    _safeNotify();
    try {
      final entries = await repository.getSettings();
      for (final entry in entries) {
        final decoded = _tryDecodeJson(entry.valueJson);
        switch (entry.key) {
          case _keyThemeMode:
            if (decoded is String) {
              _themeMode = AppThemeMode.fromKey(decoded);
            }
          case _keyAccentSeed:
            if (decoded is String) {
              _accentSeed = AccentSeed.fromKey(decoded);
            }
          case _keyUseDynamicColor:
            if (decoded is bool) {
              _useDynamicColor = decoded;
            }
          case _keyOnboardingDone:
            if (decoded is bool) {
              _onboardingDone = decoded;
            }
          case _keyNotificationsEnabled:
            if (decoded is bool) {
              _notificationsEnabled = decoded;
            }
          case _keyUserName:
            if (decoded is String) {
              _userName = decoded.trim();
            }
        }
      }
      _hasNotificationPermission = await repository.hasNotificationPermission();
      repository.setPlatformEventHandlers(
        onTransactionsIngested: () {
          if (!_disposed && _onboardingDone) {
            unawaited(refreshAll());
          }
        },
        onOpenTabRequested: (tab) {
          if (_disposed) return;
          for (final listener in List<ValueChanged<String>>.of(_tabRequestListeners)) {
            listener(tab);
          }
        },
      );
      await _loadData();
    } catch (e) {
      _lastError = e.toString();
    } finally {
      _loading = false;
      _safeNotify();
    }
  }

  Future<void> refreshAll() async {
    _loading = true;
    _lastError = null;
    _safeNotify();
    try {
      await _loadData();
    } catch (e) {
      _lastError = e.toString();
    } finally {
      _loading = false;
      _safeNotify();
    }
  }

  Future<void> _loadData() async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final results = await Future.wait<dynamic>([
      repository.getHomeSummary(nowMs),
      repository.listAccounts(),
      repository.listCategories(),
    ]);
    _homeSummary = results[0] as api.HomeSummaryDto;
    _accounts = results[1] as List<api.AccountDto>;
    _categories = results[2] as List<api.CategoryDto>;
    unawaited(syncWidgetSnapshot());
  }

  /// Pushes today's SLST spend and top goals to the Android home-screen widgets.
  Future<void> syncWidgetSnapshot({DateTime? now}) async {
    final repo = repository;
    if (repo is! RustMoneyRepository) return;
    try {
      final refNow = now ?? DateTime.now();
      final snapshot = await repo.getWidgetSnapshot(
        refNow.millisecondsSinceEpoch,
      );
      final goals = snapshot.goals
          .map(
            (g) => <String, dynamic>{
              'name': g.name,
              'currentMinor': g.currentMinor,
              'targetMinor': g.targetMinor,
              'percent': g.percent,
            },
          )
          .toList(growable: false);
      await repo._bridge.updateWidgetSnapshot(
        todaySpentMinor: snapshot.todaySpentMinor,
        todayDateSlst: snapshot.todayDateSlst,
        goals: goals,
      );
    } catch (_) {
      // Widget refresh is best-effort and must never disrupt in-app flows.
    }
  }

  Future<void> setThemeMode(AppThemeMode mode) async {
    if (_themeMode == mode) return;
    _themeMode = mode;
    _safeNotify();
    await _persistSetting(_keyThemeMode, mode.name);
  }

  Future<void> setAccentSeed(AccentSeed seed) async {
    if (_accentSeed == seed) return;
    _accentSeed = seed;
    _safeNotify();
    await _persistSetting(_keyAccentSeed, seed.name);
  }

  Future<void> setUseDynamicColor(bool value) async {
    if (_useDynamicColor == value) return;
    _useDynamicColor = value;
    _safeNotify();
    await _persistSetting(_keyUseDynamicColor, value);
  }

  void toggleBalanceMask() {
    _balanceMasked = !_balanceMasked;
    _safeNotify();
  }

  Future<void> setUserName(String name) async {
    final trimmed = name.trim();
    if (_userName == trimmed) return;
    _userName = trimmed;
    _safeNotify();
    await _persistSetting(_keyUserName, trimmed);
  }

  Future<void> completeOnboarding() async {
    _onboardingDone = true;
    _safeNotify();
    await _persistSetting(_keyOnboardingDone, true);
    unawaited(drainQueuedSmsAndIngest());
  }

  Future<bool> requestNotificationPermission() async {
    try {
      final granted = await repository.requestNotificationPermission();
      _hasNotificationPermission = granted;
      _safeNotify();
      return granted;
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_BUSY') {
        return _hasNotificationPermission;
      }
      rethrow;
    }
  }

  Future<void> setNotificationsEnabled(bool enabled) async {
    _notificationsEnabled = enabled;
    _pendingEnableNotifications = false;
    _awaitingSettingsPause = false;
    _safeNotify();
    await _persistSetting(_keyNotificationsEnabled, enabled);
  }

  Future<bool> enableNotificationsFromSettings() async {
    final bool granted;
    try {
      granted = await repository.requestNotificationPermission();
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_BUSY') {
        return _hasNotificationPermission && _notificationsEnabled;
      }
      rethrow;
    }
    _hasNotificationPermission = granted;
    if (granted) {
      _pendingEnableNotifications = false;
      _awaitingSettingsPause = false;
      _notificationsEnabled = true;
      _safeNotify();
      await _persistSetting(_keyNotificationsEnabled, true);
      return true;
    }
    _pendingEnableNotifications = true;
    _awaitingSettingsPause = true;
    _notificationsEnabled = false;
    _safeNotify();
    await _persistSetting(_keyNotificationsEnabled, false);
    await repository.openNotificationSettings();
    return false;
  }

  void handleAppPaused() {
    if (_awaitingSettingsPause) {
      _awaitingSettingsPause = false;
    }
  }

  Future<void> handleAppResumed() async {
    final granted = await repository.hasNotificationPermission();
    _hasNotificationPermission = granted;
    if (_pendingEnableNotifications && !_awaitingSettingsPause) {
      _pendingEnableNotifications = false;
      if (granted) {
        _notificationsEnabled = true;
        await _persistSetting(_keyNotificationsEnabled, true);
      }
    }
    _safeNotify();
    if (_onboardingDone) {
      await drainQueuedSmsAndIngest();
    }
  }

  Future<String?> consumeInitialTab() => repository.consumePendingTab();

  void addTabRequestListener(ValueChanged<String> listener) {
    _tabRequestListeners.add(listener);
  }

  void removeTabRequestListener(ValueChanged<String> listener) {
    _tabRequestListeners.remove(listener);
  }

  Future<api.IngestReportDto?> scanInboxAndIngest({int sinceMs = 0}) {
    return _runIngest(() => repository.readInboxSms(sinceMs: sinceMs));
  }

  Future<api.IngestReportDto?> drainQueuedSmsAndIngest() {
    if (repository is RustMoneyRepository) {
      final existing = _inFlightIngest;
      if (existing != null) {
        return existing;
      }
      final future = _performNativeDrain();
      _inFlightIngest = future;
      future.whenComplete(() {
        if (identical(_inFlightIngest, future)) {
          _inFlightIngest = null;
        }
      });
      return future;
    }
    return _runIngest(
      repository.peekQueuedSms,
      onIngested: repository.ackQueuedSms,
    );
  }

  Future<api.IngestReportDto?> _performNativeDrain() async {
    _lastError = null;
    try {
      final report = await repository.drainQueuedSms();
      if (report != null && (report.parsed > 0 || report.queuedUnparsed > 0)) {
        await refreshAll();
      }
      return report;
    } catch (e) {
      _lastError = e.toString();
      _safeNotify();
      return null;
    }
  }

  Future<api.IngestReportDto?> _runIngest(
    Future<List<api.RawSmsDto>> Function() fetchMessages, {
    Future<void> Function(int count)? onIngested,
  }) {
    final existing = _inFlightIngest;
    if (existing != null) {
      return existing;
    }
    final future = _performIngest(fetchMessages, onIngested: onIngested);
    _inFlightIngest = future;
    future.whenComplete(() {
      if (identical(_inFlightIngest, future)) {
        _inFlightIngest = null;
      }
    });
    return future;
  }

  Future<api.IngestReportDto?> _performIngest(
    Future<List<api.RawSmsDto>> Function() fetchMessages, {
    Future<void> Function(int count)? onIngested,
  }) async {
    _lastError = null;
    try {
      final messages = await fetchMessages();
      if (messages.isEmpty) {
        return const api.IngestReportDto(
          parsed: 0,
          queuedUnparsed: 0,
          ignored: 0,
          duplicates: 0,
        );
      }
      final report = await repository.ingestSmsBatch(messages);
      if (onIngested != null) {
        await onIngested(messages.length);
      }
      await refreshAll();
      return report;
    } catch (e) {
      _lastError = e.toString();
      _safeNotify();
      return null;
    }
  }

  Future<void> _persistSetting(String key, Object value) async {
    try {
      await repository.setSetting(key, jsonEncode(value));
    } catch (e) {
      _lastError = e.toString();
      _safeNotify();
    }
  }

  Object? _tryDecodeJson(String raw) {
    try {
      return jsonDecode(raw);
    } on FormatException {
      return null;
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _tabRequestListeners.clear();
    repository.setPlatformEventHandlers();
    super.dispose();
  }
}
