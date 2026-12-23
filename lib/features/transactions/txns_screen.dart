import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import '../../theme/money_text.dart';
import 'tx_editor_sheet.dart';

enum _DateRangePreset {
  all('All dates'),
  thisMonth('This month'),
  last30Days('Last 30 days');

  const _DateRangePreset(this.label);
  final String label;
}

class _DayGroup {
  const _DayGroup({required this.label, required this.items});

  final String label;
  final List<LedgerRowDto> items;
}

/// Searchable, filterable activity feed grouped by day with merchant/category badges.
class TxnsScreen extends StatefulWidget {
  const TxnsScreen({
    super.key,
    required this.appState,
    this.initialAccountId,
    this.onInitialAccountIdConsumed,
  });

  final AppState appState;
  final int? initialAccountId;
  final VoidCallback? onInitialAccountIdConsumed;

  @override
  State<TxnsScreen> createState() => _TxnsScreenState();
}

class _TxnsScreenState extends State<TxnsScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  int? _accountId;
  int? _categoryId;
  String? _direction;
  bool _uncategorizedOnly = false;
  _DateRangePreset _datePreset = _DateRangePreset.all;
  String _searchQuery = '';

  List<LedgerRowDto> _rows = const [];
  bool _loading = true;
  bool _exporting = false;
  String? _error;
  HomeSummaryDto? _lastObservedSummary;

  @override
  void initState() {
    super.initState();
    _accountId = widget.initialAccountId;
    _lastObservedSummary = widget.appState.homeSummary;
    widget.appState.addListener(_onAppStateChanged);
    _load();
    if (widget.initialAccountId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onInitialAccountIdConsumed?.call();
      });
    }
  }

  @override
  void didUpdateWidget(covariant TxnsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appState != widget.appState) {
      oldWidget.appState.removeListener(_onAppStateChanged);
      widget.appState.addListener(_onAppStateChanged);
      _lastObservedSummary = widget.appState.homeSummary;
    }
    if (widget.initialAccountId != null &&
        widget.initialAccountId != oldWidget.initialAccountId) {
      setState(() {
        _accountId = widget.initialAccountId;
      });
      _load();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onInitialAccountIdConsumed?.call();
      });
    }
  }

  @override
  void dispose() {
    widget.appState.removeListener(_onAppStateChanged);
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onAppStateChanged() {
    if (!identical(_lastObservedSummary, widget.appState.homeSummary)) {
      _lastObservedSummary = widget.appState.homeSummary;
      _load();
    }
  }

  bool get _hasActiveFilters =>
      _accountId != null ||
      _categoryId != null ||
      _direction != null ||
      _uncategorizedOnly ||
      _datePreset != _DateRangePreset.all ||
      _searchQuery.isNotEmpty;

  LedgerFilterDto _buildFilter() {
    final now = DateTime.now();
    int? fromMs;
    int? toMs;
    switch (_datePreset) {
      case _DateRangePreset.all:
        break;
      case _DateRangePreset.thisMonth:
        final start = DateTime(now.year, now.month, 1);
        final end = DateTime(
          now.year,
          now.month + 1,
          1,
        ).subtract(const Duration(milliseconds: 1));
        fromMs = start.millisecondsSinceEpoch;
        toMs = end.millisecondsSinceEpoch;
      case _DateRangePreset.last30Days:
        fromMs = now.subtract(const Duration(days: 30)).millisecondsSinceEpoch;
        toMs = now.millisecondsSinceEpoch;
    }
    return LedgerFilterDto(
      accountId: _accountId,
      categoryId: _categoryId,
      direction: _direction,
      search: _searchQuery.isEmpty ? null : _searchQuery,
      fromMs: fromMs,
      toMs: toMs,
      uncategorizedOnly: _uncategorizedOnly,
      limit: null,
      offset: null,
    );
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await widget.appState.repository.queryTransactions(
        _buildFilter(),
      );
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      final trimmed = value.trim();
      if (trimmed == _searchQuery) return;
      setState(() => _searchQuery = trimmed);
      _load();
    });
  }

  void _submitSearch(String value) {
    _searchDebounce?.cancel();
    setState(() => _searchQuery = value.trim());
    _load();
  }

  void _clearFilters() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _accountId = null;
      _categoryId = null;
      _direction = null;
      _uncategorizedOnly = false;
      _datePreset = _DateRangePreset.all;
      _searchQuery = '';
    });
    _load();
  }

  Future<void> _pickAccount() async {
    final chosen = await showModalBottomSheet<int?>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            ListTile(
              leading: EntityBadge(
                visual: BadgeVisual(
                  icon: Icons.account_balance_wallet_rounded,
                  color: Theme.of(sheetContext).colorScheme.primary,
                ),
                size: 38,
              ),
              title: const Text('All accounts'),
              selected: _accountId == null,
              onTap: () => Navigator.of(sheetContext).pop(-1),
            ),
            for (final acc in widget.appState.accounts.where(
              (a) => !a.isArchived,
            ))
              ListTile(
                leading: AccountBadge(account: acc, size: 38),
                title: Text(acc.name),
                subtitle: acc.accountHint == null
                    ? null
                    : Text('••${acc.accountHint}'),
                selected: _accountId == acc.id,
                onTap: () => Navigator.of(sheetContext).pop(acc.id),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _accountId = chosen == -1 ? null : chosen);
    _load();
  }

  Future<void> _pickCategory() async {
    final chosen = await showModalBottomSheet<int?>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            ListTile(
              leading: EntityBadge(
                visual: BadgeVisual(
                  icon: Icons.category_rounded,
                  color: Theme.of(sheetContext).colorScheme.primary,
                ),
                size: 38,
              ),
              title: const Text('All categories'),
              selected: _categoryId == null,
              onTap: () => Navigator.of(sheetContext).pop(-1),
            ),
            for (final cat in widget.appState.categories)
              ListTile(
                leading: CategoryBadge(category: cat, size: 38),
                title: Text(cat.name),
                selected: _categoryId == cat.id,
                onTap: () => Navigator.of(sheetContext).pop(cat.id),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() {
      _categoryId = chosen == -1 ? null : chosen;
      if (_categoryId != null) _uncategorizedOnly = false;
    });
    _load();
  }

  Future<void> _pickDateRange() async {
    final chosen = await showModalBottomSheet<_DateRangePreset>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            for (final preset in _DateRangePreset.values)
              ListTile(
                leading: const Icon(Icons.date_range_rounded),
                title: Text(preset.label),
                selected: _datePreset == preset,
                onTap: () => Navigator.of(sheetContext).pop(preset),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    setState(() => _datePreset = chosen);
    _load();
  }

  Future<void> _exportCsv() async {
    setState(() => _exporting = true);
    try {
      final csv = await widget.appState.repository.exportCsv(_buildFilter());
      final now = DateTime.now();
      final dateStamp =
          '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final filename = 'moneyyyy-transactions-$dateStamp.csv';
      final saved = await widget.appState.repository.saveCsvWithPicker(
        filename,
        csv,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(saved ? 'Saved $filename' : 'Export cancelled'),
          action: SnackBarAction(
            label: 'Share',
            onPressed: () {
              _shareCsv(filename, csv);
            },
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('CSV export failed: $e')));
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _shareCsv(String filename, String csv) async {
    try {
      await widget.appState.repository.shareCsv(filename, csv);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('CSV share failed: $e')));
    }
  }

  Future<void> _unlinkTransfer(String pairId) async {
    try {
      await widget.appState.repository.unlinkTransfer(pairId);
      await widget.appState.refreshAll();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Transfer pair unlinked')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Could not unlink transfer: $e')));
    }
  }

  Future<void> _openEditor([LedgerRowDto? existing]) async {
    final changed = await TxEditorSheet.show(
      context,
      appState: widget.appState,
      existing: existing,
    );
    if (changed) {
      await _load();
    }
  }

  String _accountLabel() {
    if (_accountId == null) return 'Account';
    for (final a in widget.appState.accounts) {
      if (a.id == _accountId) return a.name;
    }
    return 'Account';
  }

  String _categoryLabel() {
    if (_categoryId == null) return 'Category';
    for (final c in widget.appState.categories) {
      if (c.id == _categoryId) return c.name;
    }
    return 'Category';
  }

  List<_DayGroup> _groupByDay(List<LedgerRowDto> rows) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final groups = <_DayGroup>[];
    String? currentLabel;
    List<LedgerRowDto>? currentItems;

    for (final row in rows) {
      final dt = DateTime.fromMillisecondsSinceEpoch(row.occurredAtMs);
      final day = DateTime(dt.year, dt.month, dt.day);
      final label = day == today
          ? 'Today'
          : (day == yesterday ? 'Yesterday' : formatShortDate(row.occurredAtMs));
      if (label != currentLabel) {
        currentLabel = label;
        currentItems = [row];
        groups.add(_DayGroup(label: label, items: currentItems));
      } else {
        currentItems!.add(row);
      }
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final masked = widget.appState.balanceMasked;
        final dayGroups = _groupByDay(_rows);

        return Column(
          children: [
            AppBar(
              title: const Text('Activity'),
              actions: [
                TextButton.icon(
                  onPressed: _exporting ? null : _exportCsv,
                  icon: const Icon(Icons.file_download_outlined, size: 20),
                  label: const Text('Export'),
                ),
                IconButton(
                  tooltip: 'Add transaction',
                  icon: const Icon(Icons.add_rounded),
                  onPressed: () => _openEditor(),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 4, 18, 10),
              child: TextField(
                controller: _searchController,
                onChanged: _onSearchChanged,
                onSubmitted: _submitSearch,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search places or notes',
                  prefixIcon: const Icon(Icons.search_rounded, size: 22),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          icon: const Icon(Icons.close_rounded, size: 20),
                          onPressed: () {
                            _searchController.clear();
                            _submitSearch('');
                          },
                        ),
                ),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
              child: Row(
                children: [
                  ActionChip(
                    avatar: const Icon(
                      Icons.account_balance_outlined,
                      size: 18,
                    ),
                    label: Text(_accountLabel()),
                    onPressed: _pickAccount,
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.category_outlined, size: 18),
                    label: Text(_categoryLabel()),
                    onPressed: _pickCategory,
                  ),
                  const SizedBox(width: 8),
                  for (final entry in const <(String?, String)>[
                    (null, 'All'),
                    ('expense', 'Spent'),
                    ('income', 'Income'),
                    ('transfer', 'Transfers'),
                  ]) ...[
                    ChoiceChip(
                      label: Text(entry.$2),
                      selected: _direction == entry.$1,
                      onSelected: (_) {
                        setState(() => _direction = entry.$1);
                        _load();
                      },
                    ),
                    const SizedBox(width: 8),
                  ],
                  FilterChip(
                    label: const Text('Needs category'),
                    selected: _uncategorizedOnly,
                    onSelected: (selected) {
                      setState(() {
                        _uncategorizedOnly = selected;
                        if (selected) _categoryId = null;
                      });
                      _load();
                    },
                  ),
                  const SizedBox(width: 8),
                  ActionChip(
                    avatar: const Icon(Icons.date_range_outlined, size: 18),
                    label: Text(_datePreset.label),
                    onPressed: _pickDateRange,
                  ),
                  if (_hasActiveFilters) ...[
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _clearFilters,
                      child: const Text('Clear'),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _error!,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.error,
                          ),
                        ),
                      ),
                    )
                  : _rows.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _hasActiveFilters
                              ? 'No matching transactions.'
                              : 'No transactions yet.',
                          style: theme.textTheme.bodyLarge?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 28),
                        itemCount: dayGroups.length,
                        itemBuilder: (context, groupIndex) {
                          final group = dayGroups[groupIndex];
                          return Padding(
                            padding: EdgeInsets.only(
                              top: groupIndex == 0 ? 4 : 18,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(
                                    left: 4,
                                    bottom: 8,
                                  ),
                                  child: Text(
                                    group.label,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                Card(
                                  child: Column(
                                    children: [
                                      for (
                                        var i = 0;
                                        i < group.items.length;
                                        i++
                                      ) ...[
                                        if (i > 0) const Divider(indent: 72),
                                        _TransactionRow(
                                          tx: group.items[i],
                                          categories:
                                              widget.appState.categories,
                                          masked: masked,
                                          onTap: () =>
                                              _openEditor(group.items[i]),
                                          onUnlinkTransfer:
                                              group.items[i].transferPairId ==
                                                  null
                                              ? null
                                              : () => _unlinkTransfer(
                                                  group
                                                      .items[i]
                                                      .transferPairId!,
                                                ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _TransactionRow extends StatelessWidget {
  const _TransactionRow({
    required this.tx,
    required this.categories,
    required this.masked,
    required this.onTap,
    this.onUnlinkTransfer,
  });

  final LedgerRowDto tx;
  final List<CategoryDto> categories;
  final bool masked;
  final VoidCallback onTap;
  final VoidCallback? onUnlinkTransfer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TransactionBadge(tx: tx, categories: categories),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tx.merchant,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${tx.categoryName} · ${tx.accountName}'
                        '${tx.isExcluded ? ' · Excluded' : ''}',
                        style: theme.textTheme.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  flex: 2,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: MoneyText(
                        signedTxMinor(tx),
                        signed: tx.direction != 'transfer',
                        masked: masked,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: tx.direction == 'income'
                              ? semantic.positive
                              : scheme.onSurface,
                        ),
                        maxLines: 1,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (tx.transferPairId != null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 56),
                child: Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Transfer',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    if (onUnlinkTransfer != null)
                      TextButton(
                        onPressed: onUnlinkTransfer,
                        child: const Text('Unlink'),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
