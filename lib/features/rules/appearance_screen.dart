import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../theme/entity_badges.dart';
import '../../theme/money_text.dart';

/// Theme polarity, accent seed, live preview, and Android wallpaper dynamic color settings.
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key, required this.appState});

  final AppState appState;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Appearance')),
      body: ListenableBuilder(
        listenable: appState,
        builder: (context, _) {
          final dynamicOn = appState.useDynamicColor;
          return ListView(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 28),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Live preview',
                              style: theme.textTheme.bodySmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              appState.themeMode.label,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: MoneyText(
                          4215000,
                          style: theme.textTheme.headlineMedium,
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Divider(),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const EntityBadge(
                            visual: BadgeVisual(
                              icon: Icons.shopping_cart_rounded,
                              assetPath: 'assets/logos/keells.png',
                              color: Color(0xFF2E7D32),
                            ),
                            size: 38,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Keells Super',
                                  style: theme.textTheme.titleMedium,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'Groceries · Just now',
                                  style: theme.textTheme.bodySmall,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 130),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: MoneyText(
                                -345050,
                                signed: true,
                                style: theme.textTheme.titleMedium,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          EntityBadge(
                            visual: BadgeVisual(
                              icon: Icons.payments_rounded,
                              color: semantic.positive,
                            ),
                            size: 38,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Salary',
                              style: theme.textTheme.titleMedium,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 130),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: MoneyText(
                                18500000,
                                signed: true,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  color: semantic.positive,
                                ),
                              ),
                            ),
                          ),
                        ],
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
                      Text('Theme', style: theme.textTheme.titleMedium),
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
                      const SizedBox(height: 20),
                      const Divider(),
                      const SizedBox(height: 16),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            'Accent color',
                            style: theme.textTheme.titleMedium,
                          ),
                          if (dynamicOn)
                            Text(
                              'Wallpaper active',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.primary,
                              ),
                            ),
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
                                  radius: 9,
                                ),
                                label: Text(seed.label),
                                selected: appState.accentSeed == seed,
                                onSelected: (_) =>
                                    appState.setAccentSeed(seed),
                              ),
                          ],
                        ),
                      ),
                      if (dynamicOn) ...[
                        const SizedBox(height: 10),
                        Text(
                          'Wallpaper colors override preset accents while enabled.',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      const SizedBox(height: 14),
                      const Divider(),
                      SwitchListTile(
                        contentPadding: const EdgeInsets.only(top: 6),
                        title: const Text('Match phone wallpaper'),
                        subtitle: const Text(
                          'Follow Android dynamic color when available',
                        ),
                        value: dynamicOn,
                        onChanged: appState.setUseDynamicColor,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
