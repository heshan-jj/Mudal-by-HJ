import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_controls.dart';
import '../../theme/app_theme.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import '../../theme/money_text.dart';

/// Modal bottom sheet for creating a manual transaction or editing an existing one.
class TxEditorSheet extends StatefulWidget {
  const TxEditorSheet({super.key, required this.appState, this.existing});

  final AppState appState;
  final LedgerRowDto? existing;

  static Future<bool> show(
    BuildContext context, {
    required AppState appState,
    LedgerRowDto? existing,
  }) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => TxEditorSheet(appState: appState, existing: existing),
    );
    return saved ?? false;
  }

  @override
  State<TxEditorSheet> createState() => _TxEditorSheetState();
}

class _TxEditorSheetState extends State<TxEditorSheet> {
  late String _direction;
  late TextEditingController _amountController;
  late TextEditingController _merchantController;
  late TextEditingController _notesController;
  late DateTime _occurredAt;
  int? _accountId;
  int? _categoryId;
  bool _isExcluded = false;
  bool _saveMerchantRule = false;
  bool _saving = false;
  String? _error;

  bool get _isEditing => widget.existing != null;
  bool get _isTransfer => widget.existing?.transferPairId != null;

  int? get _seededUncategorizedId {
    for (final cat in widget.appState.categories) {
      if (cat.name == 'Uncategorized') return cat.id;
    }
    return null;
  }

  bool _isUncategorized(int? categoryId) =>
      categoryId == null || categoryId == _seededUncategorizedId;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final rawDirection = existing?.direction ?? 'expense';
    _direction =
        (_isTransfer || rawDirection == 'expense' || rawDirection == 'income')
        ? rawDirection
        : 'expense';
    _amountController = TextEditingController(
      text: existing == null ? '' : formatMinorDisplay(existing.amountMinor),
    );
    _merchantController = TextEditingController(text: existing?.merchant ?? '');
    _notesController = TextEditingController(text: existing?.notes ?? '');
    _occurredAt = existing == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(existing.occurredAtMs);
    _categoryId = existing?.categoryId ?? _seededUncategorizedId;
    _isExcluded = existing?.isExcluded ?? false;

