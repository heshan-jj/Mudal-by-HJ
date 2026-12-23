import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../../theme/app_theme.dart';
import '../../theme/entity_badges.dart';
import '../../theme/formatters.dart';
import '../../theme/money_text.dart';
import '../shell/home_shell.dart';
import '../transactions/tx_editor_sheet.dart';

/// Returns a friendly time-of-day greeting, optionally addressed to [firstName].
String homeGreeting(int hour, {String? firstName}) {
  final base = hour < 12
      ? 'Good morning'
      : (hour < 17 ? 'Good afternoon' : 'Good evening');
  final trimmed = firstName?.trim();
  if (trimmed == null || trimmed.isEmpty) return base;
  final first = trimmed.split(RegExp(r'\s+')).first;
  return '$base, $first';
}

/// Warm, high-contrast monthly spending overview screen.
class HomeScreen extends StatelessWidget {
  const HomeScreen({
    super.key,
    required this.appState,
    this.onOpenAccountTransactions,
    this.onOpenUnparsedSms,
    this.onAddSmsFormat,
  });

  final AppState appState;
  final ValueChanged<int>? onOpenAccountTransactions;
  final VoidCallback? onOpenUnparsedSms;
  final VoidCallback? onAddSmsFormat;

  Future<void> _onRefresh() async {
    final report = await appState.scanInboxAndIngest();
    // scanInboxAndIngest() skips refreshAll() when the batch is empty or throws.
    final noMessages =
        report != null &&
        report.parsed == 0 &&
        report.queuedUnparsed == 0 &&
        report.ignored == 0 &&
        report.duplicates == 0;
    if (report == null || noMessages) {
      await appState.refreshAll();
    }
  }

  void _openUnparsed(BuildContext context) {
    final cb = onOpenUnparsedSms;
    if (cb != null) {
      cb();
    } else {
      HomeShell.maybeOf(context)?.openUnparsedQueue();
    }
  }

