import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../transactions/tx_editor_sheet.dart';
import 'accounts_screen.dart';
import 'appearance_screen.dart';
import 'auto_rules_screen.dart';
import 'sms_builder_screen.dart';
import 'sms_formats_screen.dart';

/// Hub for Unparsed SMS, SMS Formats, Auto-Rules, Bank Accounts, and Appearance.
class RulesScreen extends StatefulWidget {
  const RulesScreen({
    super.key,
    required this.appState,
    this.openUnparsedInitially = false,
    this.onOpenUnparsedConsumed,
  });

  final AppState appState;
  final bool openUnparsedInitially;
  final VoidCallback? onOpenUnparsedConsumed;

  static Future<TemplateSaveResultDto?> promptAndOpenBuilder(
    BuildContext context, {
    required AppState appState,
  }) {
    return promptPasteSampleSms(context, appState: appState);
  }

  @override
  State<RulesScreen> createState() => _RulesScreenState();
}

class _RulesScreenState extends State<RulesScreen> {
  HomeSummaryDto? _lastSummary;
  int _countsSeq = 0;
  int _unparsedCount = 0;
  int _templateCount = 0;
  int _ruleCount = 0;
  int _ignoredSenderCount = 0;

  @override
  void initState() {
    super.initState();
    _lastSummary = widget.appState.homeSummary;
    _unparsedCount = _lastSummary?.pendingUnparsedCount ?? 0;
    widget.appState.addListener(_onAppStateChanged);
    _loadCounts();
    if (widget.openUnparsedInitially) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onOpenUnparsedConsumed?.call();
        _openUnparsed();
      });
    }
  }

  @override
  void didUpdateWidget(covariant RulesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.appState != widget.appState) {
      oldWidget.appState.removeListener(_onAppStateChanged);
      _lastSummary = widget.appState.homeSummary;
      widget.appState.addListener(_onAppStateChanged);
      _loadCounts();
    }
    if (!oldWidget.openUnparsedInitially && widget.openUnparsedInitially) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.onOpenUnparsedConsumed?.call();
        _openUnparsed();
      });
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
      _loadCounts();
    }
  }

  Future<void> _loadCounts() async {
    final seq = ++_countsSeq;
    try {
      final results = await Future.wait<dynamic>([
        widget.appState.repository.listPendingUnparsed(),
        widget.appState.repository.listTemplates(),
        widget.appState.repository.listRules(),
        widget.appState.repository.getSettings(),
      ]);
      if (!mounted || seq != _countsSeq) return;
      final ignoredSenders =
          _decodeIgnoredSenders(results[3] as List<SettingEntryDto>);
      setState(() {
        _unparsedCount = (results[0] as List<UnparsedSmsDto>).length;
        _templateCount = (results[1] as List<SmsTemplateDto>).length;
        _ruleCount = (results[2] as List<RuleDto>).length;
        _ignoredSenderCount = ignoredSenders.length;
      });
    } catch (_) {
      // Keep last known counts if a background count query fails.
    }
  }

  Future<void> _pushAndRefresh(Widget screen) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => screen),
    );
    await _loadCounts();
  }

  Future<void> _openUnparsed() =>
      _pushAndRefresh(_UnparsedSmsScreen(appState: widget.appState));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final unparsedCount =
            widget.appState.homeSummary?.pendingUnparsedCount ?? _unparsedCount;
        final activeAccountCount = widget.appState.accounts
            .where((a) => !a.isArchived)
            .length;
        final appearanceSummary =
            '${widget.appState.themeMode.label} · '
            '${widget.appState.useDynamicColor ? 'Dynamic' : widget.appState.accentSeed.label}';

        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          children: [
            Row(
              children: [
                Expanded(child: Text('Rules', style: theme.textTheme.titleLarge)),
                TextButton.icon(
                  onPressed: () async {
                    final saved = await promptPasteSampleSms(
                      context,
                      appState: widget.appState,
                    );
                    if (saved != null) {
                      await _loadCounts();
                    }
                  },
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Paste SMS'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(),
            _RulesNavRow(
              icon: Icons.sms_outlined,
              title: 'Unparsed SMS',
              subtitle: unparsedCount > 0
                  ? 'Review & teach bank alerts'
                  : 'Queue is clear',
              trailingBadge: unparsedCount > 0 ? '$unparsedCount' : null,
              highlightBadge: unparsedCount > 0,
              onTap: _openUnparsed,
            ),
            const Divider(),
            _RulesNavRow(
              icon: Icons.pattern_rounded,
              title: 'SMS Formats',
              subtitle: 'Built-in & custom alert parsers',
              trailingText: '$_templateCount',
              onTap: () =>
                  _pushAndRefresh(SmsFormatsScreen(appState: widget.appState)),
            ),
            const Divider(),
            _RulesNavRow(
              icon: Icons.rule_rounded,
              title: 'Auto-Rules',
              subtitle: 'Merchant categories, renames & labels',
              trailingText: '$_ruleCount',
              onTap: () =>
                  _pushAndRefresh(AutoRulesScreen(appState: widget.appState)),
            ),
            const Divider(),
            _RulesNavRow(
              icon: Icons.account_balance_outlined,
              title: 'Bank Accounts',
              subtitle: 'Savings, current, cash & merges',
              trailingText: '$activeAccountCount',
              onTap: () =>
                  _pushAndRefresh(AccountsScreen(appState: widget.appState)),
            ),
            const Divider(),
            _RulesNavRow(
              icon: Icons.block_outlined,
              title: 'Ignored Senders',
              subtitle: 'Blocked SMS senders you can restore',
              trailingText:
                  _ignoredSenderCount > 0 ? '$_ignoredSenderCount' : null,
              onTap: () =>
                  _pushAndRefresh(_IgnoredSendersScreen(appState: widget.appState)),
            ),
            const Divider(),
            _RulesNavRow(
              icon: Icons.palette_outlined,
              title: 'Appearance',
              subtitle: 'Theme, accents & wallpaper colors',
              trailingText: appearanceSummary,
              onTap: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => AppearanceScreen(appState: widget.appState),
                ),
              ),
            ),
            const Divider(),
            const SizedBox(height: 20),
            Text(
              'Strictly on-device · encrypted local SQLite · no internet permission',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RulesNavRow extends StatelessWidget {
  const _RulesNavRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.trailingText,
    this.trailingBadge,
    this.highlightBadge = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? trailingText;
  final String? trailingBadge;
  final bool highlightBadge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(
          children: [
            Icon(icon, size: 22, color: scheme.onSurfaceVariant),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (trailingBadge != null)
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: highlightBadge
                      ? scheme.primary.withValues(alpha: 0.16)
                      : scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  trailingBadge!,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: highlightBadge
                        ? scheme.primary
                        : scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            else if (trailingText != null)
              Text(
                trailingText!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

class _UnparsedSmsScreen extends StatefulWidget {
  const _UnparsedSmsScreen({required this.appState});

  final AppState appState;

  @override
  State<_UnparsedSmsScreen> createState() => _UnparsedSmsScreenState();
}

class _UnparsedSmsScreenState extends State<_UnparsedSmsScreen> {
  List<UnparsedSmsDto> _items = const [];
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
      final rows = await widget.appState.repository.listPendingUnparsed();
      if (!mounted) return;
      setState(() {
        _items = rows;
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

  Future<void> _ignore(UnparsedSmsDto item, {required bool ignoreSender}) async {
    if (ignoreSender) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Ignore sender "${item.sender}"?'),
          content: Text(
            'Future SMS from "${item.sender}" will be skipped automatically. '
            'You can restore this sender anytime in Rules → Ignored Senders.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm_ignore_sender'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Ignore Sender'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      await widget.appState.repository
          .ignoreUnparsed(item.id, ignoreSender: ignoreSender);
      await widget.appState.refreshAll();
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Action failed: $e')),
      );
    }
  }

  Future<void> _teach(UnparsedSmsDto item) async {
    final saved = await SmsBuilderScreen.open(
      context,
      appState: widget.appState,
      sender: item.sender,
      body: item.body,
    );
    if (saved != null) {
      await _load();
    }
  }

  Future<void> _pasteSample() async {
    final saved =
        await promptPasteSampleSms(context, appState: widget.appState);
    if (saved != null) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Unparsed SMS'),
        actions: [
          TextButton.icon(
            onPressed: _pasteSample,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Paste sample SMS'),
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
              : _items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'No pending unparsed SMS.',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Paste a sample bank SMS to teach a new format anytime.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                      itemCount: _items.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final item = _items[index];
                        return InkWell(
                          onTap: () => _teach(item),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        item.sender,
                                        style: theme.textTheme.titleMedium,
                                      ),
                                    ),
                                    Text(
                                      formatRelativeTime(item.receivedAtMs),
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  item.body,
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    TextButton(
                                      key: Key('ignore_unparsed_${item.id}'),
                                      onPressed: () =>
                                          _ignore(item, ignoreSender: false),
                                      child: const Text('Ignore'),
                                    ),
                                    TextButton(
                                      key: Key('ignore_sender_${item.id}'),
                                      onPressed: () =>
                                          _ignore(item, ignoreSender: true),
                                      child: const Text('Ignore Sender'),
                                    ),
                                    const Spacer(),
                                    Text(
                                      'Teach',
                                      style: theme.textTheme.labelLarge
                                          ?.copyWith(color: scheme.primary),
                                    ),
                                    Icon(
                                      Icons.chevron_right_rounded,
                                      size: 18,
                                      color: scheme.primary,
                                    ),
                                  ],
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

List<String> _decodeIgnoredSenders(List<SettingEntryDto> entries) {
  for (final entry in entries) {
    if (entry.key == 'ignored_senders') {
      try {
        final decoded = jsonDecode(entry.valueJson);
        if (decoded is List) {
          return decoded.whereType<String>().toList();
        }
      } on FormatException {
        return const [];
      }
    }
  }
  return const [];
}

class _IgnoredSendersScreen extends StatefulWidget {
  const _IgnoredSendersScreen({required this.appState});

  final AppState appState;

  @override
  State<_IgnoredSendersScreen> createState() => _IgnoredSendersScreenState();
}

class _IgnoredSendersScreenState extends State<_IgnoredSendersScreen> {
  List<String> _senders = const [];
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
      final entries = await widget.appState.repository.getSettings();
      if (!mounted) return;
      setState(() {
        _senders = _decodeIgnoredSenders(entries);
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

  Future<void> _remove(String sender) async {
    final updated = _senders.where((s) => s != sender).toList();
    try {
      await widget.appState.repository
          .setSetting('ignored_senders', jsonEncode(updated));
      if (!mounted) return;
      setState(() => _senders = updated);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(content: Text('Could not restore sender: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Ignored Senders')),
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
              : _senders.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          'No ignored senders.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                      itemCount: _senders.length,
                      separatorBuilder: (_, _) => const Divider(),
                      itemBuilder: (context, index) {
                        final sender = _senders[index];
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  sender,
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              TextButton(
                                key: Key('unignore_sender_$sender'),
                                onPressed: () => _remove(sender),
                                child: const Text('Un-ignore'),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
    );
  }
}
