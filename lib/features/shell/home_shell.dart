import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../home/home_screen.dart';
import '../plan/plan_screen.dart';
import '../rules/rules_screen.dart';
import '../transactions/txns_screen.dart';

/// Four-tab warm Material 3 shell (`Home`, `Activity`, `Plan`, `Settings`).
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

  @override
  void initState() {
    super.initState();
    widget.appState.addTabRequestListener(_handleTabRequest);
    widget.appState.consumeInitialTab().then((tab) {
      if (mounted && tab != null) {
        _handleTabRequest(tab);
      }
    });
  }

  @override
  void dispose() {
    widget.appState.removeTabRequestListener(_handleTabRequest);
    super.dispose();
  }

  void _handleTabRequest(String tab) {
    if (tab == 'activity') {
      selectTab(1);
    }
  }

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
              onAddSmsFormat: () => RulesScreen.promptAndOpenBuilder(
                innerContext,
                appState: widget.appState,
              ),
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
            RulesScreen(
              appState: widget.appState,
              openUnparsedInitially: _rulesOpenUnparsed,
              onOpenUnparsedConsumed: clearRulesOpenUnparsed,
            ),
      ),
    ];

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scaffoldBg = theme.scaffoldBackgroundColor;

    return Scaffold(
      extendBody: true,
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: _selectedIndex, children: pages),
      ),
      bottomNavigationBar: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0.0, 0.25, 1.0],
            colors: [
              scaffoldBg.withValues(alpha: 0.0),
              scaffoldBg.withValues(alpha: isDark ? 0.92 : 0.90),
              scaffoldBg,
            ],
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: theme.colorScheme.surface,
                borderRadius: BorderRadius.circular(28),
                boxShadow: isDark
                    ? null
                    : [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 20,
                          offset: const Offset(0, 6),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: NavigationBar(
                  height: 68,
                  backgroundColor: Colors.transparent,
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
                      label: 'Activity',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.pie_chart_outline_rounded),
                      selectedIcon: Icon(Icons.pie_chart_rounded),
                      label: 'Plan',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.settings_outlined),
                      selectedIcon: Icon(Icons.settings_rounded),
                      label: 'Settings',
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
