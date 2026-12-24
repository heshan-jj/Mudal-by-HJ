import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_controls.dart';
import '../../theme/app_theme.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import 'accounts_screen.dart';
import 'appearance_screen.dart';
import 'auto_rules_screen.dart';
import 'sms_builder_screen.dart';
import 'sms_formats_screen.dart';

/// Settings hub for bank SMS, auto-sorting, accounts, and appearance.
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
      final ignoredSenders = _decodeIgnoredSenders(
        results[3] as List<SettingEntryDto>,
      );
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
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => screen));
    await _loadCounts();
  }

  Future<void> _openUnparsed() =>
      _pushAndRefresh(_UnparsedSmsScreen(appState: widget.appState));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);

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
            '${widget.appState.useDynamicColor ? 'Wallpaper' : widget.appState.accentSeed.label}';

        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 112),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Settings',
                    style: theme.textTheme.headlineMedium,
                  ),
                ),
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
                  icon: const Icon(Icons.add_rounded, size: 20),
                  label: const Text('Paste SMS'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                'Bank SMS & sorting',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            Card(
              child: Column(
                children: [
                  _SettingsNavRow(
                    badge: BadgeVisual(
                      icon: Icons.mark_chat_unread_rounded,
                      color: unparsedCount > 0
                          ? semantic.warning
                          : scheme.primary,
                    ),
                    title: 'Messages to review',
                    subtitle: unparsedCount > 0
                        ? 'Teach new bank SMS alerts'
                        : 'All caught up',
                    trailingBadge: unparsedCount > 0 ? '$unparsedCount' : null,
                    highlightBadge: unparsedCount > 0,
                    onTap: _openUnparsed,
                  ),
                  const Divider(indent: 72),
                  _SettingsNavRow(
                    badge: BadgeVisual(
                      icon: Icons.sms_rounded,
                      color: scheme.primary,
                    ),
                    title: 'Bank SMS formats',
                    subtitle: 'Built-in & custom message readers',
                    trailingText: '$_templateCount',
                    onTap: () => _pushAndRefresh(
                      SmsFormatsScreen(appState: widget.appState),
                    ),
                  ),
                  const Divider(indent: 72),
                  _SettingsNavRow(
                    badge: const BadgeVisual(
                      icon: Icons.auto_awesome_rounded,
                      color: Color(0xFF7D66F0),
                    ),
                    title: 'Auto-sort rules',
                    subtitle: 'Categories, clean names & tags',
                    trailingText: '$_ruleCount',
                    onTap: () => _pushAndRefresh(
                      AutoRulesScreen(appState: widget.appState),
                    ),
                  ),
                  const Divider(indent: 72),
                  _SettingsNavRow(
                    badge: const BadgeVisual(
                      icon: Icons.block_rounded,
                      color: Color(0xFF6D675E),
                    ),
                    title: 'Blocked senders',
                    subtitle: 'Ignored SMS senders you can restore',
                    trailingText: _ignoredSenderCount > 0
                        ? '$_ignoredSenderCount'
                        : null,
                    onTap: () => _pushAndRefresh(
                      _IgnoredSendersScreen(appState: widget.appState),
                    ),
                  ),
                  const Divider(indent: 72),
                  SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    secondary: EntityBadge(
                      visual: BadgeVisual(
                        icon: Icons.notifications_active_rounded,
                        color: scheme.primary,
                      ),
                      size: 40,
                    ),
                    title: const Text('Transaction alerts'),
                    subtitle: const Text(
                      'Pop up amount & category when a bank SMS arrives',
                    ),
                    value: widget.appState.effectiveNotificationsEnabled,
                    onChanged: (value) {
                      if (value) {
                        widget.appState.enableNotificationsFromSettings();
                      } else {
                        widget.appState.setNotificationsEnabled(false);
                      }
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: 22),
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 8),
              child: Text(
                'Accounts & look',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            Card(
              child: Column(
                children: [
                  _SettingsNavRow(
                    badge: BadgeVisual(
                      icon: Icons.account_balance_rounded,
                      color: semantic.positive,
                    ),
                    title: 'Bank accounts',
                    subtitle: 'Savings, current, cash & merges',
                    trailingText: '$activeAccountCount',
                    onTap: () => _pushAndRefresh(
                      AccountsScreen(appState: widget.appState),
                    ),
                  ),
                  const Divider(indent: 72),
                  _SettingsNavRow(
                    badge: const BadgeVisual(
                      icon: Icons.palette_rounded,
                      color: Color(0xFFD9822B),
                    ),
                    title: 'Appearance',
                    subtitle: 'Theme & accent colors',
                    trailingText: appearanceSummary,
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) =>
                            AppearanceScreen(appState: widget.appState),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Private & offline · Your data stays encrypted on this device.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _SettingsNavRow extends StatelessWidget {
  const _SettingsNavRow({
    required this.badge,
    required this.title,
    required this.subtitle,
    this.trailingText,
    this.trailingBadge,
    this.highlightBadge = false,
    required this.onTap,
  });

  final BadgeVisual badge;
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
    final semantic = AppSemanticColors.of(context);

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            EntityBadge(visual: badge, size: 42),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (trailingBadge != null)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: highlightBadge
                      ? semantic.warning.withValues(alpha: 0.18)
                      : scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  trailingBadge!,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: highlightBadge
                        ? semantic.warning
                        : scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              )
            else if (trailingText != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 112),
                child: Text(
                  trailingText!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            const SizedBox(width: 4),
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

  Future<void> _ignore(
    UnparsedSmsDto item, {
    required bool ignoreSender,
  }) async {
    if (ignoreSender) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Ignore sender "${item.sender}"?'),
          content: Text(
            'Future SMS from "${item.sender}" will be skipped automatically. '
            'You can restore this sender anytime in Settings → Blocked senders.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              key: const Key('confirm_ignore_sender'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Block sender'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    try {
      await widget.appState.repository.ignoreUnparsed(
        item.id,
        ignoreSender: ignoreSender,
      );
      await widget.appState.refreshAll();
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('Action failed: $e')));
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Messages to review'),
        actions: [
          TextButton.icon(
            onPressed: _pasteSample,
            icon: const Icon(Icons.add_rounded, size: 20),
            label: const Text('Paste SMS'),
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
          ? const Padding(
              padding: EdgeInsets.fromLTRB(18, 12, 18, 28),
              child: Align(
                alignment: Alignment.topCenter,
                child: AppEmptyCard(
                  icon: Icons.mark_chat_read_rounded,
                  title: 'No messages waiting for review.',
                  subtitle:
                      'Paste a sample bank SMS anytime to teach a new format.',
                ),
              ),
            )
          : SafeArea(
              top: false,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
              itemCount: _items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final item = _items[index];
                return Card(
                  child: InkWell(
                    onTap: () => _teach(item),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              EntityBadge(
                                visual: resolveBankSenderBadge(
                                  item.sender,
                                  fallbackColor: scheme.primary,
                                ),
                                size: 40,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  item.sender,
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              Text(
                                formatRelativeTime(item.receivedAtMs),
                                style: theme.textTheme.bodySmall,
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            item.body,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            alignment: WrapAlignment.spaceBetween,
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
                                child: const Text('Block sender'),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: () => _teach(item),
                                icon: const Icon(Icons.auto_fix_high, size: 18),
                                label: const Text('Teach'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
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
      await widget.appState.repository.setSetting(
        'ignored_senders',
        jsonEncode(updated),
      );
      if (!mounted) return;
      setState(() => _senders = updated);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('Could not restore sender: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Blocked senders')),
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
          ? const Padding(
              padding: EdgeInsets.fromLTRB(18, 12, 18, 28),
              child: Align(
                alignment: Alignment.topCenter,
                child: AppEmptyCard(
                  icon: Icons.block_rounded,
                  title: 'No blocked senders.',
                  subtitle: 'Ignored SMS senders will appear here so you can restore them anytime.',
                ),
              ),
            )
          : SafeArea(
              top: false,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
                children: [
                  Card(
                    child: Column(
                      children: [
                        for (var i = 0; i < _senders.length; i++) ...[
                          if (i > 0) const Divider(indent: 16, endIndent: 16),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _senders[i],
                                    style: theme.textTheme.titleMedium,
                                  ),
                                ),
                                TextButton(
                                  key: Key('unignore_sender_${_senders[i]}'),
                                  onPressed: () => _remove(_senders[i]),
                                  child: const Text('Restore'),
                                ),
                              ],
                            ),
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