  void _openAccount(BuildContext context, int accountId) {
    final cb = onOpenAccountTransactions;
    if (cb != null) {
      cb(accountId);
    } else {
      HomeShell.maybeOf(context)?.openTransactionsForAccount(accountId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final semantic = AppSemanticColors.of(context);
    final now = DateTime.now();
    final month = shortMonthLabel(now.month);

    return ListenableBuilder(
      listenable: appState,
      builder: (context, _) {
        final summary = appState.homeSummary;
        final masked = appState.balanceMasked;
        final accounts = (summary?.accounts ?? appState.accounts)
            .where((a) => !a.isArchived)
            .toList();
        final recent = summary?.recentTransactions ?? const [];
        final spent = summary?.monthSpentMinor ?? 0;
        final income = summary?.monthIncomeMinor ?? 0;
        final budgetLimit = summary?.monthBudgetLimitMinor;
        final unparsedCount = summary?.pendingUnparsedCount ?? 0;
        final budgetRatio = (budgetLimit != null && budgetLimit > 0)
            ? (spent / budgetLimit).clamp(0.0, 1.0)
            : 0.0;
        final isOverBudget = budgetLimit != null && spent > budgetLimit;

        return RefreshIndicator(
          onRefresh: _onRefresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 112),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          homeGreeting(now.hour, firstName: appState.firstName),
                          style: theme.textTheme.headlineMedium,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '$month overview',
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Quick add',
                    position: PopupMenuPosition.under,
                    offset: const Offset(0, 8),
                    onSelected: (value) {
                      if (value == 'tx') {
                        TxEditorSheet.show(context, appState: appState);
                      } else if (value == 'sms') {
                        final cb = onAddSmsFormat;
                        if (cb != null) {
                          cb();
                        } else {
                          HomeShell.maybeOf(context)?.openUnparsedQueue();
                        }
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'tx',
                        height: 50,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            EntityBadge(
                              visual: BadgeVisual(
                                icon: Icons.receipt_long_rounded,
                                color: scheme.primary,
                              ),
                              size: 30,
                            ),
                            const SizedBox(width: 12),
                            const Text('Add transaction'),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: 'sms',
                        height: 50,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            EntityBadge(
                              visual: BadgeVisual(
                                icon: Icons.sms_rounded,
                                color: semantic.positive,
                              ),
                              size: 30,
                            ),
                            const SizedBox(width: 12),
                            const Text('Add bank SMS format'),
                          ],
                        ),
                      ),
                    ],
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 46),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.add_rounded,
                            size: 20,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Add',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: scheme.primary,
                              fontSize: 14.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Card(
                child: InkWell(
                  onTap: appState.toggleBalanceMask,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Spent',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    masked
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                    size: 16,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    masked ? 'Show' : 'Hide',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: MoneyText(
                            spent,
                            masked: masked,
                            style: theme.textTheme.displayMedium,
                          ),
                        ),
                        if (budgetLimit != null) ...[
                          const SizedBox(height: 14),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(999),
                            child: LinearProgressIndicator(
                              value: budgetRatio,
                              minHeight: 8,
                              color: isOverBudget
                                  ? scheme.error
                                  : scheme.primary,
                              backgroundColor: scheme.surfaceContainerHigh,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Spent ${formatLkr(spent, masked: masked)} of '
                            '${formatLkr(budgetLimit, masked: masked)} budget',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: isOverBudget
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        const Divider(),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Text(
                              'Income',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerRight,
                                  child: MoneyText(
                                    income,
                                    masked: masked,
                                    style: theme.textTheme.titleLarge?.copyWith(
                                      color: semantic.positive,
                                      fontWeight: FontWeight.w700,
                                    ),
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
              ),
              if (unparsedCount > 0) ...[
                const SizedBox(height: 14),
                Card(
                  color: semantic.warning.withValues(
                    alpha: theme.brightness == Brightness.dark ? 0.16 : 0.10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: BorderSide.none,
                  ),
                  child: InkWell(
                    onTap: () => _openUnparsed(context),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          EntityBadge(
                            visual: BadgeVisual(
                              icon: Icons.mark_chat_unread_rounded,
                              color: semantic.warning,
                            ),
                            size: 40,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '$unparsedCount bank SMS to review',
                                  style: theme.textTheme.titleSmall,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Tap to teach this format',
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: scheme.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 10),
                child: Text(
                  'Your accounts',
                  style: theme.textTheme.titleMedium,
                ),
              ),
              if (accounts.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      'No accounts yet. Scan bank SMS or add one in Settings.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < accounts.length; i++) ...[
                        if (i > 0)
                          const Divider(indent: 72, endIndent: 16),
                        InkWell(
                          onTap: () => _openAccount(context, accounts[i].id),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            child: Row(
                              children: [
                                AccountBadge(account: accounts[i]),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        formatAccountTitle(accounts[i]),
                                        style: theme.textTheme.titleMedium,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        formatAccountSubtitle(accounts[i]),
                                        style: theme.textTheme.bodySmall,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 150,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: MoneyText(
                                      accounts[i].balanceMinor,
                                      masked: masked,
                                      style: theme.textTheme.titleMedium,
                                      maxLines: 1,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: Text(
                        'Recent activity',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                  ),
                  if (recent.isNotEmpty)
                    TextButton(
                      onPressed: () => HomeShell.maybeOf(context)?.selectTab(1),
                      child: const Text('See all'),
                    ),
                ],
              ),
              const SizedBox(height: 4),
              if (recent.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Text(
                      'No transactions yet. Tap Add above to log your first one.',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < recent.length; i++) ...[
                        if (i > 0) const Divider(indent: 72, endIndent: 16),
                        InkWell(
                          onTap: () => TxEditorSheet.show(
                            context,
                            appState: appState,
                            existing: recent[i],
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            child: Row(
                              children: [
                                TransactionBadge(
                                  tx: recent[i],
                                  categories: appState.categories,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        recent[i].merchant,
                                        style: theme.textTheme.titleMedium,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${recent[i].categoryName} · '
                                        '${formatRelativeTime(recent[i].occurredAtMs)}',
                                        style: theme.textTheme.bodySmall,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 150,
                                  ),
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.centerRight,
                                    child: MoneyText(
                                      signedTxMinor(recent[i]),
                                      signed: recent[i].direction != 'transfer',
                                      masked: masked,
                                      style: theme.textTheme.titleMedium
                                          ?.copyWith(
                                            color:
                                                recent[i].direction == 'income'
                                                ? semantic.positive
                                                : scheme.onSurface,
                                          ),
                                      maxLines: 1,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              if (appState.lastError != null) ...[
                const SizedBox(height: 16),
                Text(
                  appState.lastError!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.error,
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}
