import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import 'sms_builder_screen.dart';

/// Lists built-in and user-created bank SMS reading formats.
class SmsFormatsScreen extends StatefulWidget {
  const SmsFormatsScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<SmsFormatsScreen> createState() => _SmsFormatsScreenState();
}

class _SmsFormatsScreenState extends State<SmsFormatsScreen> {
  List<SmsTemplateDto> _templates = const [];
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
      final rows = await widget.appState.repository.listTemplates();
      if (!mounted) return;
      setState(() {
        _templates = rows;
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

  Future<void> _toggle(SmsTemplateDto template, bool enabled) async {
    try {
      await widget.appState.repository.toggleTemplate(
        template.id,
        enabled: enabled,
      );
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('Failed to update format: $e')));
    }
  }

  Future<void> _confirmDelete(SmsTemplateDto template) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete SMS format?'),
        content: Text('Remove "${template.name}"?'),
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
      await widget.appState.repository.deleteTemplate(template.id);
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Delete failed: $e')));
    }
  }

  Future<void> _newFormat() async {
    final saved = await promptPasteSampleSms(
      context,
      appState: widget.appState,
    );
    if (saved != null) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final userTemplates = _templates.where((t) => !t.isBuiltin).toList();
    final builtinTemplates = _templates.where((t) => t.isBuiltin).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bank SMS formats'),
        actions: [
          TextButton.icon(
            onPressed: _newFormat,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('New format'),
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
          : SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      'Your formats',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  if (userTemplates.isEmpty)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          'No custom formats yet. Tap New format or teach from Messages to review.',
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
                          for (var i = 0; i < userTemplates.length; i++) ...[
                            if (i > 0)
                              const Divider(indent: 72, endIndent: 16),
                            _TemplateRow(
                              template: userTemplates[i],
                              onToggle: (v) => _toggle(userTemplates[i], v),
                              onDelete: () => _confirmDelete(userTemplates[i]),
                            ),
                          ],
                        ],
                      ),
                    ),
                  const SizedBox(height: 22),
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 8),
                    child: Text(
                      'Built-in formats',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < builtinTemplates.length; i++) ...[
                          if (i > 0)
                            const Divider(indent: 72, endIndent: 16),
                          _TemplateRow(
                            template: builtinTemplates[i],
                            onToggle: (v) => _toggle(builtinTemplates[i], v),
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

class _TemplateRow extends StatelessWidget {
  const _TemplateRow({
    required this.template,
    required this.onToggle,
    this.onDelete,
  });

  final SmsTemplateDto template;
  final ValueChanged<bool> onToggle;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          EntityBadge(
            visual: resolveBankSenderBadge(
              template.senderPattern,
              fallbackColor: scheme.primary,
            ),
            size: 40,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  template.name,
                  style: theme.textTheme.titleMedium,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  '${formatSenderPattern(template.senderPattern)} · '
                  '${directionLabel(template.direction)}'
                  '${template.regexOverride != null ? ' · custom pattern' : ''}',
                  style: theme.textTheme.bodySmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (onDelete != null)
            IconButton(
              key: Key('delete_template_${template.id}'),
              tooltip: 'Delete format',
              icon: Icon(
                Icons.delete_outline_rounded,
                size: 20,
                color: scheme.error,
              ),
              onPressed: onDelete,
            ),
          Switch(
            key: Key('toggle_template_${template.id}'),
            value: template.isEnabled,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }
}