    final activeAccounts = widget.appState.accounts
        .where((a) => !a.isArchived)
        .toList();
    if (existing != null) {
      _accountId = existing.accountId;
    } else if (activeAccounts.isNotEmpty) {
      _accountId = activeAccounts.first.id;
    }
  }

  @override
  void dispose() {
    _amountController.dispose();
    _merchantController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _occurredAt,
      firstDate: DateTime(2000),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _occurredAt = DateTime(
        picked.year,
        picked.month,
        picked.day,
        _occurredAt.hour,
        _occurredAt.minute,
      );
    });
  }

  Future<void> _save() async {
    final amountMinor = parseLkrMinor(_amountController.text);
    if (amountMinor == null || amountMinor <= 0) {
      setState(() => _error = 'Enter a valid LKR amount greater than 0.');
      return;
    }
    final merchant = _merchantController.text.trim();
    if (merchant.isEmpty) {
      setState(() => _error = 'Enter a place or merchant name.');
      return;
    }
    final accountId = _accountId;
    if (accountId == null) {
      setState(() => _error = 'Select an account first.');
      return;
    }
    if (_saveMerchantRule && _isUncategorized(_categoryId)) {
      setState(() => _error = 'Pick a category to save an auto-sort rule.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final notes = _notesController.text.trim();
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final existing = widget.existing;
      TxUpdateResultDto? updateResult;
      if (existing == null) {
        await widget.appState.repository.upsertManualTransaction(
          ManualTxInputDto(
            accountId: accountId,
            direction: _direction,
            amountMinor: amountMinor,
            merchant: merchant,
            categoryId: _categoryId,
            labels: const [],
            occurredAtMs: _occurredAt.millisecondsSinceEpoch,
            notes: notes.isEmpty ? null : notes,
            isExcluded: _isExcluded,
          ),
        );
      } else {
        if (_saveMerchantRule) {
          final preview = await widget.appState.repository
              .previewMerchantRuleMatches(
                txId: existing.id,
                direction: _direction,
                categoryId: _categoryId,
                merchant: merchant,
              );
          if (!mounted) return;
          if (preview.updatedCount > 0) {
            final count = preview.updatedCount;
            final blocked = preview.blockedByRuleName;
            final confirmed = await showDialog<bool>(
              context: context,
              builder: (dialogContext) => AlertDialog(
                title: Text(
                  'Update $count matching transaction${count == 1 ? '' : 's'}?',
                ),
                content: Text(
                  blocked != null
                      ? 'Higher-priority rule "$blocked" takes precedence on matching rows, '
                            'so $count other transaction${count == 1 ? '' : 's'} will follow that rule. '
                            'This transaction will keep your choice.'
                      : 'Also update $count other matching transaction${count == 1 ? '' : 's'}. '
                            'Manual edits, full-SMS matches, and linked transfers stay untouched.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: const Text('Save & update'),
                  ),
                ],
              ),
            );
            if (confirmed != true) {
              if (mounted) setState(() => _saving = false);
              return;
            }
          }
        }
        updateResult = await widget.appState.repository.updateTransaction(
          TxUpdateDto(
            id: existing.id,
            accountId: accountId,
            direction: _direction,
            amountMinor: amountMinor,
            merchant: merchant,
            categoryId: _categoryId,
            labels: existing.labels,
            occurredAtMs: _occurredAt.millisecondsSinceEpoch,
            notes: notes.isEmpty ? null : notes,
            isExcluded: _isExcluded,
            saveMerchantRule: _saveMerchantRule,
          ),
        );
      }
      await widget.appState.refreshAll();
      if (!mounted) return;
      Navigator.of(context).pop(true);
      if (updateResult != null && _saveMerchantRule && messenger != null) {
        final blocked = updateResult.blockedByRuleName;
        final updated = updateResult.updatedCount;
        if (blocked != null) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                'Rule saved, but higher-priority rule "$blocked" takes precedence',
              ),
            ),
          );
        } else if (updated > 0) {
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                'Rule saved · updated $updated other transaction${updated == 1 ? '' : 's'}',
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _confirmDelete() async {
    final existing = widget.existing;
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete transaction?'),
        content: Text(
          'Remove "${existing.merchant}" (${formatLkr(existing.amountMinor)}) '
          'from your activity?',
        ),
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
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.appState.repository.deleteTransaction(existing.id);
      await widget.appState.refreshAll();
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
    final semantic = AppSemanticColors.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final existing = widget.existing;
    final isIncome = _direction == 'income';
    final amountColor = isIncome ? semantic.positive : scheme.onSurface;
    final accounts = widget.appState.accounts
        .where((a) => !a.isArchived)
        .toList();
    final hasExistingAccount =
        existing != null && accounts.any((a) => a.id == existing.accountId);
    final accountOptions = <AppPickerOption<int>>[
      for (final a in accounts)
        AppPickerOption<int>(
          value: a.id,
          label: formatAccountCompact(a),
          subtitle: formatAccountTypeLabel(a.accountType),
          leading: AccountBadge(account: a, size: 28),
        ),
      if (existing != null && !hasExistingAccount)
        AppPickerOption<int>(
          value: existing.accountId,
          label: formatAccountNameString(existing.accountName),
          leading: EntityBadge(
            visual: BadgeVisual(
              icon: Icons.account_balance_rounded,
              color: scheme.primary,
            ),
            size: 28,
          ),
        ),
    ];

    final hasSeededUncat = _seededUncategorizedId != null;
    final categoryOptions = <AppPickerOption<int?>>[
      if (!hasSeededUncat)
        AppPickerOption<int?>(
          value: null,
          label: 'Uncategorized',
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
      if (_categoryId != null &&
          !widget.appState.categories.any((c) => c.id == _categoryId))
        AppPickerOption<int?>(
          value: _categoryId,
          label: existing?.categoryName.isNotEmpty == true
              ? existing!.categoryName
              : 'Category #$_categoryId',
          leading: EntityBadge(
            visual: BadgeVisual(
              icon: Icons.category_rounded,
              color: scheme.primary,
            ),
            size: 28,
          ),
        ),
    ];

    final merchantLabel = _merchantController.text.trim().isEmpty
        ? 'this place'
        : _merchantController.text.trim();

    const borderlessDecoration = InputDecoration(
      filled: false,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      isDense: true,
      contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 15),
    );
    const fieldLeadingConstraints = BoxConstraints(
      minWidth: 56,
      minHeight: 48,
    );

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: ClipRect(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _isEditing ? 'Edit transaction' : 'Add transaction',
                            style: theme.textTheme.titleLarge,
                          ),
                        ),
                        if (_isEditing)
                          IconButton(
                            tooltip: 'Delete transaction',
                            onPressed: _saving ? null : _confirmDelete,
                            icon: Icon(
                              Icons.delete_outline_rounded,
                              color: scheme.error,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_isTransfer)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.swap_horiz_rounded,
                              size: 18,
                              color: scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Transfer · Unlink the pair in Activity to change type.',
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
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
                              value: 'expense',
                              label: Text('Expense'),
                              icon: Icon(Icons.south_west_rounded, size: 17),
                            ),
                            ButtonSegment(
                              value: 'income',
                              label: Text('Income'),
                              icon: Icon(Icons.north_east_rounded, size: 17),
                            ),
                          ],
                          selected: {_direction},
                          onSelectionChanged: (selection) {
                            setState(() => _direction = selection.first);
                          },
                          style: ButtonStyle(
                            minimumSize: const WidgetStatePropertyAll(
                              Size(0, 42),
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            side: const WidgetStatePropertyAll(BorderSide.none),
                            shape: WidgetStatePropertyAll(
                              RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            backgroundColor: WidgetStateProperty.resolveWith((
                              states,
                            ) {
                              if (states.contains(WidgetState.selected)) {
                                return isIncome
                                    ? semantic.positive.withValues(alpha: 0.20)
                                    : scheme.primary.withValues(alpha: 0.20);
                              }
                              return Colors.transparent;
                            }),
                            foregroundColor: WidgetStateProperty.resolveWith((
                              states,
                            ) {
                              if (states.contains(WidgetState.selected)) {
                                return isIncome
                                    ? semantic.positive
                                    : scheme.primary;
                              }
                              return scheme.onSurfaceVariant;
                            }),
                          ),
                        ),
                      ),
                    const SizedBox(height: 18),
                    Center(
                      child: IntrinsicWidth(
                        child: TextField(
                          key: const Key('tx_amount_field'),
                          controller: _amountController,
                          textAlign: TextAlign.center,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          style: theme.textTheme.displayMedium?.copyWith(
                            color: amountColor,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            hintText: '0.00',
                            hintStyle: theme.textTheme.displayMedium?.copyWith(
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.4,
                              ),
                            ),
                            prefixText: 'Rs. ',
                            prefixStyle: theme.textTheme.titleLarge?.copyWith(
                              color: amountColor.withValues(alpha: 0.7),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Material(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(20),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          TextField(
                            key: const Key('tx_merchant_field'),
                            controller: _merchantController,
                            onChanged: (_) => setState(() {}),
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                            decoration: borderlessDecoration.copyWith(
                              hintText: 'Place or merchant',
                              contentPadding: const EdgeInsets.only(
                                right: 16,
                                top: 15,
                                bottom: 15,
                              ),
                              prefixIconConstraints: fieldLeadingConstraints,
                              prefixIcon: Icon(
                                Icons.storefront_outlined,
                                size: 20,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Divider(
                            height: 1,
                            indent: 56,
                            endIndent: 16,
                            color: theme.dividerColor,
                          ),
                          AppPickerField<int>(
                            sheetTitle: 'Select account',
                            value: _accountId,
                            options: accountOptions,
                            placeholder: 'Select account',
                            filled: false,
                            padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
                            onChanged: (value) =>
                                setState(() => _accountId = value),
                          ),
                          Divider(
                            height: 1,
                            indent: 56,
                            endIndent: 16,
                            color: theme.dividerColor,
                          ),
                          AppPickerField<int?>(
                            sheetTitle: 'Select category',
                            value: _categoryId,
                            options: categoryOptions,
                            placeholder: 'Uncategorized',
                            filled: false,
                            padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
                            onChanged: (value) => setState(() {
                              _categoryId = value;
                              if (_isUncategorized(value)) {
                                _saveMerchantRule = false;
                              }
                            }),
                          ),
                          Divider(
                            height: 1,
                            indent: 56,
                            endIndent: 16,
                            color: theme.dividerColor,
                          ),
                          InkWell(
                            onTap: _pickDate,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                18,
                                15,
                                16,
                                15,
                              ),
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 22,
                                    child: Icon(
                                      Icons.calendar_today_outlined,
                                      size: 19,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Text(
                                      'Date',
                                      style: theme.textTheme.bodyLarge
                                          ?.copyWith(
                                            color: scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ),
                                  Text(
                                    formatShortDate(
                                      _occurredAt.millisecondsSinceEpoch,
                                    ),
                                    style: theme.textTheme.bodyLarge?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  SizedBox(
                                    width: 22,
                                    child: Icon(
                                      Icons.chevron_right_rounded,
                                      size: 22,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Material(
                      color: scheme.surfaceContainerHigh,
                      borderRadius: BorderRadius.circular(18),
                      clipBehavior: Clip.antiAlias,
                      child: TextField(
                        controller: _notesController,
                        maxLines: 2,
                        minLines: 1,
                        decoration: borderlessDecoration.copyWith(
                          hintText: 'Add a note (optional)',
                          contentPadding: const EdgeInsets.only(
                            right: 16,
                            top: 15,
                            bottom: 15,
                          ),
                          prefixIconConstraints: fieldLeadingConstraints,
                          prefixIcon: Icon(
                            Icons.notes_rounded,
                            size: 20,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    if (_isEditing) ...[
                      const SizedBox(height: 12),
                      Material(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            SwitchListTile(
                              title: Text(
                                'Always sort "$merchantLabel"',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              subtitle: Text(
                                _isUncategorized(_categoryId)
                                    ? 'Pick a category above to enable'
                                    : 'Auto-categorize matching past & future transactions',
                                style: theme.textTheme.bodySmall,
                              ),
                              value: _saveMerchantRule,
                              onChanged: _isUncategorized(_categoryId)
                                  ? null
                                  : (v) =>
                                        setState(() => _saveMerchantRule = v),
                            ),
                            Divider(
                              height: 1,
                              indent: 16,
                              endIndent: 16,
                              color: theme.dividerColor,
                            ),
                            SwitchListTile(
                              title: Text(
                                'Exclude from totals & budgets',
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              value: _isExcluded,
                              onChanged: (v) => setState(() => _isExcluded = v),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.error,
                        ),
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
                  key: const Key('tx_save_button'),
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
