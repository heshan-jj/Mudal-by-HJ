import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../theme/entity_badges.dart';

/// First-run setup screen covering private on-device SMS tracking and live theme picks.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  late final TextEditingController _nameController;
  bool _scanning = false;
  bool? _permissionGranted;
  IngestReportDto? _lastReport;
  String? _scanError;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.appState.userName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _finishOnboarding() async {
    final entered = _nameController.text.trim();
    if (entered.isNotEmpty) {
      await widget.appState.setUserName(entered);
    }
    if (!widget.appState.notificationsEnabled) {
      await widget.appState.setNotificationsEnabled(false);
    }
    await widget.appState.completeOnboarding();
  }

  Future<void> _toggleNotifications(bool enable) async {
    if (!enable) {
      await widget.appState.setNotificationsEnabled(false);
      return;
    }
    final granted = await widget.appState.requestNotificationPermission();
    await widget.appState.setNotificationsEnabled(granted);
  }

  Future<void> _requestAndScan() async {
    setState(() {
      _scanning = true;
      _scanError = null;
    });
    try {
      final granted = await widget.appState.repository.requestSmsPermissions();
      if (!mounted) return;
      if (!granted) {
        setState(() {
          _permissionGranted = false;
          _scanning = false;
        });
        return;
      }
      final report = await widget.appState.scanInboxAndIngest();
      if (!mounted) return;
      setState(() {
        _permissionGranted = true;
        _lastReport = report;
        _scanning = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanError = e.toString();
        _scanning = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final state = widget.appState;
        return Scaffold(
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
              children: [
                Row(
                  children: [
                    Image.asset(
                      'assets/icon/mudal_logo.png',
                      width: 52,
                      height: 45,
                      fit: BoxFit.contain,
                      semanticLabel: 'Mudal logo',
                    ),
                    const SizedBox(width: 14),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'MUDAL',
                          style: theme.textTheme.labelMedium?.copyWith(
                            letterSpacing: 1.6,
                            fontWeight: FontWeight.w700,
                            color: scheme.primary,
                          ),
                        ),
                        Text(
                          'Private money tracker',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Text(
                  'Track your spending, privately on your phone.',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 10),
                Text(
                  'Reads your bank SMS alerts locally inside an encrypted '
                  'on-device vault. No internet access, no cloud sync, and no '
                  'sign-up.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 24),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'What should we call you?',
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'Optional · used for your Home greeting only.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          key: const Key('onboarding_name_field'),
                          controller: _nameController,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.done,
                          decoration: const InputDecoration(
                            hintText: 'Your name (e.g. Heshan)',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Look & feel', style: theme.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          'Pick a theme and accent you enjoy reading.',
                          style: theme.textTheme.bodySmall,
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final mode in AppThemeMode.values)
                              ChoiceChip(
                                label: Text(mode.label),
                                selected: state.themeMode == mode,
                                onSelected: (_) => state.setThemeMode(mode),
                              ),
                          ],
                        ),
                        const SizedBox(height: 18),
                        Text('Accent color', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final seed in AccentSeed.values)
                              ChoiceChip(
                                avatar: CircleAvatar(
                                  backgroundColor: seed.seedColor,
                                  radius: 9,
                                ),
                                label: Text(seed.label),
                                selected: state.accentSeed == seed,
                                onSelected: (_) => state.setAccentSeed(seed),
                              ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Divider(),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Match phone wallpaper'),
                          subtitle: const Text(
                            'Use Android dynamic colors when available',
                          ),
                          value: state.useDynamicColor,
                          onChanged: state.setUseDynamicColor,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            EntityBadge(
                              visual: BadgeVisual(
                                icon: Icons.sms_rounded,
                                color: scheme.primary,
                              ),
                              size: 40,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                'Automatic bank SMS',
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'Allow SMS access to import past bank alerts and log '
                          'new spending automatically. You can also skip and '
                          'add transactions yourself.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _scanning ? null : _requestAndScan,
                            icon: _scanning
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.sms_outlined, size: 20),
                            label: Text(
                              _scanning
                                  ? 'Scanning inbox...'
                                  : 'Scan SMS inbox',
                            ),
                          ),
                        ),
                        if (_permissionGranted == false) ...[
                          const SizedBox(height: 12),
                          Text(
                            'SMS access was skipped. You can still continue and '
                            'add transactions manually.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.error,
                            ),
                          ),
                        ],
                        if (_lastReport != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: semantic.positive.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${_lastReport!.parsed} parsed · '
                              '${_lastReport!.queuedUnparsed} to review · '
                              '${_lastReport!.ignored} ignored · '
                              '${_lastReport!.duplicates} duplicates',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: semantic.positive,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                        if (_scanError != null || state.lastError != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            _scanError ?? state.lastError!,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: scheme.error,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Card(
                  child: SwitchListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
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
                    value: state.effectiveNotificationsEnabled,
                    onChanged: _toggleNotifications,
                  ),
                ),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _finishOnboarding,
                    child: const Text('Get started'),
                  ),
                ),
                const SizedBox(height: 6),
                Center(
                  child: TextButton(
                    onPressed: _finishOnboarding,
                    child: const Text('Skip for now'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
