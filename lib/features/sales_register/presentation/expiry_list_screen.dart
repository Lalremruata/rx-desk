import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/daos/reports_dao.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/money/paise.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/expiry.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/pack.dart';
import '../../../core/widgets/widgets.dart';
import '../../settings/application/app_settings.dart';
import '../../staff/application/session.dart';
import '../../staff/presentation/access_denied.dart';
import '../application/expiry_list.dart';
import '../application/report_save.dart';
import '../data/register_repository.dart';
import 'report_widgets.dart';

/// Expired and near-expiry batches for the Medical Officer (SPEC §5.5b).
class ExpiryListScreen extends ConsumerWidget {
  const ExpiryListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(canProvider(Permission.viewReports))) return const AccessDenied(permission: Permission.viewReports);
    final st = ref.watch(expiryListControllerProvider);
    final ctl = ref.read(expiryListControllerProvider.notifier);
    final async = ref.watch(expiryPageProvider);
    final data = async.value;
    final rows = data?.rows ?? const <ExpiryRow>[];
    final now = ref.watch(nowProvider)();
    final tab = AppType.small.copyWith(fontFeatures: AppType.tabular);

    return PageScroll(
      gap: AppSpace.gap14,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const ReportTitleRow(title: 'Expiry / near-expiry list'),
            const SizedBox(height: AppSpace.sm),
            Wrap(
              spacing: AppSpace.md,
              runSpacing: AppSpace.md,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Expired, and expiring within', style: AppType.label),
                SegmentedPills<int>(
                  semanticLabel: 'Expiring within',
                  options: [for (final m in expiryWindowChoices) PillOption(m, '$m month${m == 1 ? '' : 's'}')],
                  selected: st.months,
                  onChanged: ctl.setMonths,
                ),
                ReportExportButtons(
                  fileBase: 'expiry-list-${dateKey(now)}',
                  sheetName: 'Expiry list',
                  countNoun: 'batches',
                  build: () async {
                    final src = reportSource(ref);
                    final at = ref.read(nowProvider)();
                    final all = await ref.read(registerRepositoryProvider).expiryAll(now: at, months: st.months);
                    return expiryTable(all, months: st.months, now: at, store: src.store, generatedBy: src.by);
                  },
                ),
              ],
            ),
            if (data != null) ...[
              const SizedBox(height: AppSpace.sm),
              Text(
                '${formatCount(data.total)} batches · ${formatInr(data.mrpValue)} at MRP · ${formatInr(data.purchaseValue)} at purchase rate '
                '(where known). Expired batches can never be sold.',
                key: const ValueKey('expiry-summary'),
                style: AppType.caption,
              ),
            ],
          ],
        ),
        AppCard(
          padding: EdgeInsets.zero,
          clip: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (async.isLoading && data == null) const LinearProgressIndicator(minHeight: 2),
              DataGrid(
                semanticLabel: 'Expiry list',
                columns: const [
                  GridColumn('Medicine', flex: 2.2, minWidth: 220),
                  GridColumn('Maker', minWidth: 120),
                  GridColumn.fixed('Batch', 110),
                  GridColumn.fixed('Expiry', 90),
                  GridColumn('Qty', alignEnd: true, minWidth: 110),
                  GridColumn('MRP value', alignEnd: true, minWidth: 100),
                  GridColumn.fixed('Status', 170),
                ],
                rowCount: rows.length,
                empty: data == null
                    ? null
                    : EmptyState(icon: Icons.event_available_outlined, title: 'Nothing expired or expiring within ${st.months} month${st.months == 1 ? '' : 's'}'),
                cells: (context, i) {
                  final r = rows[i];
                  final expired = isExpired(r.expiry, now);
                  return [
                    Text(r.name, key: ValueKey('erow-${r.batchId}'), style: AppType.smallStrong, overflow: TextOverflow.ellipsis),
                    Text(r.maker, style: AppType.small, overflow: TextOverflow.ellipsis),
                    Text(r.batchNo, style: AppType.mono, overflow: TextOverflow.ellipsis),
                    Text(formatExpiry(r.expiry), style: tab),
                    Text(formatPackQty(r.qty, r.unitsPerPack, r.category), style: tab, textAlign: TextAlign.right),
                    Text(formatInr(r.mrpValue), style: tab, textAlign: TextAlign.right),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: StatusBadge(expiryStatus(r.expiry, now), tone: expired ? StatusTone.danger : StatusTone.warning),
                    ),
                  ];
                },
              ),
              const Divider(),
              Pager(
                page: st.page,
                pageSize: st.pageSize,
                totalRows: data?.total ?? 0,
                onPage: ctl.setPage,
                onPageSize: ctl.setPageSize,
                trailingNote: data == null ? null : 'computed in ${data.ms.toStringAsFixed(1)} ms',
              ),
            ],
          ),
        ),
      ],
    );
  }
}
