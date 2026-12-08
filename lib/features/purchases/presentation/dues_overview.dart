import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/daos/dues_dao.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/money/paise.dart';
import '../../../core/purchases/dues_rules.dart';
import '../../../core/sales/credit_rules.dart' show AgingBucket, agingBucket, daysBetween;
import '../../../core/theme/tokens.dart';
import '../../../core/utils/expiry.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/widgets.dart';
import '../../settings/application/app_settings.dart';
import '../../staff/application/session.dart';
import '../application/purchases_providers.dart';
import 'dues_dialogs.dart';

/// Tone for a bill-age bucket: older is worse.
StatusTone agingTone(AgingBucket b) => switch (b) {
      AgingBucket.over90 => StatusTone.danger,
      AgingBucket.d90 => StatusTone.warning,
      AgingBucket.d60 => StatusTone.info,
      _ => StatusTone.success,
    };

/// Badge for a stockist row: age of the oldest bill still owed.
Widget agingBadge(String? oldestBill, String today) {
  final b = agingBucket(oldestBill, today);
  if (b == AgingBucket.none) return const SizedBox.shrink();
  return StatusBadge.tag(b.label, tone: agingTone(b));
}

/// Owed on bills by bill age (SPEC §4.8). Hidden when nothing is owed.
class DuesAgeingStrip extends ConsumerWidget {
  const DuesAgeingStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = ref.watch(duesAgeingProvider).value;
    if (a == null || a.total.value == 0) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.gap14),
      child: AppCard(
        key: const ValueKey('dues-ageing'),
        child: Wrap(
          spacing: AppSpace.xl,
          runSpacing: AppSpace.md,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Owed by bill age', style: AppType.bodyStrong),
            for (final b in const [AgingBucket.d30, AgingBucket.d60, AgingBucket.d90, AgingBucket.over90])
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(b.label, style: AppType.caption),
                  Text(
                    formatInr(a.amount(b)),
                    key: ValueKey('ageing-${b.name}'),
                    style: AppType.cardTitle.copyWith(
                      fontFeatures: AppType.tabular,
                      color: b == AgingBucket.over90 && a.amount(b).value > 0 ? StatusTone.danger.colors.fg : null,
                    ),
                  ),
                  Text('${formatCount(a.count(b))} ${a.count(b) == 1 ? 'bill' : 'bills'}', style: AppType.caption),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Bills falling due in the next [dueSoonDays] days. Hidden when none.
class DueSoonCard extends ConsumerWidget {
  const DueSoonCard({super.key});

  static const _columns = [
    GridColumn.fixed('Due', 120),
    GridColumn('Stockist', flex: 1.6, minWidth: 160),
    GridColumn('Bill', flex: 1.2, minWidth: 130),
    GridColumn.fixed('Owed', 120, alignEnd: true),
    GridColumn.fixed('', 100, alignEnd: true),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rows = ref.watch(dueSoonProvider).value ?? const <DueSoonBill>[];
    if (rows.isEmpty) return const SizedBox.shrink();
    final today = dateKey(ref.watch(nowProvider)());
    final canPay = ref.watch(canProvider(Permission.supplierPayments));
    final total = rows.fold(Paise.zero, (s, r) => s + r.outstanding);

    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.gap14),
      child: AppCard(
        key: const ValueKey('due-soon'),
        padding: EdgeInsets.zero,
        clip: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(child: Text('Due in the next $dueSoonDays days', style: AppType.cardTitle)),
                  Text(
                    '${formatCount(rows.length)} · ${formatInr(total)}',
                    key: const ValueKey('due-soon-total'),
                    style: AppType.smallStrong.copyWith(fontFeatures: AppType.tabular),
                  ),
                ],
              ),
            ),
            DataGrid(
              semanticLabel: 'Bills due soon',
              columns: _columns,
              rowCount: rows.length,
              empty: const SizedBox.shrink(),
              cells: (context, i) {
                final b = rows[i];
                final days = daysBetween(today, b.dueDate);
                return [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(dayLabel(b.dueDate), style: AppType.small.copyWith(color: AppColors.body)),
                      Text(
                        days == 0 ? 'Today' : 'in $days ${days == 1 ? 'day' : 'days'}',
                        style: AppType.caption.copyWith(color: days == 0 ? StatusTone.warning.colors.fg : null),
                      ),
                    ],
                  ),
                  Text(b.supplierName, style: AppType.bodyStrong, overflow: TextOverflow.ellipsis),
                  Text(
                    b.kind == LedgerKind.opening ? 'Opening balance' : 'Inv ${b.reference} · ${dayLabel(b.date)}',
                    style: AppType.small,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(formatInr(b.outstanding), style: AppType.bodyStrong.copyWith(fontFeatures: AppType.tabular)),
                  AppButton.secondary(
                    key: ValueKey('due-soon-pay-${b.ledgerId}'),
                    label: 'Pay',
                    height: 36,
                    onPressed: canPay ? () => showPaymentDialog(context, supplierId: b.supplierId, pickedBills: {b.ledgerId}) : null,
                  ),
                ];
              },
            ),
          ],
        ),
      ),
    );
  }
}
