import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import '../../theme/money_text.dart';

const List<String> _accountPaletteHex = [
  '#4B8AF0',
  '#28966E',
  '#D9822B',
  '#D6546E',
  '#7D66F0',
  '#64748B',
];

String _accountTypeLabel(String type) => switch (type) {
  'current' => 'Current',
  'cash' => 'Cash',
  _ => 'Savings',
};

/// Manages bank and cash accounts (`savings` | `current` | `cash`) and merges.
class AccountsScreen extends StatefulWidget {
  const AccountsScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends State<AccountsScreen> {
  List<AccountDto> _accounts = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await widget.appState.repository.listAccounts(
        includeArchived: true,
      );
      if (!mounted) return;
      setState(() {
        _accounts = rows;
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

  Future<void> _openEditor([AccountDto? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _AccountEditorSheet(appState: widget.appState, existing: existing),
    );
    if (saved == true) {
      await _load();
    }
  }

  Future<void> _openMerge(AccountDto source) async {
    final targets = _accounts
        .where((a) => !a.isArchived && a.id != source.id)
        .toList();
    if (targets.isEmpty) return;

    int selectedTargetId = targets.first.id;
    final confirmed = await showDialog<int>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Merge account'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Move all transactions and balances from "${source.name}" into '
                'another account and archive "${source.name}".',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                key: const Key('merge_target_dropdown'),
                initialValue: selectedTargetId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Target account'),
                items: [
                  for (final target in targets)
                    DropdownMenuItem(
                      value: target.id,
                      child: Text(target.name),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => selectedTargetId = value);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('merge_confirm_button'),
              onPressed: () =>
                  Navigator.of(dialogContext).pop(selectedTargetId),
              child: const Text('Merge'),
            ),
          ],
        ),
      ),
    );

    if (confirmed == null || !mounted) return;
    try {
      await widget.appState.repository.mergeAccounts(source.id, confirmed);
      await widget.appState.refreshAll();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('Merged "${source.name}"')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('Merge failed: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final active = _accounts.where((a) => !a.isArchived).toList();
    final archived = _accounts.where((a) => a.isArchived).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bank accounts'),
        actions: [
          TextButton.icon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('Add'),
          ),
        ],
      ),
      body: _loading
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
          : ListView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
              children: [
                if (active.isEmpty)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Text(
                        'No bank or cash accounts yet.',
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
                        for (var i = 0; i < active.length; i++) ...[
                          if (i > 0) const Divider(indent: 72),
                          _AccountRow(
                            account: active[i],
                            canMerge: active.length >= 2,
                            onTap: () => _openEditor(active[i]),
                            onMerge: () => _openMerge(active[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
                if (archived.isNotEmpty) ...[
                  const SizedBox(height: 22),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      'Archived',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < archived.length; i++) ...[
                          if (i > 0) const Divider(indent: 72),
                          _AccountRow(
                            account: archived[i],
                            canMerge: false,
                            onTap: archived[i].mergedIntoId != null
                                ? null
                                : () => _openEditor(archived[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}

class _AccountRow extends StatelessWidget {
  const _AccountRow({
    required this.account,
    required this.canMerge,
    required this.onTap,
    this.onMerge,
  });

  final AccountDto account;
  final bool canMerge;
  final VoidCallback? onTap;
  final VoidCallback? onMerge;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hint = account.accountHint;
    final isMerged = account.mergedIntoId != null;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Opacity(
              opacity: account.isArchived ? 0.55 : 1.0,
              child: AccountBadge(account: account),
            ),
            const SizedBox(width: 12),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          account.name,
                          style: theme.textTheme.titleMedium,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isMerged) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Merged',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${_accountTypeLabel(account.accountType)}'
                    '${hint != null && hint.isNotEmpty ? ' · ••$hint' : ''}',
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: MoneyText(
                    account.balanceMinor,
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ),
            ),
            if (canMerge && onMerge != null)
              IconButton(
                key: Key('merge_account_${account.id}'),
                tooltip: 'Merge account',
                icon: const Icon(Icons.merge_type_rounded, size: 20),
                onPressed: onMerge,
              ),
          ],
        ),
      ),
    );
  }
}

class _AccountEditorSheet extends StatefulWidget {
  const _AccountEditorSheet({required this.appState, this.existing});

  final AppState appState;
  final AccountDto? existing;

  @override
  State<_AccountEditorSheet> createState() => _AccountEditorSheetState();
}

class _AccountEditorSheetState extends State<_AccountEditorSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _bankKeyController;
  late final TextEditingController _hintController;
  late final TextEditingController _balanceController;
  late String _accountType;
  late String _colorHex;
  late bool _isArchived;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _bankKeyController = TextEditingController(text: existing?.bankKey ?? '');
    _hintController = TextEditingController(text: existing?.accountHint ?? '');
    _balanceController = TextEditingController(
      text: existing == null ? '0.00' : formatMinorInput(existing.balanceMinor),
    );
    _accountType = existing?.accountType ?? 'savings';
    _colorHex = existing?.colorHex ?? _accountPaletteHex.first;
    _isArchived = existing?.isArchived ?? false;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _bankKeyController.dispose();
    _hintController.dispose();
    _balanceController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Account name is required.');
      return;
    }
    final bankKey = _bankKeyController.text.trim().isEmpty
        ? name.split(RegExp(r'\s+')).first.toUpperCase()
        : _bankKeyController.text.trim().toUpperCase();
    final balanceMinor = parseLkrMinor(_balanceController.text);
    if (balanceMinor == null) {
      setState(() => _error = 'Enter a valid LKR balance.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.appState.repository.upsertAccount(
        AccountUpsertDto(
          id: widget.existing?.id,
          bankKey: bankKey,
          name: name,
          accountHint: _hintController.text.trim().isEmpty
              ? null
              : _hintController.text.trim(),
          accountType: _accountType,
          balanceMinor: balanceMinor,
          colorHex: _colorHex,
          isArchived: _isArchived,
        ),
      );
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

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    widget.existing == null ? 'Add account' : 'Edit account',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: _nameController,
                    decoration: const InputDecoration(
                      labelText: 'Account name',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _bankKeyController,
                    textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(
                      labelText: 'Bank name',
                      hintText: 'e.g. COMBANK, HNB, SAMPATH, CASH',
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _hintController,
                    decoration: const InputDecoration(
                      labelText: 'Last 4 digits (optional)',
                      hintText: 'e.g. 4821',
                    ),
                  ),
                  const SizedBox(height: 12),
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment(value: 'savings', label: Text('Savings')),
                      ButtonSegment(value: 'current', label: Text('Current')),
                      ButtonSegment(value: 'cash', label: Text('Cash')),
                    ],
                    selected: {_accountType},
                    onSelectionChanged: (selection) =>
                        setState(() => _accountType = selection.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _balanceController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'Balance (LKR)',
                      prefixText: 'Rs. ',
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      for (final hex in _accountPaletteHex)
                        InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: () => setState(() => _colorHex = hex),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: parseHexColor(hex, scheme.primary),
                                border: Border.all(
                                  color: _colorHex == hex
                                      ? scheme.onSurface
                                      : Colors.transparent,
                                  width: 2.5,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  if (widget.existing != null) ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Archived'),
                      value: _isArchived,
                      onChanged: (v) => setState(() => _isArchived = v),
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
            child: Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving ? 'Saving...' : 'Save'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
