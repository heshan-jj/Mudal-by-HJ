import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../../theme/app_theme.dart';

/// Theme polarity, accent seed, and Android wallpaper dynamic color settings.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key, required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Appearance')),
      body: ListenableBuilder(
        listenable: appState,
        builder: (context, _) {
          final dynamicOn = appState.useDynamicColor;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              const Divider(),
              const SizedBox(height: 20),
              Text(
                'THEME',
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.2,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final mode in AppThemeMode.values)
                    ChoiceChip(
                      label: Text(mode.label),
                      selected: appState.themeMode == mode,
                      onSelected: (_) => appState.setThemeMode(mode),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 20),
              Row(
                children: [
                  Text(
                    'ACCENT',
                    style: theme.textTheme.labelSmall?.copyWith(
                      letterSpacing: 1.2,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  if (dynamicOn) ...[
                    const SizedBox(width: 8),
                    Text(
                      'Dynamic active',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              Opacity(
                opacity: dynamicOn ? 0.55 : 1.0,
                child: Wrap(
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
                        selected: appState.accentSeed == seed,
                        onSelected: (_) => appState.setAccentSeed(seed),
                      ),
                  ],
                ),
              ),
              if (dynamicOn) ...[
                const SizedBox(height: 10),
                Text(
                  'Wallpaper colors override preset accents while enabled.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 20),
              const Divider(),
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                title: const Text('Use wallpaper colors'),
                subtitle: const Text(
                  'Follow Android dynamic color when available',
                ),
                value: dynamicOn,
                onChanged: appState.setUseDynamicColor,
              ),
              const Divider(),
            ],
          );
        },
      ),
    );
  }
}
