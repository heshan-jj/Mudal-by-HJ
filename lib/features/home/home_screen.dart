import 'package:material_ui/material_ui.dart';

import '../../state/app_state.dart';
import '../../theme/formatters.dart';
import '../../theme/money_text.dart';
import '../shell/home_shell.dart';
import '../transactions/tx_editor_sheet.dart';

/// Editorial Material 3 cashflow overview screen.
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
    final month = shortMonthLabel(DateTime.now().month);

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

        return RefreshIndicator(
          onRefresh: _onRefresh,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Cashflow · $month',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Quick add',
                    icon: const Icon(Icons.add_rounded),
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
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'tx',
                        child: Text('Add Transaction'),
                      ),
                      PopupMenuItem(
                        value: 'sms',
                        child: Text('Add SMS Format'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 20),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: appState.toggleBalanceMask,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  'Spent',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Icon(
                                  masked
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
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
                                style: theme.textTheme.headlineMedium,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 48,
                        margin: const EdgeInsets.symmetric(horizontal: 16),
                        color: theme.dividerColor,
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Income',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 6),
                            FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: MoneyText(
                                income,
                                masked: masked,
                                style: theme.textTheme.headlineMedium?.copyWith(
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (budgetLimit != null) ...[
                const SizedBox(height: 10),
                Text(
                  'Spent ${formatLkr(spent, masked: masked)} of '
                  '${formatLkr(budgetLimit, masked: masked)} budget',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (unparsedCount > 0) ...[
                const SizedBox(height: 20),
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _openUnparsed(context),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: theme.dividerColor),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.sms_outlined,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '$unparsedCount unparsed bank SMS — Review & teach',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 20,
                          color: scheme.onSurfaceVariant,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              const Divider(),
              const SizedBox(height: 16),
              Text(
                'ACCOUNTS',
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.2,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              if (accounts.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No bank accounts yet. Scan SMS or add one in Rules.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (var i = 0; i < accounts.length; i++) ...[
                  if (i > 0) const Divider(),
                  InkWell(
                    onTap: () => _openAccount(context, accounts[i].id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: parseHexColor(
                                accounts[i].colorHex,
                                scheme.primary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  accounts[i].name,
                                  style: theme.textTheme.titleMedium,
                                ),
                                if (accounts[i].accountHint != null &&
                                    accounts[i].accountHint!.isNotEmpty)
                                  Text(
                                    '••${accounts[i].accountHint}',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          MoneyText(
                            accounts[i].balanceMinor,
                            masked: masked,
                            style: theme.textTheme.titleMedium,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              const SizedBox(height: 20),
              const Divider(),
              const SizedBox(height: 16),
              Text(
                'RECENT',
                style: theme.textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.2,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              if (recent.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'No transactions yet.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (var i = 0; i < recent.length; i++) ...[
                  if (i > 0) const Divider(),
                  InkWell(
                    onTap: () => TxEditorSheet.show(
                      context,
                      appState: appState,
                      existing: recent[i],
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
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
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          MoneyText(
                            signedTxMinor(recent[i]),
                            signed: recent[i].direction != 'transfer',
                            masked: masked,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: recent[i].direction == 'income'
                                  ? scheme.primary
                                  : scheme.onSurface,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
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
