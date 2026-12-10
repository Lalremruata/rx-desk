import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/daos/reports_dao.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/pack.dart';
import '../../../core/widgets/widgets.dart';
import '../../settings/application/app_settings.dart';
import '../../staff/application/session.dart';
import '../../staff/presentation/access_denied.dart';
import '../application/consumption_export.dart';
import '../application/report_save.dart';
import '../application/stock_statement.dart';
import '../data/register_repository.dart';
import 'report_widgets.dart';

/// Monthly stock statement for the Medical Officer (SPEC §5.5b).
class StockStatementScreen extends ConsumerWidget {
  const StockStatementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(canProvider(Permission.viewReports))) return const AccessDenied(permission: Permission.viewReports);
    return const PageScroll(gap: AppSpace.gap14, children: [_Toolbar(), _Grid()]);
  }
}

class _Toolbar extends ConsumerStatefulWidget {
  const _Toolbar();

  @override
  ConsumerState<_Toolbar> createState() => _ToolbarState();
}

class _ToolbarState extends ConsumerState<_Toolbar> {
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(stockStatementControllerProvider);
    final ctl = ref.read(stockStatementControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const ReportTitleRow(title: 'Monthly stock statement'),
        const SizedBox(height: AppSpace.sm),
        Wrap(
          spacing: AppSpace.md,
          runSpacing: AppSpace.md,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            MonthStepper(month: st.month, onMove: ctl.moveMonth),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 220, maxWidth: 320),
              child: AppTextField(
                fieldKey: const ValueKey('statement-search'),
                label: '',
                hint: 'Find a medicine…',
                prefixIcon: Icons.search_rounded,
                value: st.search,
                onChanged: (v) {
                  _debounce?.cancel();
                  _debounce = Timer(const Duration(milliseconds: 150), () => ctl.setSearch(v));
                },
              ),
            ),
            ReportExportButtons(
              fileBase: 'stock-statement-${st.month}',
              sheetName: 'Stock ${monthTitle(st.month)}',
              countNoun: 'medicines',
              build: () async {
                final src = reportSource(ref);
                final rows = await ref.read(registerRepositoryProvider).stockStatementAll(st.month, search: st.search);
                return stockStatementTable(rows, month: st.month, store: src.store, generatedAt: ref.read(nowProvider)(), generatedBy: src.by, search: st.search);
              },
            ),
          ],
        ),
        const SizedBox(height: AppSpace.sm),
        Text(
          'Medicines with stock or any movement in the month. Closing = opening + received − issued + returned − '
          'damaged + added on count. Issued is net of cancelled bills. Damaged here includes returns to stockists, '
          'and Added includes pack-size changes; the PDF and Excel show them separately.',
          style: AppType.caption,
        ),
      ],
    );
  }
}

class _Grid extends ConsumerWidget {
  const _Grid();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(stockStatementControllerProvider);
    final ctl = ref.read(stockStatementControllerProvider.notifier);
    final async = ref.watch(stockStatementPageProvider);
    final data = async.value;
    final rows = data?.rows ?? const <StockStatementRow>[];
    final tab = AppType.small.copyWith(fontFeatures: AppType.tabular);
    final strong = AppType.smallStrong.copyWith(fontFeatures: AppType.tabular);
    Widget qty(StockStatementRow r, int units, {bool bold = false}) => Text(
          units == 0 ? '—' : formatPackQty(units, r.unitsPerPack, r.category),
          style: bold ? strong : tab,
          textAlign: TextAlign.right,
          overflow: TextOverflow.ellipsis,
        );

    return AppCard(
      padding: EdgeInsets.zero,
      clip: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (async.isLoading && data == null) const LinearProgressIndicator(minHeight: 2),
          if (async.hasError) Padding(padding: const EdgeInsets.all(AppSpace.md), child: Text('${async.error}', style: AppType.small)),
          DataGrid(
            semanticLabel: 'Monthly stock statement',
            columns: const [
              GridColumn('Medicine', flex: 2.2, minWidth: 220),
              GridColumn('Opening', alignEnd: true, minWidth: 96),
              GridColumn('Received', alignEnd: true, minWidth: 96),
              GridColumn('Issued', alignEnd: true, minWidth: 96),
              GridColumn('Returned', alignEnd: true, minWidth: 90),
              GridColumn('Damaged', alignEnd: true, minWidth: 90),
              GridColumn('Added', alignEnd: true, minWidth: 80),
              GridColumn('Closing', alignEnd: true, minWidth: 110),
            ],
            rowCount: rows.length,
            empty: data == null
                ? null
                : EmptyState(
                    icon: Icons.inventory_2_outlined,
                    title: 'No stock or movement in ${monthTitle(st.month)}',
                    message: st.search.isEmpty ? 'Pick another month.' : 'Clear the search or pick another month.',
                  ),
            cells: (context, i) {
              final r = rows[i];
              final f = r.figures;
              return [
                Text(r.name, key: ValueKey('srow-${r.productId}'), style: AppType.smallStrong, overflow: TextOverflow.ellipsis),
                qty(r, f.opening),
                qty(r, f.received),
                qty(r, f.issued),
                qty(r, f.returned),
                qty(r, f.writtenOff + f.supplierReturned),
                qty(r, f.adjustedIn + f.repacked),
                qty(r, f.closing, bold: true),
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
            trailingNote: data == null ? null : '${formatCount(data.total)} medicines · computed in ${data.ms.toStringAsFixed(1)} ms',
          ),
        ],
      ),
    );
  }
}
