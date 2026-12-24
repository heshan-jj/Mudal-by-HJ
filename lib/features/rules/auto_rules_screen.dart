import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_controls.dart';
import '../../theme/entity_badges.dart';
import 'sms_builder_screen.dart';

/// Lists and edits automatic merchant/SMS categorization and labeling rules.
class AutoRulesScreen extends StatefulWidget {
  const AutoRulesScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<AutoRulesScreen> createState() => _AutoRulesScreenState();
}

class _AutoRulesScreenState extends State<AutoRulesScreen> {
  List<RuleDto> _rules = const [];
  bool _loading = true;
  bool _busy = false;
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

  CategoryDto? _findCategory(int? id) {
    if (id == null) return null;
    for (final cat in widget.appState.categories) {
      if (cat.id == id) return cat;
    }
    return null;
  }

  String _categoryName(int? id) {
    if (id == null) return 'No category';
    return _findCategory(id)?.name ?? 'Category #$id';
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
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Failed to update rule: $e')));
    }
  }

  Future<void> _openEditor([RuleDto? existing]) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) =>
          _RuleEditorSheet(appState: widget.appState, existing: existing),
    );
    if (saved == true) {
      await _load();
    }
  }

  Future<void> _reapplyAll() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final preview = await widget.appState.repository.reapplyAllRules(
        dryRun: true,
      );
      if (!mounted) return;
      if (preview == 0) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text('All transactions already match')),
        );
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text(
            'Update $preview transaction${preview == 1 ? '' : 's'}?',
          ),
          content: const Text(
            'Re-apply all enabled rules and active subscriptions. '
            'Manual edits, full-SMS matches, and linked transfers stay untouched.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Apply'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final applied = await widget.appState.repository.reapplyAllRules(
        dryRun: false,
      );
      await widget.appState.refreshAll();
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            'Updated $applied transaction${applied == 1 ? '' : 's'}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Re-apply failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _applySingleRule(RuleDto rule) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final preview = await widget.appState.repository.applyRuleToExisting(
        rule.id,
        dryRun: true,
      );
      if (!mounted) return;
      if (preview.updatedCount == 0) {
        final blocked = preview.blockedByRuleName;
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content: Text(
              blocked != null
                  ? 'Blocked by higher-priority rule "$blocked"'
                  : 'No matching transactions to update',
            ),
          ),
        );
        return;
      }
      final count = preview.updatedCount;
      final previewBlocked = preview.blockedByRuleName;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Update $count transaction${count == 1 ? '' : 's'}?'),
          content: Text(
            previewBlocked != null
                ? 'Apply "${rule.name}" to $count matching transaction${count == 1 ? '' : 's'}. '
                      'Higher-priority rule "$previewBlocked" takes precedence on some rows. '
                      'Manual edits, full-SMS matches, and linked transfers stay untouched.'
                : 'Apply "${rule.name}" to $count matching transaction${count == 1 ? '' : 's'}. '
                      'Manual edits, full-SMS matches, and linked transfers stay untouched.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Apply'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final applied = await widget.appState.repository.applyRuleToExisting(
        rule.id,
        dryRun: false,
      );
      await widget.appState.refreshAll();
      if (!mounted) return;
      final blocked = applied.blockedByRuleName;
      final updated = applied.updatedCount;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            blocked != null
                ? 'Updated $updated transaction${updated == 1 ? '' : 's'} · "$blocked" takes precedence on some rows'
                : 'Updated $updated transaction${updated == 1 ? '' : 's'}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Apply failed: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Auto-sort rules'),
        actions: [
          IconButton(
            tooltip: 'Add rule',
            onPressed: _busy ? null : () => _openEditor(),
            icon: const Icon(Icons.add_rounded),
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
          ? const Padding(
              padding: EdgeInsets.fromLTRB(18, 12, 18, 28),
              child: Align(
                alignment: Alignment.topCenter,
                child: AppEmptyCard(
                  icon: Icons.auto_awesome_rounded,
                  title: 'No auto-sort rules yet.',
                  subtitle:
                      'Add a rule to categorize and tag recurring places automatically.',
                ),
              ),
            )
          : SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
              children: [
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${_rules.length} rule${_rules.length == 1 ? '' : 's'}',
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _busy ? null : _reapplyAll,
                        icon: const Icon(Icons.auto_fix_high_rounded, size: 18),
                        label: const Text('Re-apply all'),
                      ),
                    ],
                  ),
                ),
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < _rules.length; i++) ...[
                        if (i > 0) const Divider(indent: 72, endIndent: 16),
                        Builder(
                          builder: (context) {
                            final rule = _rules[i];
                            final category = _findCategory(rule.setCategoryId);
                            final dir = rule.directionFilter;
                            final details = <String>[
                              'Matches "${rule.matchPattern}"',
                              if (dir != null) directionLabel(dir),
                              _categoryName(rule.setCategoryId),
                              if (rule.addLabels.isNotEmpty)
                                rule.addLabels.map((l) => '#$l').join(' '),
                            ].join(' · ');

                            return InkWell(
                              onTap: _busy ? null : () => _openEditor(rule),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                child: Row(
                                  children: [
                                    if (category != null)
                                      CategoryBadge(
                                        category: category,
                                        size: 42,
                                      )
                                    else
                                      const EntityBadge(
                                        visual: BadgeVisual(
                                          icon: Icons.auto_awesome_rounded,
                                          color: Color(0xFF7D66F0),
                                        ),
                                        size: 42,
                                      ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            rule.name,
                                            style: theme.textTheme.titleMedium,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            details,
                                            style: theme.textTheme.bodySmall,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (rule.isEnabled &&
                                        rule.matchField != 'raw_sms')
                                      IconButton(
                                        tooltip: 'Apply to existing',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: _busy
                                            ? null
                                            : () => _applySingleRule(rule),
                                        icon: const Icon(
                                          Icons.play_arrow_rounded,
                                          size: 22,
                                        ),
                                      ),
                                    Switch(
                                      value: rule.isEnabled,
                                      onChanged: _busy
                                          ? null
                                          : (v) => _toggleRule(rule, v),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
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
    _patternController = TextEditingController(
      text: existing?.matchPattern ?? '',
    );
    _merchantController = TextEditingController(
      text: existing?.setMerchant ?? '',
    );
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
      setState(() => _error = 'Text to match is required.');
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
    final hasCategory =
        _categoryId != null && categories.any((c) => c.id == _categoryId);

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
                      widget.existing == null ? 'Add rule' : 'Edit rule',
                      style: theme.textTheme.titleLarge,
                    ),
                    const SizedBox(height: 16),
                    const AppFieldLabel('Rule name'),
                    TextField(
                      key: const Key('rule_name_field'),
                      controller: _nameController,
                      decoration: const InputDecoration(
                        hintText: 'e.g. Keells groceries',
                      ),
                    ),
                    const SizedBox(height: 14),
                    AppPickerField<String>(
                      label: 'Look in',
                      sheetTitle: 'Match field',
                      value: _matchField,
                      options: const [
                        AppPickerOption(
                          value: 'merchant',
                          label: 'Place / merchant',
                        ),
                        AppPickerOption(
                          value: 'raw_sms',
                          label: 'Full SMS text',
                        ),
                        AppPickerOption(
                          value: 'sender',
                          label: 'Sender name',
                        ),
                      ],
                      onChanged: (value) => setState(() => _matchField = value),
                    ),
                    if (_matchField == 'raw_sms') ...[
                      const SizedBox(height: 6),
                      Text(
                        'Matches new incoming SMS only (existing full-SMS matches are protected).',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    const AppFieldLabel('Contains text'),
                    TextField(
                      key: const Key('rule_pattern_field'),
                      controller: _patternController,
                      decoration: const InputDecoration(
                        hintText: 'e.g. KEELLS',
                      ),
                    ),
                    const SizedBox(height: 14),
                    AppPickerField<String?>(
                      label: 'Type',
                      sheetTitle: 'Transaction type',
                      value: _directionFilter,
                      options: const [
                        AppPickerOption(value: null, label: 'Any type'),
                        AppPickerOption(value: 'expense', label: 'Expense'),
                        AppPickerOption(value: 'income', label: 'Income'),
                        AppPickerOption(value: 'transfer', label: 'Transfer'),
                      ],
                      onChanged: (value) =>
                          setState(() => _directionFilter = value),
                    ),
                    const SizedBox(height: 14),
                    AppPickerField<int?>(
                      label: 'Set category',
                      sheetTitle: 'Set category',
                      value: _categoryId,
                      options: [
                        AppPickerOption<int?>(
                          value: null,
                          label: 'Unchanged',
                          leading: EntityBadge(
                            visual: BadgeVisual(
                              icon: Icons.label_outline_rounded,
                              color: scheme.onSurfaceVariant,
                            ),
                            size: 28,
                          ),
                        ),
                        for (final cat in categories)
                          AppPickerOption<int?>(
                            value: cat.id,
                            label: cat.name,
                            leading: CategoryBadge(category: cat, size: 28),
                          ),
                        if (_categoryId != null && !hasCategory)
                          AppPickerOption<int?>(
                            value: _categoryId,
                            label: 'Category #$_categoryId',
                          ),
                      ],
                      onChanged: (value) => setState(() => _categoryId = value),
                    ),
                    const SizedBox(height: 14),
                    const AppFieldLabel('Rename place (optional)'),
                    TextField(
                      controller: _merchantController,
                      decoration: const InputDecoration(
                        hintText: 'e.g. Keells Super',
                      ),
                    ),
                    const SizedBox(height: 14),
                    const AppFieldLabel('Add tags (comma-separated)'),
                    TextField(
                      controller: _labelsController,
                      decoration: const InputDecoration(
                        hintText: 'e.g. household, monthly',
                      ),
                    ),
                    const SizedBox(height: 14),
                    const AppFieldLabel('Priority'),
                    TextField(
                      controller: _priorityController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(hintText: '50'),
                    ),
                    const SizedBox(height: 6),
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
              child: Row(
                children: [
                  if (widget.existing != null) ...[
                    TextButton(
                      onPressed: _saving ? null : _delete,
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.error,
                      ),
                      child: const Text('Delete'),
                    ),
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: FilledButton(
                      key: const Key('rule_save_button'),
                      onPressed: _saving ? null : _save,
                      child: Text(_saving ? 'Saving...' : 'Save'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
