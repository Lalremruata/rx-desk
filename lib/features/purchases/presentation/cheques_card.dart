import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/daos/dues_dao.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/money/paise.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/expiry.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/widgets.dart';
import '../../settings/application/app_settings.dart';
import '../../staff/application/guarded_actions.dart';
import '../../staff/application/session.dart';
import '../application/purchases_providers.dart';
import 'purchase_dialogs.dart';

/// Dues tab › cheques given to stockists that the bank hasn't paid yet
/// (SPEC §4.8). Hidden when there are none.
class ChequesCard extends ConsumerWidget {
  const ChequesCard({super.key});

  static const _columns = [
    GridColumn.fixed('Cheque date', 120),
    GridColumn('Stockist', flex: 1.6, minWidth: 160),
    GridColumn('Cheque', flex: 1.2, minWidth: 140),
    GridColumn.fixed('Amount', 120, alignEnd: true),
    GridColumn.fixed('', 300, alignEnd: true),
  ];

  Future<void> _clear(WidgetRef ref, IssuedCheque c) async {
    try {
      await ref.read(guardedActionsProvider).markChequeCleared(c.ledgerId);
      ref.read(toastsProvider.notifier).show('Cheque ${c.chequeNo} cleared');
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    }
  }

  Future<void> _bounce(BuildContext context, WidgetRef ref, IssuedCheque c) async {
    final reason = await showAppDialog<String>(context, builder: (_) => _BounceDialog(cheque: c));
    if (reason == null) return;
    try {
      await ref.read(guardedActionsProvider).bounceCheque(c.ledgerId, reason: reason);
      ref.read(toastsProvider.notifier).show('Cheque ${c.chequeNo} bounced · ${formatInr(c.amount)} owed to ${c.supplierName} again', warn: true);
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(chequePageProvider).value;
    final cursors = ref.watch(chequeListControllerProvider);
    final ctl = ref.read(chequeListControllerProvider.notifier);
    if (page == null || (page.count == 0 && cursors.isEmpty)) return const SizedBox.shrink();
    final today = dateKey(ref.watch(nowProvider)());
    final canPay = ref.watch(canProvider(Permission.supplierPayments));
    final rows = page.rows;

    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.gap14),
      child: AppCard(
        key: const ValueKey('cheques-card'),
        padding: EdgeInsets.zero,
        clip: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(child: Text('Cheques to clear', style: AppType.cardTitle)),
                  Text(
                    '${formatCount(page.count)} · ${formatInr(page.total)}',
                    key: const ValueKey('cheques-total'),
                    style: AppType.smallStrong.copyWith(fontFeatures: AppType.tabular),
                  ),
                ],
              ),
            ),
            DataGrid(
              semanticLabel: 'Cheques to clear',
              columns: _columns,
              rowCount: rows.length,
              empty: const EmptyState(title: 'No cheques waiting'),
              cells: (context, i) {
                final c = rows[i];
                final post = c.postDated(today);
                return [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(dayLabel(c.chequeDate), style: AppType.small.copyWith(color: AppColors.body)),
                      StatusBadge.tag(post ? 'Post-dated' : 'Due to clear', tone: post ? StatusTone.info : StatusTone.warning),
                    ],
                  ),
                  Text(c.supplierName, style: AppType.bodyStrong, overflow: TextOverflow.ellipsis),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text([c.chequeNo, if (c.bank.isNotEmpty) c.bank].join(' · '), style: AppType.small, overflow: TextOverflow.ellipsis),
                      Text('Given ${dayLabel(c.givenOn)}', style: AppType.caption),
                    ],
                  ),
                  Text(formatInr(c.amount), style: AppType.bodyStrong.copyWith(fontFeatures: AppType.tabular)),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      AppButton.secondary(
                        key: ValueKey('cheque-clear-${c.ledgerId}'),
                        label: 'Cleared',
                        height: 36,
                        onPressed: canPay ? () => _clear(ref, c) : null,
                      ),
                      const SizedBox(width: AppSpace.sm),
                      AppButton.secondary(
                        key: ValueKey('cheque-bounce-${c.ledgerId}'),
                        label: 'Bounced…',
                        height: 36,
                        onPressed: canPay ? () => _bounce(context, ref, c) : null,
                      ),
                    ],
                  ),
                ];
              },
            ),
            if (page.hasMore || cursors.isNotEmpty) ...[
              const Divider(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Row(
                  children: [
                    const Spacer(),
                    PagerButton(label: '‹ Earlier', semanticLabel: 'Earlier cheques', onTap: cursors.isEmpty ? null : ctl.previous),
                    PagerButton(label: 'Later ›', semanticLabel: 'Later cheques', onTap: page.hasMore ? () => ctl.next(rows.last) : null),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BounceDialog extends StatefulWidget {
  const _BounceDialog({required this.cheque});

  final IssuedCheque cheque;

  @override
  State<_BounceDialog> createState() => _BounceDialogState();
}

class _BounceDialogState extends State<_BounceDialog> {
  String reason = '';

  @override
  Widget build(BuildContext context) {
    final c = widget.cheque;
    return AppDialogPanel(
      semanticLabel: 'Cheque bounced',
      children: [
        PurchaseDialogHeader(
          title: 'Cheque ${c.chequeNo} bounced?',
          subtitle: 'The ${formatInr(c.amount)} payment to ${c.supplierName} is voided and the bills it paid are owed again. '
              'It stays in the statement marked bounced.',
        ),
        AppTextField(
          fieldKey: const ValueKey('bounce-reason'),
          label: 'Reason',
          hint: 'Optional — e.g. insufficient funds',
          value: reason,
          autofocus: true,
          onChanged: (v) => setState(() => reason = v),
        ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: AppSpace.gap10,
          children: [
            AppButton.secondary(label: 'Keep', onPressed: () => Navigator.of(context).pop()),
            AppButton(
              key: const ValueKey('bounce-confirm'),
              label: 'Mark bounced',
              variant: AppButtonVariant.danger,
              onPressed: () => Navigator.of(context).pop(reason.trim()),
            ),
          ],
        ),
      ],
    );
  }
}
