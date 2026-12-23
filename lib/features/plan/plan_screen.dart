import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import 'budgets_view.dart';
import 'goals_view.dart';
import 'subscriptions_view.dart';

enum _PlanSection { budgets, goals, subscriptions }

/// Planning hub with segmented switching for Budgets, Goals, and Subscriptions.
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Plan', style: theme.textTheme.titleLarge),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<_PlanSection>(
                  segments: const [
                    ButtonSegment(
                      value: _PlanSection.budgets,
                      label: Text('Budgets'),
                    ),
                    ButtonSegment(
                      value: _PlanSection.goals,
                      label: Text('Goals'),
                    ),
                    ButtonSegment(
                      value: _PlanSection.subscriptions,
                      label: Text('Subscriptions'),
                    ),
                  ],
                  selected: {_section},
                  onSelectionChanged: (selection) {
                    setState(() => _section = selection.first);
                  },
                ),
              ),
            ],
          ),
        ),
        const Divider(),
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
