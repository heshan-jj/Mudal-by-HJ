import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show Int64List;
import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_controls.dart';
import '../../theme/app_theme.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import '../../theme/money_text.dart';

/// Budgets progress list with warm cards, category badges, and editor sheets.
class BudgetsView extends StatefulWidget {
  const BudgetsView({super.key, required this.appState});

  final AppState appState;

  @override
  State<BudgetsView> createState() => _BudgetsViewState();
}

class _BudgetsViewState extends State<BudgetsView> {
  HomeSummaryDto? _lastSummary;
  int _loadSeq = 0;
  List<BudgetProgressDto> _budgets = const [];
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
  void didUpdateWidget(covariant BudgetsView oldWidget) {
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
      final list = await widget.appState.repository.listBudgets(
        DateTime.now().millisecondsSinceEpoch,
      );
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _budgets = list;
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

  Future<void> _openEditor([BudgetProgressDto? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _BudgetEditorSheet(appState: widget.appState, existing: existing),
    );
    if (saved == true) {
      await widget.appState.refreshAll();
      await _load();
    }
  }

  Future<void> _confirmDelete(BudgetProgressDto budget) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete budget?'),
        content: Text('Remove "${budget.name}"?'),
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
      await widget.appState.repository.deleteBudget(budget.budgetId);
      await widget.appState.refreshAll();
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not delete budget: $e')));
    }
  }

  CategoryDto? _primaryCategory(BudgetProgressDto budget) {
    if (budget.categoryIds.isEmpty) return null;
    final firstId = budget.categoryIds.first.toInt();
    for (final cat in widget.appState.categories) {
      if (cat.id == firstId) return cat;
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
                        'Spending limits',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _openEditor(),
                    icon: const Icon(Icons.add_rounded, size: 20),
                    label: const Text('Add budget'),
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
              else if (_budgets.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Text(
                      'No budgets yet. Set a weekly, monthly, or one-off spending limit.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                for (var i = 0; i < _budgets.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  _BudgetCard(
                    budget: _budgets[i],
                    category: _primaryCategory(_budgets[i]),
                    masked: masked,
                    onEdit: () => _openEditor(_budgets[i]),
                    onDelete: () => _confirmDelete(_budgets[i]),
                  ),
                ],
            ],
          ),
        );
      },
    );
  }
}

class _BudgetCard extends StatelessWidget {
  const _BudgetCard({
    required this.budget,
    required this.category,
    required this.masked,
    required this.onEdit,
    required this.onDelete,
  });

