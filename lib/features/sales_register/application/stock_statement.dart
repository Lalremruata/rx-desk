import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/daos/reports_dao.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/inventory/consumption_rules.dart';
import '../../../core/reports/export_table.dart';
import '../../../core/reports/report_header.dart';
import '../../../core/utils/expiry.dart';
import '../../../core/utils/pack.dart';
import '../../billing/application/bill_controller.dart';
import '../../inventory/application/inventory_providers.dart';
import '../data/register_repository.dart';
import 'consumption_export.dart';

/// Stock statement screen state (SPEC §5.5b).
class StockStatementState {
  const StockStatementState({required this.month, this.search = '', this.page = 1, this.pageSize = 50});

  /// 'YYYY-MM'.
  final String month;
  final String search;
  final int page;
  final int pageSize;

  StockStatementState copyWith({String? month, String? search, int? page, int? pageSize}) => StockStatementState(
        month: month ?? this.month,
        search: search ?? this.search,
        page: page ?? this.page,
        pageSize: pageSize ?? this.pageSize,
      );
}

class StockStatementController extends Notifier<StockStatementState> {
  @override
  StockStatementState build() => StockStatementState(month: monthKey(ref.read(nowProvider)()));

  void moveMonth(int delta) => state = state.copyWith(month: shiftMonth(state.month, delta), page: 1);
  void setSearch(String q) => state = state.copyWith(search: q, page: 1);
  void setPage(int p) => state = state.copyWith(page: p);
  void setPageSize(int n) => state = state.copyWith(pageSize: n, page: 1);
}

final stockStatementControllerProvider = NotifierProvider<StockStatementController, StockStatementState>(StockStatementController.new);

final stockStatementPageProvider = FutureProvider.autoDispose<StockStatementPage>((ref) {
  ref.watch(salesVersionProvider);
  ref.watch(inventoryVersionProvider);
  final st = ref.watch(stockStatementControllerProvider);
  return ref.watch(registerRepositoryProvider).stockStatementPage(st.month, search: st.search, page: st.page, pageSize: st.pageSize);
});

/// What a row's numbers count: "tabs" for medicines sold loose, else
/// "strips" / "packs" (stock is held in the smallest unit, SPEC §4.9).
String stockUnitLabel(String category, int unitsPerPack) {
  final n = PackNouns.of(category);
  return unitsPerPack > 1 ? n.units : n.packs;
}

/// The statement for the Medical Officer (PDF / Excel).
ExportTable stockStatementTable(
  List<StockStatementRow> rows, {
  required String month,
  required StoreIdentity store,
  required DateTime generatedAt,
  String generatedBy = '',
  String search = '',
}) {
  const title = 'Monthly stock statement';
  final repack = rows.any((r) => r.figures.repacked != 0);
  final supplier = rows.any((r) => r.figures.supplierReturned != 0);
  return ExportTable(
    title: title,
    headerBlock: [
      ...reportHeaderLines(
        store,
        title: title,
        period: monthTitle(month),
        filters: [if (search.trim().isNotEmpty) 'Search: ${search.trim()}'],
        generatedAt: generatedAt,
        generatedBy: generatedBy,
      ),
      'Quantities in tablets for medicines sold loose, otherwise in packs. Issued is net of cancelled bills.',
    ],
    columns: [
      'S.No',
      'Name of medicine',
      'Unit',
      'Opening',
      'Received',
      'Issued',
      'Returned by patients',
      if (supplier) 'Returned to stockist',
      'Damaged / written off',
      'Added on count',
      if (repack) 'Repacked',
      'Closing',
    ],
    rows: [
      for (final (i, r) in rows.indexed)
        [
          i + 1,
          r.name,
          stockUnitLabel(r.category, r.unitsPerPack),
          r.figures.opening,
          r.figures.received,
          r.figures.issued,
          r.figures.returned,
          if (supplier) r.figures.supplierReturned,
          r.figures.writtenOff,
          r.figures.adjustedIn,
          if (repack) r.figures.repacked,
          r.figures.closing,
        ],
    ],
    totals: ['', '${rows.length} ${rows.length == 1 ? 'medicine' : 'medicines'}'],
    footer: signatureLines(store),
  );
}
