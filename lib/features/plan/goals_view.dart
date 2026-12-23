import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_controls.dart';
import '../../theme/app_theme.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import '../../theme/money_text.dart';

/// Savings goals list with warm cards, goal icon badges, and easy contributions.
class GoalsView extends StatefulWidget {
  const GoalsView({super.key, required this.appState});

  final AppState appState;

  @override
  State<GoalsView> createState() => _GoalsViewState();
}

class _GoalsViewState extends State<GoalsView> {
  HomeSummaryDto? _lastSummary;
  int _loadSeq = 0;
  List<GoalProgressDto> _goals = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _lastSummary = widget.appState.homeSummary;
    widget.appState.addListener(_onAppStateChanged);
    _load();
  }

  @override
  void didUpdateWidget(covariant GoalsView oldWidget) {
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
      final list = await widget.appState.repository.listGoals(
        DateTime.now().millisecondsSinceEpoch,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _goals = list;
        _loading = false;
        _error = null;
      });
      unawaited(widget.appState.syncWidgetSnapshot());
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

  Future<void> _openEditor([GoalProgressDto? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _GoalEditorSheet(appState: widget.appState, existing: existing),
    );
    if (saved == true) await _load();
  }

  Future<void> _contribute(GoalProgressDto goal) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ContributeDialog(appState: widget.appState, goal: goal),
    );
    if (saved == true) await _load();
  }

  Future<void> _confirmDelete(GoalProgressDto goal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete goal?'),
        content: Text('Remove "${goal.name}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.appState.repository.deleteGoal(goal.goalId);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not delete goal: $e')));
    }
  }

  String? _accountName(int? id) {
    if (id == null) return null;
    for (final a in widget.appState.accounts) {
      if (a.id == id) return formatAccountCompact(a);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final masked = widget.appState.balanceMasked;
        return RefreshIndicator(
          onRefresh: _load,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 112),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Text(
                        'Savings goals',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _openEditor(),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: const Text('Add goal'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Text(_error!, style: TextStyle(color: scheme.error))
              else if (_goals.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'No goals yet. Track an emergency fund or upcoming purchase.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                for (var i = 0; i < _goals.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _GoalCard(
                    goal: _goals[i],
                    masked: masked,
                    linkedAccountName: _accountName(_goals[i].linkedAccountId),
                    onContribute: () => _contribute(_goals[i]),
                    onEdit: () => _openEditor(_goals[i]),
                    onDelete: () => _confirmDelete(_goals[i]),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }
}

class _GoalCard extends StatelessWidget {
  const _GoalCard({
    required this.goal,
    required this.masked,
    this.linkedAccountName,
    required this.onContribute,
    required this.onEdit,
    required this.onDelete,
  });

  final GoalProgressDto goal;
  final bool masked;
  final String? linkedAccountName;
  final VoidCallback onContribute;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);
    final progress = (goal.percent / 100.0).clamp(0.0, 1.0);
    final pctLabel = goal.isCompleted ? 'Done' : '${goal.percent.round()}%';
    final accentColor = goal.isCompleted ? semantic.positive : scheme.primary;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                GoalBadge(goal: goal, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        goal.name,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (linkedAccountName != null)
                        Text(
                          'Linked to $linkedAccountName',
                          style: theme.textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: accentColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    pctLabel,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: accentColor,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Edit goal',
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  onPressed: onEdit,
                ),
                IconButton(
                  tooltip: 'Delete goal',
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  onPressed: onDelete,
                ),
              ],
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                color: accentColor,
                backgroundColor: scheme.surfaceContainerHigh,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 4,
              runSpacing: 2,
              children: [
                MoneyText(
                  goal.currentMinor,
                  masked: masked,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  ' of ',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                MoneyText(
                  goal.targetMinor,
                  masked: masked,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (goal.requiredMonthlyMinor != null)
                  Expanded(
                    child: Text(
                      'Save ${formatLkr(goal.requiredMonthlyMinor!, masked: masked)} / mo',
                      style: theme.textTheme.bodySmall,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  )
                else
                  const Spacer(),
                const SizedBox(width: 8),
                FilledButton.tonalIcon(
                  onPressed: onContribute,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Add money'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ContributeDialog extends StatefulWidget {
  const _ContributeDialog({required this.appState, required this.goal});

  final AppState appState;
  final GoalProgressDto goal;

  @override
  State<_ContributeDialog> createState() => _ContributeDialogState();
}

class _ContributeDialogState extends State<_ContributeDialog> {
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final minor = parseLkrMinor(_amountController.text);
    if (minor == null || minor <= 0) {
      setState(() => _error = 'Enter a valid amount greater than 0.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final note = _noteController.text.trim();
    try {
      await widget.appState.repository.addGoalContribution(
        goalId: widget.goal.goalId,
        amountMinor: minor,
        note: note.isEmpty ? null : note,
        createdAtMs: DateTime.now().millisecondsSinceEpoch,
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
    return AlertDialog(
      title: Text('Add money to ${widget.goal.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppFieldLabel('Amount (LKR)'),
          TextField(
            key: const Key('goal_contrib_amount'),
            controller: _amountController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(
              hintText: '0.00',
              prefixIcon: AppCurrencyPrefix(),
              prefixIconConstraints: BoxConstraints(minWidth: 0, minHeight: 0),
            ),
          ),
          const SizedBox(height: 14),
          const AppFieldLabel('Note (optional)'),
          TextField(
            controller: _noteController,
            decoration: const InputDecoration(hintText: 'Add a short note'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving...' : 'Save'),
        ),
      ],
    );
  }
}

class _GoalEditorSheet extends StatefulWidget {
  const _GoalEditorSheet({required this.appState, this.existing});

  final AppState appState;
  final GoalProgressDto? existing;

  @override
  State<_GoalEditorSheet> createState() => _GoalEditorSheetState();
}

class _GoalEditorSheetState extends State<_GoalEditorSheet> {
  late TextEditingController _nameController;
  late TextEditingController _targetController;
  late TextEditingController _currentController;
  DateTime? _targetDate;
  int? _linkedAccountId;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _targetController = TextEditingController(
      text: existing == null ? '' : formatMinorInput(existing.targetMinor),
    );
    _currentController = TextEditingController(
      text: existing == null ? '0.00' : formatMinorInput(existing.currentMinor),
    );
    _targetDate = existing?.targetDateMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(existing!.targetDateMs!);
    _linkedAccountId = existing?.linkedAccountId;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _targetController.dispose();
    _currentController.dispose();
    super.dispose();
  }

  Future<void> _pickTargetDate() async {
    final now = DateTime.now();
    final initial = _targetDate ?? now.add(const Duration(days: 180));
    final first = initial.isBefore(DateTime(2000)) ? initial : DateTime(2000);
    final last = initial.isAfter(DateTime(2100)) ? initial : DateTime(2100);
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (picked == null || !mounted) return;
    setState(() => _targetDate = picked);
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Goal name is required.');
      return;
    }
    final targetMinor = parseLkrMinor(_targetController.text);
    if (targetMinor == null || targetMinor <= 0) {
      setState(() => _error = 'Enter a valid target greater than 0.');
      return;
    }
    final currentMinor = parseLkrMinor(_currentController.text);
    if (currentMinor == null) {
      setState(() => _error = 'Enter a valid starting amount (0 or more).');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.appState.repository.upsertGoal(
        GoalUpsertDto(
          id: widget.existing?.goalId,
          name: name,
          targetMinor: targetMinor,
          currentMinor: currentMinor,
          targetDateMs: _targetDate?.millisecondsSinceEpoch,
          linkedAccountId: _linkedAccountId,
          isCompleted: currentMinor >= targetMinor,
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
    final linkedId = _linkedAccountId;
    final accountOptions = <AppPickerOption<int?>>[
      AppPickerOption<int?>(
        value: null,
        label: 'None',
        leading: EntityBadge(
          visual: BadgeVisual(
            icon: Icons.link_off_rounded,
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
    if (linkedId != null && !accounts.any((a) => a.id == linkedId)) {
      AccountDto? archived;
      for (final a in widget.appState.accounts) {
        if (a.id == linkedId) {
          archived = a;
          break;
        }
      }
      accountOptions.add(
        AppPickerOption<int?>(
          value: linkedId,
          label: archived != null
              ? formatAccountTitle(archived)
              : 'Archived account #$linkedId',
          subtitle: archived != null ? formatAccountSubtitle(archived) : null,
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
                      widget.existing == null ? 'Add goal' : 'Edit goal',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    const AppFieldLabel('Goal name'),
                    TextField(
                      controller: _nameController,
                      decoration: const InputDecoration(
                        hintText: 'e.g. Emergency fund',
                      ),
                    ),
                    const SizedBox(height: 14),
                    const AppFieldLabel('Target amount (LKR)'),
                    TextField(
                      controller: _targetController,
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
                    const AppFieldLabel('Saved so far (LKR)'),
                    TextField(
                      controller: _currentController,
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
                    AppPickerField<int?>(
                      label: 'Linked account (optional)',
                      sheetTitle: 'Linked account',
                      value: _linkedAccountId,
                      options: accountOptions,
                      onChanged: (v) => setState(() => _linkedAccountId = v),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _pickTargetDate,
                            icon: const Icon(
                              Icons.calendar_today_outlined,
                              size: 18,
                            ),
                            label: Text(
                              _targetDate == null
                                  ? 'Target date (optional)'
                                  : formatShortDate(
                                      _targetDate!.millisecondsSinceEpoch,
                                    ),
                            ),
                          ),
                        ),
                        if (_targetDate != null)
                          IconButton(
                            tooltip: 'Clear date',
                            onPressed: () => setState(() => _targetDate = null),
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
