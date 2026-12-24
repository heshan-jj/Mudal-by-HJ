import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_controls.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import '../../theme/money_text.dart';

/// Recurring subscriptions tracker with merchant icon badges and friendly renewal cues.
class SubscriptionsView extends StatefulWidget {
  const SubscriptionsView({super.key, required this.appState});

  final AppState appState;

  @override
  State<SubscriptionsView> createState() => _SubscriptionsViewState();
}

class _SubscriptionsViewState extends State<SubscriptionsView> {
  HomeSummaryDto? _lastSummary;
  int _loadSeq = 0;
  List<SubscriptionDto> _items = const [];
  bool _loading = true;
  bool _refreshing = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lastSummary = widget.appState.homeSummary;
    widget.appState.addListener(_onAppStateChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant SubscriptionsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appState != widget.appState) {
      oldWidget.appState.removeListener(_onAppStateChanged);
      _lastSummary = widget.appState.homeSummary;
      widget.appState.addListener(_onAppStateChanged);
      _load(silent: true);
    }
  }

  @override
  void dispose() {
    widget.appState.removeListener(_onAppStateChanged);
    super.dispose();
  }

  void _onAppStateChanged() {
    final summary = widget.appState.homeSummary;
    if (!identical(summary, _lastSummary)) {
      _lastSummary = summary;
      _load(silent: true);
    }
  }

  Future<void> _load({bool silent = false}) async {
    final seq = ++_loadSeq;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final list = await widget.appState.repository.listSubscriptions();
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _items = list;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      if (!silent) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  Future<void> _refreshDetection() async {
    setState(() => _refreshing = true);
    try {
      final count = await widget.appState.repository.refreshSubscriptions();
      await widget.appState.refreshAll();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count == 0
                ? 'No new recurring payments found'
                : 'Found $count recurring payment${count == 1 ? '' : 's'}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Detection failed: $e')));
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _setStatus(int id, String status) async {
    try {
      await widget.appState.repository.setSubscriptionStatus(id, status);
      await widget.appState.refreshAll();
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update subscription: $e')),
      );
    }
  }

  Future<void> _openEditor([SubscriptionDto? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _SubscriptionEditorSheet(
        appState: widget.appState,
        existing: existing,
      ),
    );
    if (saved == true) {
      await widget.appState.refreshAll();
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final masked = widget.appState.balanceMasked;
        final candidates = _items
            .where((s) => s.status == 'candidate')
            .toList();
        final tracked = _items
            .where((s) => s.status == 'active' || s.status == 'paused')
            .toList();
        final monthlyTotalMinor = _items
            .where((s) => s.status == 'active')
            .fold<int>(0, (sum, s) => sum + s.monthlyEquivalentMinor);

        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 112),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 14, 14, 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Monthly total',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh detection',
                            visualDensity: VisualDensity.compact,
                            onPressed: _refreshing ? null : _refreshDetection,
                            icon: const Icon(Icons.refresh_rounded, size: 22),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          Expanded(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: MoneyText(
                                monthlyTotalMinor,
                                masked: masked,
                                style: theme.textTheme.headlineMedium,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 44),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                            ),
                            onPressed: () => _openEditor(),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Add'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Text(_error!, style: TextStyle(color: scheme.error)),
                )
              else ...[
                if (candidates.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 10),
                    child: Text(
                      'Found automatically',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  for (var i = 0; i < candidates.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    _CandidateCard(
                      sub: candidates[i],
                      categories: widget.appState.categories,
                      masked: masked,
                      onTrack: () => _setStatus(candidates[i].id, 'active'),
                      onDismiss: () =>
                          _setStatus(candidates[i].id, 'dismissed'),
                    ),
                  ],
                ],
                const SizedBox(height: 22),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 10),
                  child: Text('Tracked', style: theme.textTheme.titleMedium),
                ),
                if (tracked.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'No tracked subscriptions yet.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                else
                  Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < tracked.length; i++) ...[
                          if (i > 0) const Divider(indent: 72),
                          _TrackedSubRow(
                            sub: tracked[i],
                            categories: widget.appState.categories,
                            masked: masked,
                            onTogglePause: () => _setStatus(
                              tracked[i].id,
                              tracked[i].status == 'paused'
                                  ? 'active'
                                  : 'paused',
                            ),
                            onEdit: () => _openEditor(tracked[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _CandidateCard extends StatelessWidget {
  const _CandidateCard({
    required this.sub,
    required this.categories,
    required this.masked,
    required this.onTrack,
    required this.onDismiss,
  });

  final SubscriptionDto sub;
  final List<CategoryDto> categories;
  final bool masked;
  final VoidCallback onTrack;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SubscriptionBadge(sub: sub, categories: categories),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sub.displayName,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        _cadenceLabel(sub.cadence),
                        style: theme.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 150),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: MoneyText(
                      sub.amountMinor,
                      masked: masked,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: onDismiss,
                    child: const Text('Dismiss'),
                  ),
                  FilledButton.tonal(
                    onPressed: onTrack,
                    child: const Text('Track'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrackedSubRow extends StatelessWidget {
  const _TrackedSubRow({
    required this.sub,
    required this.categories,
    required this.masked,
    required this.onTogglePause,
    required this.onEdit,
  });

  final SubscriptionDto sub;
  final List<CategoryDto> categories;
  final bool masked;
  final VoidCallback onTogglePause;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final paused = sub.status == 'paused';
    final renewalText = paused ? 'Paused' : _renewalLabel(sub.nextDueAtMs);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        children: [
          Row(
            children: [
              Opacity(
                opacity: paused ? 0.55 : 1.0,
                child: SubscriptionBadge(sub: sub, categories: categories),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sub.displayName,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: paused
                            ? scheme.onSurfaceVariant
                            : scheme.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      renewalText == null
                          ? _cadenceLabel(sub.cadence)
                          : '${_cadenceLabel(sub.cadence)} · $renewalText',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: renewalText == 'Overdue'
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: MoneyText(
                    sub.amountMinor,
                    masked: masked,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: paused
                          ? scheme.onSurfaceVariant
                          : scheme.onSurface,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              IconButton(
                tooltip: paused ? 'Resume' : 'Pause',
                icon: Icon(
                  paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  size: 20,
                ),
                onPressed: onTogglePause,
              ),
              IconButton(
                tooltip: 'Edit subscription',
                icon: const Icon(Icons.edit_outlined, size: 20),
                onPressed: onEdit,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _cadenceLabel(String cadence) => switch (cadence) {
  'weekly' => 'Weekly',
  'monthly' => 'Monthly',
  'quarterly' => 'Quarterly',
  'yearly' => 'Yearly',
  _ => cadence,
};

String? _renewalLabel(int? nextDueAtMs) {
  if (nextDueAtMs == null) return null;
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final due = DateTime.fromMillisecondsSinceEpoch(nextDueAtMs);
  final dueDay = DateTime(due.year, due.month, due.day);
  final days = dueDay.difference(today).inDays;
  if (days < 0) return 'Overdue';
  if (days == 0) return 'Due today';
  if (days == 1) return 'Renews tomorrow';
  return 'Renews in $days days';
}

class _SubscriptionEditorSheet extends StatefulWidget {
  const _SubscriptionEditorSheet({required this.appState, this.existing});

  final AppState appState;
  final SubscriptionDto? existing;

  @override
  State<_SubscriptionEditorSheet> createState() =>
      _SubscriptionEditorSheetState();
}

class _SubscriptionEditorSheetState extends State<_SubscriptionEditorSheet> {
  late TextEditingController _nameController;
  late TextEditingController _amountController;
  late String _cadence;
  DateTime? _nextDue;
  int? _accountId;
  int? _categoryId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.displayName ?? '');
    _amountController = TextEditingController(
      text: existing == null ? '' : formatMinorInput(existing.amountMinor),
    );
    _cadence = existing?.cadence ?? 'monthly';
    _nextDue = existing?.nextDueAtMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(existing!.nextDueAtMs!);
    _accountId = existing?.accountId;
    _categoryId = existing?.categoryId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _pickNextDue() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _nextDue ?? DateTime.now().add(const Duration(days: 30)),
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() => _nextDue = picked);
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Name is required.');
      return;
    }
    final amountMinor = parseLkrMinor(_amountController.text);
    if (amountMinor == null || amountMinor <= 0) {
      setState(() => _error = 'Enter a valid LKR amount greater than 0.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final existing = widget.existing;
      await widget.appState.repository.upsertSubscription(
        SubscriptionUpsertDto(
          id: existing?.id,
          merchantKey: existing?.merchantKey ?? name.toLowerCase(),
          displayName: name,
          amountMinor: amountMinor,
          cadence: _cadence,
          nextDueAtMs: _nextDue?.millisecondsSinceEpoch,
          accountId: _accountId,
          categoryId: _categoryId,
          status: existing?.status ?? 'active',
          lastPaidAtMs: existing?.lastPaidAtMs,
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final accounts = widget.appState.accounts
        .where((a) => !a.isArchived)
        .toList();
    final selectedAccountId = _accountId;
    final accountOptions = <AppPickerOption<int?>>[
      AppPickerOption<int?>(
        value: null,
        label: 'Any',
        leading: EntityBadge(
          visual: BadgeVisual(
            icon: Icons.account_balance_wallet_rounded,
            color: scheme.onSurfaceVariant,
          ),
          size: 28,
        ),
      ),
      for (final acc in accounts)
        AppPickerOption<int?>(
          value: acc.id,
          label: formatAccountCompact(acc),
          subtitle: formatAccountTypeLabel(acc.accountType),
          leading: AccountBadge(account: acc, size: 28),
        ),
    ];
    if (selectedAccountId != null &&
        !accounts.any((a) => a.id == selectedAccountId)) {
      AccountDto? archived;
      for (final a in widget.appState.accounts) {
        if (a.id == selectedAccountId) {
          archived = a;
          break;
        }
      }
      accountOptions.add(
        AppPickerOption<int?>(
          value: selectedAccountId,
          label: archived != null
              ? formatAccountTitle(archived)
              : 'Archived account #$selectedAccountId',
          subtitle: archived != null ? formatAccountSubtitle(archived) : null,
        ),
      );
    }
    final selectedCategoryId = _categoryId;
    final categoryOptions = <AppPickerOption<int?>>[
      AppPickerOption<int?>(
        value: null,
        label: 'None',
        leading: EntityBadge(
          visual: BadgeVisual(
            icon: Icons.label_outline_rounded,
            color: scheme.onSurfaceVariant,
          ),
          size: 28,
        ),
      ),
      for (final cat in widget.appState.categories)
        AppPickerOption<int?>(
          value: cat.id,
          label: cat.name,
          leading: CategoryBadge(category: cat, size: 28),
        ),
    ];
    if (selectedCategoryId != null &&
        !widget.appState.categories.any((c) => c.id == selectedCategoryId)) {
      categoryOptions.add(
        AppPickerOption<int?>(
          value: selectedCategoryId,
          label: 'Category #$selectedCategoryId',
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: ClipRect(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.existing == null
                          ? 'Add subscription'
                          : 'Edit subscription',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    const AppFieldLabel('Service or merchant'),
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        hintText: 'e.g. Netflix',
                      ),
                    ),
                    const SizedBox(height: 14),
                    const AppFieldLabel('Amount (LKR)'),
                    TextField(
                      controller: _amountController,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        hintText: '0.00',
                        prefixIcon: AppCurrencyPrefix(),
                        prefixIconConstraints: BoxConstraints(
                          minWidth: 0,
                          minHeight: 0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    AppPickerField<String>(
                      label: 'Repeats',
                      sheetTitle: 'Billing cycle',
                      value: _cadence,
                      options: const [
                        AppPickerOption(value: 'weekly', label: 'Weekly'),
                        AppPickerOption(value: 'monthly', label: 'Monthly'),
                        AppPickerOption(
                          value: 'quarterly',
                          label: 'Quarterly',
                        ),
                        AppPickerOption(value: 'yearly', label: 'Yearly'),
                      ],
                      onChanged: (v) => setState(() => _cadence = v),
                    ),
                    const SizedBox(height: 14),
                    AppPickerField<int?>(
                      label: 'Account (optional)',
                      sheetTitle: 'Select account',
                      value: _accountId,
                      options: accountOptions,
                      onChanged: (v) => setState(() => _accountId = v),
                    ),
                    const SizedBox(height: 14),
                    AppPickerField<int?>(
                      label: 'Category (optional)',
                      sheetTitle: 'Select category',
                      value: _categoryId,
                      options: categoryOptions,
                      onChanged: (v) => setState(() => _categoryId = v),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _pickNextDue,
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 18,
                            ),
                            label: Text(
                              _nextDue == null
                                  ? 'Next due date (optional)'
                                  : formatShortDate(
                                      _nextDue!.millisecondsSinceEpoch,
                                    ),
                            ),
                          ),
                        ),
                        if (_nextDue != null)
                          IconButton(
                            tooltip: 'Clear date',
                            onPressed: () => setState(() => _nextDue = null),
                            icon: const Icon(Icons.close_rounded, size: 20),
                          ),
                      ],
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        style: TextStyle(color: scheme.error),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          ColoredBox(
            color: scheme.surface,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving...' : 'Save'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
