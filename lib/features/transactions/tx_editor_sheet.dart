import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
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
      text: existing == null ? '' : formatMinorInput(existing.amountMinor),
    );
    _merchantController = TextEditingController(text: existing?.merchant ?? '');
    _notesController = TextEditingController(text: existing?.notes ?? '');
    _occurredAt = existing == null
        ? DateTime.now()
        : DateTime.fromMillisecondsSinceEpoch(existing.occurredAtMs);
    _categoryId = existing?.categoryId;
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
    if (_saveMerchantRule && _categoryId == null) {
      setState(() => _error = 'Pick a category to save an auto-sort rule.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });

    final notes = _notesController.text.trim();
    try {
      final existing = widget.existing;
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
        await widget.appState.repository.updateTransaction(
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
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final existing = widget.existing;

    final accounts = widget.appState.accounts
        .where((a) => !a.isArchived)
        .toList();
    final hasExistingAccount =
        existing != null && accounts.any((a) => a.id == existing.accountId);
    final accountItems = <DropdownMenuItem<int>>[
      for (final a in accounts)
        DropdownMenuItem(
          value: a.id,
          child: Row(
            children: [
              AccountBadge(account: a, size: 26),
              const SizedBox(width: 10),
              Expanded(child: Text(a.name, overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      if (existing != null && !hasExistingAccount)
        DropdownMenuItem(
          value: existing.accountId,
          child: Text(existing.accountName, overflow: TextOverflow.ellipsis),
        ),
    ];

    final merchantLabel = _merchantController.text.trim().isEmpty
        ? 'this place'
        : _merchantController.text.trim();

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _isEditing ? 'Edit transaction' : 'Add transaction',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  if (_isTransfer)
                    Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Text(
                        'Transfer · Unlink the pair in Activity to change type.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(
                          value: 'expense',
                          label: Text('Expense'),
                          icon: Icon(Icons.south_west_rounded, size: 18),
                        ),
                        ButtonSegment(
                          value: 'income',
                          label: Text('Income'),
                          icon: Icon(Icons.north_east_rounded, size: 18),
                        ),
                      ],
                      selected: {_direction},
                      onSelectionChanged: (selection) {
                        setState(() => _direction = selection.first);
                      },
                    ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const Key('tx_amount_field'),
                    controller: _amountController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: theme.textTheme.titleLarge,
                    decoration: const InputDecoration(
                      labelText: 'Amount (LKR)',
                      prefixText: 'Rs. ',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    key: const Key('tx_merchant_field'),
                    controller: _merchantController,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Place or merchant',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    initialValue: _accountId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Account'),
                    items: accountItems,
                    onChanged: (value) => setState(() => _accountId = value),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int?>(
                    initialValue: _categoryId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Category'),
                    items: [
                      const DropdownMenuItem<int?>(
                        value: null,
                        child: Text('Uncategorized'),
                      ),
                      for (final cat in widget.appState.categories)
                        DropdownMenuItem<int?>(
                          value: cat.id,
                          child: Row(
                            children: [
                              CategoryBadge(category: cat, size: 26),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  cat.name,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_categoryId != null &&
                          !widget.appState.categories.any(
                            (c) => c.id == _categoryId,
                          ))
                        DropdownMenuItem<int?>(
                          value: _categoryId,
                          child: Text(
                            existing?.categoryName.isNotEmpty == true
                                ? existing!.categoryName
                                : 'Category #$_categoryId',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      _categoryId = value;
                      if (value == null) {
                        _saveMerchantRule = false;
                      }
                    }),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(
                      'Date: ${formatShortDate(_occurredAt.millisecondsSinceEpoch)}',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _notesController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notes (optional)',
                    ),
                  ),
                  if (_isEditing) ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Always sort "$merchantLabel" this way'),
                      subtitle: Text(
                        _categoryId == null
                            ? 'Choose a category above to enable'
                            : 'Saves a rule so future bank SMS are sorted automatically',
                      ),
                      value: _saveMerchantRule,
                      onChanged: _categoryId == null
                          ? null
                          : (v) => setState(() => _saveMerchantRule = v),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Exclude from totals & budgets'),
                      value: _isExcluded,
                      onChanged: (v) => setState(() => _isExcluded = v),
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 8),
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
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
            child: Row(
              children: [
                if (_isEditing) ...[
                  TextButton(
                    onPressed: _saving ? null : _confirmDelete,
                    style: TextButton.styleFrom(foregroundColor: scheme.error),
                    child: const Text('Delete'),
                  ),
                  const Spacer(),
                ] else
                  const Spacer(),
                FilledButton(
                  key: const Key('tx_save_button'),
                  onPressed: _saving ? null : _save,
                  child: Text(_saving ? 'Saving...' : 'Save'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
