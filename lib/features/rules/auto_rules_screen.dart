import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import 'sms_builder_screen.dart';

/// Lists and edits merchant/SMS auto-categorization and labeling rules.
class AutoRulesScreen extends StatefulWidget {
  const AutoRulesScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<AutoRulesScreen> createState() => _AutoRulesScreenState();
}

class _AutoRulesScreenState extends State<AutoRulesScreen> {
  List<RuleDto> _rules = const [];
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
      final rows = await widget.appState.repository.listRules();
      if (!mounted) return;
      setState(() {
        _rules = rows;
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

  String _categoryName(int? id) {
    if (id == null) return 'No category';
    for (final cat in widget.appState.categories) {
      if (cat.id == id) return cat.name;
    }
    return 'Category #$id';
  }

  Future<void> _toggleRule(RuleDto rule, bool enabled) async {
    try {
      await widget.appState.repository.upsertRule(
        RuleUpsertDto(
          id: rule.id,
          name: rule.name,
          matchField: rule.matchField,
          matchPattern: rule.matchPattern,
          directionFilter: rule.directionFilter,
          minAmountMinor: rule.minAmountMinor,
          maxAmountMinor: rule.maxAmountMinor,
          setCategoryId: rule.setCategoryId,
          setMerchant: rule.setMerchant,
          addLabels: rule.addLabels,
          priority: rule.priority,
          isEnabled: enabled,
        ),
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Failed to update rule: $e')),
      );
    }
  }

  Future<void> _openEditor([RuleDto? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _RuleEditorSheet(
        appState: widget.appState,
        existing: existing,
      ),
    );
    if (saved == true) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Auto-Rules'),
        actions: [
          TextButton.icon(
            onPressed: () => _openEditor(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add Rule'),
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
              : _rules.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No auto-rules yet. Add one to categorize merchants automatically.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                      itemCount: _rules.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final rule = _rules[index];
                        final dir = rule.directionFilter;
                        final details = <String>[
                          '${rule.matchField}: "${rule.matchPattern}"',
                          if (dir != null) directionLabel(dir),
                          _categoryName(rule.setCategoryId),
                          if (rule.addLabels.isNotEmpty)
                            rule.addLabels.map((l) => '#$l').join(' '),
                        ].join(' · ');

                        return InkWell(
                          onTap: () => _openEditor(rule),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        rule.name,
                                        style: theme.textTheme.titleMedium,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        details,
                                        style:
                                            theme.textTheme.bodySmall?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  value: rule.isEnabled,
                                  onChanged: (v) => _toggleRule(rule, v),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
    );
  }
}

class _RuleEditorSheet extends StatefulWidget {
  const _RuleEditorSheet({required this.appState, this.existing});

  final AppState appState;
  final RuleDto? existing;

  @override
  State<_RuleEditorSheet> createState() => _RuleEditorSheetState();
}

class _RuleEditorSheetState extends State<_RuleEditorSheet> {
  late final TextEditingController _nameController;
  late final TextEditingController _patternController;
  late final TextEditingController _merchantController;
  late final TextEditingController _labelsController;
  late final TextEditingController _priorityController;
  late String _matchField;
  String? _directionFilter;
  int? _categoryId;
  late bool _isEnabled;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _nameController = TextEditingController(text: existing?.name ?? '');
    _patternController =
        TextEditingController(text: existing?.matchPattern ?? '');
    _merchantController =
        TextEditingController(text: existing?.setMerchant ?? '');
    _labelsController = TextEditingController(
      text: existing?.addLabels.join(', ') ?? '',
    );
    _priorityController = TextEditingController(
      text: (existing?.priority ?? 50).toString(),
    );
    _matchField = existing?.matchField ?? 'merchant';
    _directionFilter = existing?.directionFilter;
    _categoryId = existing?.setCategoryId;
    _isEnabled = existing?.isEnabled ?? true;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _patternController.dispose();
    _merchantController.dispose();
    _labelsController.dispose();
    _priorityController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    final pattern = _patternController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Rule name is required.');
      return;
    }
    if (pattern.isEmpty) {
      setState(() => _error = 'Match pattern is required.');
      return;
    }
    final priority = int.tryParse(_priorityController.text.trim()) ?? 50;
    final labels = _labelsController.text
        .split(',')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.appState.repository.upsertRule(
        RuleUpsertDto(
          id: widget.existing?.id,
          name: name,
          matchField: _matchField,
          matchPattern: pattern,
          directionFilter: _directionFilter,
          minAmountMinor: widget.existing?.minAmountMinor,
          maxAmountMinor: widget.existing?.maxAmountMinor,
          setCategoryId: _categoryId,
          setMerchant: _merchantController.text.trim().isEmpty
              ? null
              : _merchantController.text.trim(),
          addLabels: labels,
          priority: priority,
          isEnabled: _isEnabled,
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

  Future<void> _delete() async {
    final existing = widget.existing;
    if (existing == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete rule?'),
        content: Text('Remove "${existing.name}"?'),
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
      await widget.appState.repository.deleteRule(existing.id);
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
    final categories = widget.appState.categories;
    final hasCategory = _categoryId != null &&
        categories.any((c) => c.id == _categoryId);

    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.existing == null ? 'Add rule' : 'Edit rule',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const Key('rule_name_field'),
            controller: _nameController,
            decoration: const InputDecoration(labelText: 'Rule name'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _matchField,
            decoration: const InputDecoration(labelText: 'Match field'),
            items: const [
              DropdownMenuItem(value: 'merchant', child: Text('Merchant')),
              DropdownMenuItem(value: 'raw_sms', child: Text('Raw SMS text')),
              DropdownMenuItem(value: 'sender', child: Text('Sender ID')),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _matchField = value);
            },
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('rule_pattern_field'),
            controller: _patternController,
            decoration: const InputDecoration(labelText: 'Match pattern'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String?>(
            initialValue: _directionFilter,
            decoration: const InputDecoration(labelText: 'Direction filter'),
            items: const [
              DropdownMenuItem(value: null, child: Text('Any direction')),
              DropdownMenuItem(value: 'expense', child: Text('Expense')),
              DropdownMenuItem(value: 'income', child: Text('Income')),
              DropdownMenuItem(value: 'transfer', child: Text('Transfer')),
            ],
            onChanged: (value) => setState(() => _directionFilter = value),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int?>(
            initialValue: _categoryId,
            decoration: const InputDecoration(labelText: 'Set category'),
            items: [
              const DropdownMenuItem(value: null, child: Text('Unchanged')),
              for (final cat in categories)
                DropdownMenuItem(value: cat.id, child: Text(cat.name)),
              if (_categoryId != null && !hasCategory)
                DropdownMenuItem(
                  value: _categoryId,
                  child: Text('Category #$_categoryId'),
                ),
            ],
            onChanged: (value) => setState(() => _categoryId = value),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _merchantController,
            decoration: const InputDecoration(
              labelText: 'Rename merchant (optional)',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _labelsController,
            decoration: const InputDecoration(
              labelText: 'Add labels (comma-separated)',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _priorityController,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Priority'),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Enabled'),
            value: _isEnabled,
            onChanged: (v) => setState(() => _isEnabled = v),
          ),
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
              if (widget.existing != null)
                TextButton(
                  onPressed: _saving ? null : _delete,
                  style: TextButton.styleFrom(foregroundColor: scheme.error),
                  child: const Text('Delete'),
                ),
              const Spacer(),
              FilledButton(
                key: const Key('rule_save_button'),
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
