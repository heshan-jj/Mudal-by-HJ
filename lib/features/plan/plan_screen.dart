import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import 'budgets_view.dart';
import 'goals_view.dart';
import 'subscriptions_view.dart';

enum _PlanSection {
  budgets('Budgets'),
  goals('Goals'),
  subscriptions('Subscriptions');

  const _PlanSection(this.label);
  final String label;
}

/// Planning hub with warm pill switching for Budgets, Goals, and Subscriptions.
class PlanScreen extends StatefulWidget {
  const PlanScreen({super.key, required this.appState});

  final AppState appState;

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  _PlanSection _section = _PlanSection.budgets;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Plan', style: theme.textTheme.headlineMedium),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: theme.dividerColor),
                ),
                child: Row(
                  children: [
                    for (final tab in _PlanSection.values)
                      Expanded(
                        child: _PlanTabButton(
                          label: tab.label,
                          selected: _section == tab,
                          onTap: () => setState(() => _section = tab),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (_section) {
            _PlanSection.budgets => BudgetsView(appState: widget.appState),
            _PlanSection.goals => GoalsView(appState: widget.appState),
            _PlanSection.subscriptions => SubscriptionsView(
              appState: widget.appState,
            ),
          },
        ),
      ],
    );
  }
}

class _PlanTabButton extends StatelessWidget {
  const _PlanTabButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.surface : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            decoration: selected
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: theme.dividerColor),
                  )
                : null,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: theme.textTheme.labelLarge?.copyWith(
                  fontSize: 14,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected ? scheme.primary : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
