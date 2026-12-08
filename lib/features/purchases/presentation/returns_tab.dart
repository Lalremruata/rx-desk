import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/daos/dues_dao.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/money/paise.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/expiry.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/pack.dart';
import '../../../core/widgets/widgets.dart';
import '../../inventory/data/inventory_repository.dart';
import '../../settings/application/app_settings.dart';
import '../../settings/application/settings_providers.dart';
import '../../staff/application/session.dart';
import '../application/debit_note_printer.dart';
import '../application/purchases_providers.dart';
import 'dues_dialogs.dart';

/// Purchases › Returns (SPEC §4.8): returns waiting for the stockist's
/// credit, and the expired / expiring stock to send back, by stockist.
class ReturnsTab extends ConsumerStatefulWidget {
  const ReturnsTab({super.key});

  @override
  ConsumerState<ReturnsTab> createState() => _ReturnsTabState();
}

class _ReturnsTabState extends ConsumerState<ReturnsTab> {
  /// Ticked batches (kept across pages).
  final Map<int, ExpiryCandidate> picked = {};
  bool opening = false;

  Future<void> _return(int? supplierId, List<ExpiryCandidate> group) async {
    final chosen = [for (final c in group) if (picked.containsKey(c.batchId)) c];
    if (chosen.isEmpty) return;
    setState(() => opening = true);
    try {
      final repo = ref.read(inventoryRepositoryProvider);
      final lines = <ReturnPrefill>[];
      for (final c in chosen) {
        final p = await repo.stockRow(c.productId);
        if (p != null) lines.add(ReturnPrefill(product: p, batchId: c.batchId, qty: c.qty, rate: c.rate));
      }
      if (!mounted) return;
      final saved = await showReturnDialog(context, supplierId: supplierId, lines: lines);
      if (saved == true && mounted) {
        setState(() {
          for (final c in chosen) {
            picked.remove(c.batchId);
          }
        });
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final canReturn = ref.watch(canProvider(Permission.changeStock)) && ref.watch(canProvider(Permission.supplierPayments));
    final canSettle = ref.watch(canProvider(Permission.supplierPayments));
    final today = dateKey(ref.watch(nowProvider)());
    final pending = ref.watch(pendingReturnsProvider(null)).value ?? const <PendingReturn>[];
    final window = ref.watch(settingsProvider.select((s) => s.expiryWindowMonths));
    final cursors = ref.watch(expiryListControllerProvider);
    final ctl = ref.read(expiryListControllerProvider.notifier);
    final page = ref.watch(expiryPageProvider).value;
    final rows = page?.rows ?? const <ExpiryCandidate>[];

    // Group the page by stockist, keeping the query order.
    final groups = <(int?, String), List<ExpiryCandidate>>{};
    for (final r in rows) {
      groups.putIfAbsent((r.supplierId, r.supplierName ?? 'Stockist not known'), () => []).add(r);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (pending.isNotEmpty) ...[
          AppCard(
            title: 'Awaiting credit',
            subtitle: Text(
              '${formatCount(pending.length)} ${pending.length == 1 ? 'return' : 'returns'} · ${formatInr(pending.map((p) => p.value).sum())} at purchase rate',
              style: AppType.small.copyWith(color: AppColors.textSecondary),
            ),
            padding: const EdgeInsets.fromLTRB(AppSpace.cardPad, AppSpace.cardPad, AppSpace.cardPad, AppSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final p in pending)
                  _PendingRow(
                    key: ValueKey('pending-${p.ledgerId}'),
                    row: p,
                    today: today,
                    onPrint: () => ref.read(debitNotePrinterProvider).print(p.ledgerId),
                    onSettle: canSettle
                        ? () => showSettleReturnDialog(
                              context,
                              ledgerId: p.ledgerId,
                              supplierId: p.supplierId,
                              supplierName: p.supplierName,
                              value: p.value,
                              returnedOn: p.date,
                            )
                        : null,
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.gap14),
        ],
        AppCard(
          title: 'To return',
          subtitle: Text(
            'Expired, or expiring within $window ${window == 1 ? 'month' : 'months'} (Settings › Inventory), by the stockist of the latest bill.',
            style: AppType.small.copyWith(color: AppColors.textSecondary),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (page == null)
                const SizedBox(height: 80)
              else if (rows.isEmpty && cursors.isEmpty)
                const EmptyState(icon: Icons.event_available_outlined, title: 'Nothing to return', message: 'No stock is expired or close to expiry.')
              else
                for (final MapEntry(key: (sid, name), value: group) in groups.entries) ...[
                  _GroupHeader(
                    key: ValueKey('ret-group-${sid ?? 'unknown'}'),
                    name: name,
                    known: sid != null,
                    picked: [for (final c in group) if (picked.containsKey(c.batchId)) c],
                    onReturn: canReturn && !opening ? () => _return(sid, group) : null,
                  ),
                  for (final c in group)
                    _CandidateRow(
                      key: ValueKey('cand-${c.batchId}'),
                      row: c,
                      now: ref.watch(nowProvider)(),
                      selected: picked.containsKey(c.batchId),
                      onToggle: canReturn
                          ? () => setState(() => picked.containsKey(c.batchId) ? picked.remove(c.batchId) : picked[c.batchId] = c)
                          : null,
                    ),
                  const SizedBox(height: AppSpace.md),
                ],
              if (cursors.isNotEmpty || (page?.hasMore ?? false))
                Row(
                  children: [
                    Expanded(child: Text('Page ${cursors.length + 1}', style: AppType.small.copyWith(color: AppColors.textSecondary))),
                    PagerButton(label: '‹ Previous', semanticLabel: 'Previous page', onTap: cursors.isEmpty ? null : ctl.previous),
                    const SizedBox(width: 4),
                    PagerButton(
                      label: 'Next ›',
                      semanticLabel: 'Next page',
                      onTap: page?.hasMore ?? false ? () => ctl.next(rows.last) : null,
                    ),
                  ],
                ),
              if (!canReturn) Text('Returning stock needs “Change stock” and “Record supplier payments”.', style: AppType.caption),
            ],
          ),
        ),
      ],
    );
  }
}

class _PendingRow extends StatelessWidget {
  const _PendingRow({super.key, required this.row, required this.today, required this.onSettle, required this.onPrint});

