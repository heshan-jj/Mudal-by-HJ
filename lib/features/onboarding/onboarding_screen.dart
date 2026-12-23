import 'package:material_ui/material_ui.dart';

import '../../src/rust/api.dart';
import '../../state/app_state.dart';
import '../../theme/app_theme.dart';

/// First-run setup screen covering offline SMS tracking and live appearance picks.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  bool _scanning = false;
  bool? _permissionGranted;
  IngestReportDto? _lastReport;
  String? _scanError;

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

    return ListenableBuilder(
      listenable: widget.appState,
      builder: (context, _) {
        final state = widget.appState;
        return Scaffold(
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
              children: [
                Text(
                  'MONEYYYY',
                  style: theme.textTheme.labelMedium?.copyWith(
                    letterSpacing: 1.8,
                    fontWeight: FontWeight.w600,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Your LKR ledger, strictly on-device.',
                  style: theme.textTheme.headlineMedium,
                ),
                const SizedBox(height: 12),
                Text(
                  'Parses bank SMS alerts locally inside an encrypted database. '
                  'No internet permission, no cloud sync, and no account required.',
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 28),
                const Divider(),
                const SizedBox(height: 24),
                Text('Appearance', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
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
                Text('Accent', style: theme.textTheme.titleMedium),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final seed in AccentSeed.values)
                      ChoiceChip(
                        avatar: CircleAvatar(
                          backgroundColor: seed.seedColor,
                          radius: 8,
                        ),
                        label: Text(seed.label),
                        selected: state.accentSeed == seed,
                        onSelected: (_) => state.setAccentSeed(seed),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use wallpaper colors'),
                  subtitle: const Text(
                    'Follow Android dynamic color when available',
                  ),
                  value: state.useDynamicColor,
                  onChanged: state.setUseDynamicColor,
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 24),
                Text('SMS tracking', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Text(
                  'Allow READ_SMS and RECEIVE_SMS to import past bank alerts '
                  'and capture new ones automatically. You can also skip and '
                  'record entries manually.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _scanning ? null : _requestAndScan,
                  icon: _scanning
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sms_outlined, size: 18),
                  label: Text(
                    _scanning ? 'Scanning inbox...' : 'Scan SMS inbox',
                  ),
                ),
                if (_permissionGranted == false) ...[
                  const SizedBox(height: 12),
                  Text(
                    'SMS permission denied. You can still continue and add transactions manually.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ],
                if (_lastReport != null) ...[
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        '${_lastReport!.parsed} parsed · '
                        '${_lastReport!.queuedUnparsed} unparsed · '
                        '${_lastReport!.ignored} ignored · '
                        '${_lastReport!.duplicates} duplicates',
                        style: theme.textTheme.bodyMedium,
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
                const SizedBox(height: 28),
                const Divider(),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: state.completeOnboarding,
                    child: const Text('Get started'),
                  ),
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    onPressed: state.completeOnboarding,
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
