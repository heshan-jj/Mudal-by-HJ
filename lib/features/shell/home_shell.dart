import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../home/home_screen.dart';
import '../plan/plan_screen.dart';
import '../transactions/txns_screen.dart';

/// Four-tab Editorial Material 3 shell (`Home`, `Txns`, `Plan`, `Rules`).
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.appState,
    this.homeBuilder,
    this.txnsBuilder,
    this.planBuilder,
    this.rulesBuilder,
  });

  final AppState appState;
  final WidgetBuilder? homeBuilder;
  final WidgetBuilder? txnsBuilder;
  final WidgetBuilder? planBuilder;
  final WidgetBuilder? rulesBuilder;

  static HomeShellState? maybeOf(BuildContext context) {
    return context.findAncestorStateOfType<HomeShellState>();
  }

  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;
  int? _txnsAccountFilter;
  bool _rulesOpenUnparsed = false;

  int get selectedIndex => _selectedIndex;
  int? get txnsAccountFilter => _txnsAccountFilter;
  bool get rulesOpenUnparsed => _rulesOpenUnparsed;

  void selectTab(int index) {
    if (index < 0 || index > 3 || index == _selectedIndex) return;
    setState(() {
      _selectedIndex = index;
    });
  }

  void openTransactionsForAccount(int accountId) {
    setState(() {
      _txnsAccountFilter = accountId;
      _selectedIndex = 1;
    });
  }

  void clearTxnsAccountFilter() {
    if (_txnsAccountFilter == null) return;
    setState(() {
      _txnsAccountFilter = null;
    });
  }

  void openUnparsedQueue() {
    setState(() {
      _rulesOpenUnparsed = true;
      _selectedIndex = 3;
    });
  }

  void clearRulesOpenUnparsed() {
    if (!_rulesOpenUnparsed) return;
    setState(() {
      _rulesOpenUnparsed = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      Builder(
        builder: (innerContext) =>
            widget.homeBuilder?.call(innerContext) ??
            HomeScreen(
              appState: widget.appState,
              onOpenAccountTransactions: openTransactionsForAccount,
              onOpenUnparsedSms: openUnparsedQueue,
              onAddSmsFormat: openUnparsedQueue,
            ),
      ),
      Builder(
        builder: (innerContext) =>
            widget.txnsBuilder?.call(innerContext) ??
            TxnsScreen(
              appState: widget.appState,
              initialAccountId: _txnsAccountFilter,
              onInitialAccountIdConsumed: clearTxnsAccountFilter,
            ),
      ),
      Builder(
        builder: (innerContext) =>
            widget.planBuilder?.call(innerContext) ??
            PlanScreen(appState: widget.appState),
      ),
      Builder(
        builder: (innerContext) =>
            widget.rulesBuilder?.call(innerContext) ??
            const _TabPlaceholder(
              title: 'Rules',
              subtitle: 'Unparsed queue, templates, and rules land in Task 10.',
            ),
      ),
    ];

    return Scaffold(
      body: SafeArea(
        child: IndexedStack(
          index: _selectedIndex,
          children: pages,
        ),
      ),
      bottomNavigationBar: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor, width: 1),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _selectedIndex,
          onDestinationSelected: selectTab,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.receipt_long_outlined),
              selectedIcon: Icon(Icons.receipt_long_rounded),
              label: 'Txns',
            ),
            NavigationDestination(
              icon: Icon(Icons.track_changes_outlined),
              selectedIcon: Icon(Icons.track_changes_rounded),
              label: 'Plan',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune_rounded),
              label: 'Rules',
            ),
          ],
        ),
      ),
    );
  }
}

class _TabPlaceholder extends StatelessWidget {
  const _TabPlaceholder({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 16),
          Text(
            subtitle,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