  final PendingReturn row;
  final String today;
  final VoidCallback? onSettle;
  final VoidCallback onPrint;

  @override
  Widget build(BuildContext context) {
    final age = row.ageDays(today);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.sm),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        spacing: AppSpace.md,
        runSpacing: AppSpace.sm,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 240, maxWidth: 460),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(row.supplierName, style: AppType.bodyStrong, overflow: TextOverflow.ellipsis),
                Text(
                  [
                    if (row.docNo.isNotEmpty) row.docNo,
                    'Returned ${dayLabel(row.date)}${age > 0 ? ' · $age ${age == 1 ? 'day' : 'days'} ago' : ''}',
                    '${formatCount(row.lines)} ${row.lines == 1 ? 'item' : 'items'}',
                    if (row.reference.isNotEmpty) row.reference,
                  ].join(' · '),
                  style: AppType.caption,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(formatInr(row.value), style: AppType.bodyStrong.copyWith(fontFeatures: AppType.tabular)),
              const SizedBox(width: AppSpace.md),
              AppButton.secondary(
                key: ValueKey('pending-dn-${row.ledgerId}'),
                label: 'Debit note',
                icon: Icons.print_outlined,
                height: 36,
                onPressed: onPrint,
              ),
              const SizedBox(width: AppSpace.sm),
              AppButton.secondary(
                key: ValueKey('settle-${row.ledgerId}'),
                label: 'Credit received…',
                icon: Icons.task_alt_rounded,
                height: 36,
                onPressed: onSettle,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({super.key, required this.name, required this.known, required this.picked, required this.onReturn});

  final String name;
  final bool known;
  final List<ExpiryCandidate> picked;
  final VoidCallback? onReturn;

  @override
  Widget build(BuildContext context) {
    final value = picked.map((c) => c.value).sum();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
      decoration: const BoxDecoration(color: AppColors.surfaceAlt, borderRadius: AppRadius.smallAll),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        spacing: AppSpace.md,
        runSpacing: AppSpace.sm,
        children: [
          Text(name, style: AppType.bodyStrong.copyWith(color: known ? null : AppColors.textSecondary)),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (picked.isNotEmpty) Text('${formatCount(picked.length)} ticked · ${formatInr(value)}', style: AppType.small),
              const SizedBox(width: AppSpace.md),
              AppButton(
                label: known ? 'Return to $name…' : 'Return…',
                icon: Icons.assignment_return_outlined,
                height: 36,
                onPressed: picked.isEmpty ? null : onReturn,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({super.key, required this.row, required this.now, required this.selected, required this.onToggle});

  final ExpiryCandidate row;
  final DateTime now;
  final bool selected;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    final expired = isExpired(row.expiry, now);
    final left = monthsLeft(row.expiry, now);
    final badge = expired
        ? const StatusBadge.tag('Expired', tone: StatusTone.danger)
        : StatusBadge.tag(left == 0 ? 'This month' : '$left ${left == 1 ? 'month' : 'months'}', tone: StatusTone.warning);
    return InkWell(
      onTap: onToggle,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Row(
          children: [
            Checkbox(value: selected, semanticLabel: 'Return ${row.productName} batch ${row.batchNo}', onChanged: onToggle == null ? null : (_) => onToggle!()),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(row.productName, style: AppType.smallStrong, overflow: TextOverflow.ellipsis),
                  Text('Batch ${row.batchNo} · exp ${formatExpiry(row.expiry)}', style: AppType.caption, overflow: TextOverflow.ellipsis),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            badge,
            const SizedBox(width: AppSpace.md),
            SizedBox(
              width: 96,
              child: Text(formatPackQty(row.qty, row.packSize, row.category), textAlign: TextAlign.end, style: AppType.small),
            ),
            SizedBox(
              width: 96,
              child: Text(
                row.rate == null ? '—' : formatInr(row.value),
                textAlign: TextAlign.end,
                style: AppType.small.copyWith(fontFeatures: AppType.tabular),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
