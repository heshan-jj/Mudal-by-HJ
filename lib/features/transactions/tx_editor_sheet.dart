import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/money_text.dart';

const int _maxWholeRupees = 92233720368547758;
const List<String> _monthsShort = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
final RegExp _digitsOnly = RegExp(r'^[0-9]+$');
final RegExp _currencyPrefix = RegExp(r'^(rs\.?|lkr)\s*', caseSensitive: false);

/// Parses user-entered LKR text into exact non-negative integer minor units.
/// Uses string splitting and integer math only so floats never touch money.
int? parseLkrMinor(String raw) {
  var cleaned = raw.trim().replaceFirst(_currencyPrefix, '').replaceAll(',', '');
  cleaned = cleaned.trim();
  if (cleaned.isEmpty) return null;

  final parts = cleaned.split('.');
  if (parts.length > 2) return null;

  final wholeStr = parts[0];
  final fracStr = parts.length == 2 ? parts[1] : '';
  if (wholeStr.isEmpty && fracStr.isEmpty) return null;
  if (wholeStr.isNotEmpty && !_digitsOnly.hasMatch(wholeStr)) return null;
  if (fracStr.isNotEmpty && (!_digitsOnly.hasMatch(fracStr) || fracStr.length > 2)) {
    return null;
  }

  final whole = wholeStr.isEmpty ? 0 : int.tryParse(wholeStr);
  if (whole == null) return null;
  final cents = fracStr.isEmpty ? 0 : int.parse(fracStr.padRight(2, '0'));
  if (whole > _maxWholeRupees || (whole == _maxWholeRupees && cents > 7)) {
    return null;
  }
  return whole * 100 + cents;
}

/// Formats integer minor units as plain editable decimal text (no commas).
String formatMinorInput(int minorUnits) {
  final absUnits = minorUnits.abs();
  final rupees = absUnits ~/ 100;
  final cents = (absUnits % 100).toString().padLeft(2, '0');
  return '$rupees.$cents';
}

/// Formats an epoch timestamp as `12 Dec 2026`.
String formatShortDate(int epochMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  return '${dt.day} ${_monthsShort[dt.month - 1]} ${dt.year}';
}

/// Formats an epoch timestamp concisely relative to `now`.
String formatRelativeTime(int epochMs, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  final diff = ref.difference(dt);
  if (!diff.isNegative) {
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inHours < 24 && dt.day == ref.day && dt.month == ref.month) {
      return '${diff.inHours}h ago';
    }
    final yesterday = ref.subtract(const Duration(days: 1));
    if (dt.year == yesterday.year &&
        dt.month == yesterday.month &&
        dt.day == yesterday.day) {
      return 'Yesterday';
    }
  }
  return '${dt.day} ${_monthsShort[dt.month - 1]}';
}

/// Returns the short month label for a 1..12 month number.
String shortMonthLabel(int month) => _monthsShort[(month - 1).clamp(0, 11)];

/// Parses `#RRGGBB` / `RRGGBB` strings into a `Color`, falling back safely.
Color parseHexColor(String? hex, Color fallback) {
  if (hex == null) return fallback;
  final cleaned = hex.trim().replaceFirst('#', '');
  if (cleaned.length != 6 && cleaned.length != 8) return fallback;
  final value = int.tryParse(cleaned, radix: 16);
  if (value == null) return fallback;
  return Color(cleaned.length == 6 ? (0xFF000000 | value) : value);
}

/// Returns a signed minor-unit amount for ledger display.
int signedTxMinor(LedgerRowDto tx) {
  if (tx.direction == 'expense') return -tx.amountMinor;
  return tx.amountMinor;
}

/// Modal bottom sheet for creating a manual transaction or editing an existing one.
class TxEditorSheet extends StatefulWidget {
  const TxEditorSheet({
    super.key,
    required this.appState,
    this.existing,
  });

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
  bool get _isTransfer =>
      widget.existing?.transferPairId != null ||
      widget.existing?.direction == 'transfer';

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _direction = existing?.direction ?? 'expense';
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

    final activeAccounts =
        widget.appState.accounts.where((a) => !a.isArchived).toList();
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
      setState(() => _error = 'Merchant name is required.');
      return;
    }
    final accountId = _accountId;
    if (accountId == null) {
      setState(() => _error = 'Select an account first.');
      return;
    }
    if (_saveMerchantRule && _categoryId == null) {
      setState(
        () => _error = 'Select a category to save a merchant rule.',
      );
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
          'from your ledger?',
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

    final accounts = widget.appState.accounts.where((a) => !a.isArchived).toList();
    final hasExistingAccount =
        existing != null && accounts.any((a) => a.id == existing.accountId);
    final accountItems = <DropdownMenuItem<int>>[
      for (final a in accounts)
        DropdownMenuItem(value: a.id, child: Text(a.name)),
      if (existing != null && !hasExistingAccount)
        DropdownMenuItem(
          value: existing.accountId,
          child: Text(existing.accountName),
        ),
    ];

    final merchantLabel = _merchantController.text.trim().isEmpty
        ? 'this merchant'
        : _merchantController.text.trim();

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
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
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text(
                widget.existing?.transferPairId != null
                    ? 'Transfer · Unlink the pair in Transactions to change direction.'
                    : 'Transfer · Direction cannot be changed for transfer entries.',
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
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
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
            decoration: const InputDecoration(labelText: 'Merchant'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: _accountId,
            decoration: const InputDecoration(labelText: 'Account'),
            items: accountItems,
            onChanged: (value) => setState(() => _accountId = value),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            initialValue: _categoryId,
            decoration: const InputDecoration(labelText: 'Category'),
            items: [
              const DropdownMenuItem<int?>(
                value: null,
                child: Text('Uncategorized'),
              ),
              for (final cat in widget.appState.categories)
                DropdownMenuItem<int?>(
                  value: cat.id,
                  child: Text(cat.name),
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
            label: Text('Date: ${formatShortDate(_occurredAt.millisecondsSinceEpoch)}'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notesController,
            maxLines: 2,
            decoration: const InputDecoration(labelText: 'Notes (optional)'),
          ),
          if (_isEditing) ...[
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Always categorize "$merchantLabel" like this'),
              subtitle: Text(
                _categoryId == null
                    ? 'Choose a category above to enable'
                    : 'Saves a merchant rule for future SMS',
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
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error),
            ),
          ],
          const SizedBox(height: 16),
          Row(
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
        ],
      ),
    );
  }
}