  final BudgetProgressDto budget;
  final CategoryDto? category;
  final bool masked;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  String _periodLabel(String period) => switch (period) {
    'weekly' => 'Weekly',
    'monthly' => 'Monthly',
    'one_off' => 'One-off',
    _ => period,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);
    final ratio = budget.limitMinor <= 0
        ? 0.0
        : (budget.spentMinor / budget.limitMinor).clamp(0.0, 1.0);
    final paceLabel = budget.isOver
        ? 'Over budget'
        : (budget.paceRatio > 1.05 ? 'Spending fast' : 'On track');
    final paceColor = budget.isOver
        ? scheme.error
        : (budget.paceRatio > 1.05 ? semantic.warning : semantic.positive);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (category != null)
                  CategoryBadge(category: category!, size: 42)
                else
                  EntityBadge(
                    visual: BadgeVisual(
                      icon: Icons.pie_chart_rounded,
                      color: scheme.primary,
                    ),
                    size: 42,
                  ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        budget.name,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${_periodLabel(budget.period)} · $paceLabel',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: paceColor,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Edit budget',
                  icon: const Icon(Icons.edit_outlined, size: 20),
                  onPressed: onEdit,
                ),
                IconButton(
                  tooltip: 'Delete budget',
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  onPressed: onDelete,
                ),
              ],
            ),
            const SizedBox(height: 14),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 8,
                color: budget.isOver ? scheme.error : scheme.primary,
                backgroundColor: scheme.surfaceContainerHigh,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      MoneyText(
                        budget.spentMinor,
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
                        budget.limitMinor,
                        masked: masked,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Text(
                  budget.isOver
                      ? '${formatLkr(budget.remainingMinor.abs(), masked: masked)} over'
                      : '${formatLkr(budget.remainingMinor, masked: masked)} left',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: budget.isOver
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _BudgetEditorSheet extends StatefulWidget {
  const _BudgetEditorSheet({required this.appState, this.existing});

  final AppState appState;
  final BudgetProgressDto? existing;

  @override
  State<_BudgetEditorSheet> createState() => _BudgetEditorSheetState();
}

class _BudgetEditorSheetState extends State<_BudgetEditorSheet> {
  late TextEditingController _nameController;
  late TextEditingController _limitController;
  late String _period;
  late Set<int> _categoryIds;
  late Set<int> _accountIds;
  late DateTime _startDate;
  late DateTime _endDate;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _limitController = TextEditingController(
      text: existing == null ? '' : formatMinorInput(existing.limitMinor),
    );
    _period = existing?.period ?? 'monthly';
    _categoryIds = existing == null
        ? <int>{}
        : existing.categoryIds.map((id) => id.toInt()).toSet();
    _accountIds = existing == null
        ? <int>{}
        : existing.accountIds.map((id) => id.toInt()).toSet();
    final now = DateTime.now();
    _startDate = existing?.startAtMs == null
        ? DateTime(now.year, now.month, now.day)
        : DateTime.fromMillisecondsSinceEpoch(existing!.startAtMs!);
    _endDate = existing?.endAtMs == null
        ? _startDate.add(const Duration(days: 30))
        : DateTime.fromMillisecondsSinceEpoch(existing!.endAtMs!);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _limitController.dispose();
    super.dispose();
  }

  Future<void> _pickDate(bool isStart) async {
    final picked = await showDatePicker(
      context: context,
      initialDate: isStart ? _startDate : _endDate,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isStart) {
        _startDate = picked;
        if (_endDate.isBefore(_startDate)) _endDate = _startDate;
      } else {
        _endDate = picked;
      }
    });
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Budget name is required.');
      return;
    }
    final limitMinor = parseLkrMinor(_limitController.text);
    if (limitMinor == null || limitMinor <= 0) {
      setState(() => _error = 'Enter a valid LKR limit greater than 0.');
      return;
    }
    if (_period == 'one_off' && _endDate.isBefore(_startDate)) {
      setState(() => _error = 'End date must be on or after start date.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.appState.repository.upsertBudget(
        BudgetUpsertDto(
          id: widget.existing?.budgetId,
          name: name,
          period: _period,
          limitMinor: limitMinor,
          categoryIds: Int64List.fromList(_categoryIds.toList()),
          accountIds: Int64List.fromList(_accountIds.toList()),
          startAtMs: _period == 'one_off'
              ? _startDate.millisecondsSinceEpoch
              : null,
          endAtMs: _period == 'one_off'
              ? DateTime(
                  _endDate.year,
                  _endDate.month,
                  _endDate.day,
                  23,
                  59,
                  59,
                  999,
                ).millisecondsSinceEpoch
              : null,
          isEnabled: widget.existing?.isEnabled ?? true,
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

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: Stack(
              children: [
                ClipRect(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          widget.existing == null
                              ? 'Add budget'
                              : 'Edit budget',
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 16),
                        const AppFieldLabel('Budget name'),
                        TextField(
                          controller: _nameController,
                          decoration: const InputDecoration(
                            hintText: 'e.g. Groceries',
                          ),
                        ),
                        const SizedBox(height: 14),
                        const AppFieldLabel('Period'),
                        Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: SegmentedButton<String>(
                            showSelectedIcon: false,
                            segments: const [
                              ButtonSegment(
                                value: 'weekly',
                                label: Text('Weekly'),
                              ),
                              ButtonSegment(
                                value: 'monthly',
                                label: Text('Monthly'),
                              ),
                              ButtonSegment(
                                value: 'one_off',
                                label: Text('One-off'),
                              ),
                            ],
                            selected: {_period},
                            onSelectionChanged: (s) =>
                                setState(() => _period = s.first),
                            style: ButtonStyle(
                              minimumSize: const WidgetStatePropertyAll(
                                Size(0, 42),
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              side: const WidgetStatePropertyAll(
                                BorderSide.none,
                              ),
                              shape: WidgetStatePropertyAll(
                                RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              backgroundColor: WidgetStateProperty.resolveWith((
                                states,
                              ) {
                                if (states.contains(WidgetState.selected)) {
                                  return scheme.surface;
                                }
                                return Colors.transparent;
                              }),
                              foregroundColor: WidgetStateProperty.resolveWith((
                                states,
                              ) {
                                if (states.contains(WidgetState.selected)) {
                                  return scheme.primary;
                                }
                                return scheme.onSurfaceVariant;
                              }),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const AppFieldLabel('Spending limit (LKR)'),
                        TextField(
                          controller: _limitController,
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
                        if (_period == 'one_off') ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => _pickDate(true),
                                  child: Text(
                                    'Start: ${formatShortDate(_startDate.millisecondsSinceEpoch)}',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () => _pickDate(false),
                                  child: Text(
                                    'End: ${formatShortDate(_endDate.millisecondsSinceEpoch)}',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        if (widget.appState.categories.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Text(
                            'Categories (optional)',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final cat in widget.appState.categories)
                                FilterChip(
                                  label: Text(cat.name),
                                  selected: _categoryIds.contains(cat.id),
                                  onSelected: (selected) => setState(() {
                                    if (selected) {
                                      _categoryIds.add(cat.id);
                                    } else {
                                      _categoryIds.remove(cat.id);
                                    }
                                  }),
                                ),
                            ],
                          ),
                        ],
                        if (accounts.isNotEmpty) ...[
                          const SizedBox(height: 16),
                          Text(
                            'Accounts (optional)',
                            style: theme.textTheme.titleSmall,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final acc in accounts)
                                FilterChip(
                                  label: Text(formatAccountCompact(acc)),
                                  selected: _accountIds.contains(acc.id),
                                  onSelected: (selected) => setState(() {
                                    if (selected) {
                                      _accountIds.add(acc.id);
                                    } else {
                                      _accountIds.remove(acc.id);
                                    }
                                  }),
                                ),
                            ],
                          ),
                        ],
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
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 22,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            scheme.surface.withValues(alpha: 0.0),
                            scheme.surface,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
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
