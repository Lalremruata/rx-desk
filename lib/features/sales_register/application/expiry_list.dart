import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/daos/reports_dao.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/reports/export_table.dart';
import '../../../core/reports/report_header.dart';
import '../../../core/utils/expiry.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../settings/application/settings_providers.dart';
import '../data/register_repository.dart';
import 'stock_statement.dart';

/// Window choices for the expiry list (SPEC §5.5b).
const List<int> expiryWindowChoices = [1, 3, 6];

class ExpiryListState {
  const ExpiryListState({required this.months, this.page = 1, this.pageSize = 50});

  /// Expired + expiring within this many months.
  final int months;
  final int page;
  final int pageSize;

  ExpiryListState copyWith({int? months, int? page, int? pageSize}) =>
      ExpiryListState(months: months ?? this.months, page: page ?? this.page, pageSize: pageSize ?? this.pageSize);
}

class ExpiryListController extends Notifier<ExpiryListState> {
  @override
  ExpiryListState build() {
    final w = ref.read(settingsProvider).expiryWindowMonths;
    return ExpiryListState(months: expiryWindowChoices.contains(w) ? w : 3);
  }

  void setMonths(int m) => state = state.copyWith(months: m, page: 1);
  void setPage(int p) => state = state.copyWith(page: p);
  void setPageSize(int n) => state = state.copyWith(pageSize: n, page: 1);
}

final expiryListControllerProvider = NotifierProvider.autoDispose<ExpiryListController, ExpiryListState>(ExpiryListController.new);

final expiryPageProvider = FutureProvider.autoDispose<ExpiryPage>((ref) {
  ref.watch(inventoryVersionProvider);
  final st = ref.watch(expiryListControllerProvider);
  return ref
      .watch(registerRepositoryProvider)
      .expiryPage(now: ref.read(nowProvider)(), months: st.months, page: st.page, pageSize: st.pageSize);
});

/// "Expired" or "Expires in N months" / "This month" for [expiry] 'YYYY-MM'.
String expiryStatus(String expiry, DateTime now) {
  if (isExpired(expiry, now)) return 'Expired';
  final m = monthsLeft(expiry, now);
  return m == 0 ? 'Expires this month' : 'Expires in $m month${m == 1 ? '' : 's'}';
}

ExportTable expiryTable(
  List<ExpiryRow> rows, {
  required int months,
  required DateTime now,
  required StoreIdentity store,
  String generatedBy = '',
}) {
  const title = 'Expiry / near-expiry list';
  var mrp = 0, cost = 0, expiredMrp = 0;
  for (final r in rows) {
    mrp += r.mrpValue.value;
    cost += r.purchaseValue?.value ?? 0;
    if (isExpired(r.expiry, now)) expiredMrp += r.mrpValue.value;
  }
  return ExportTable(
    title: title,
    headerBlock: [
      ...reportHeaderLines(
        store,
        title: title,
        period: 'Expired, and expiring by the end of ${formatExpiry(addMonthsKey(now, months))}',
        generatedAt: now,
        generatedBy: generatedBy,
      ),
      'Value of expired stock at MRP: ₹${MoneyCell(expiredMrp).text}',
    ],
    columns: ['S.No', 'Name of medicine', 'Maker', 'Batch', 'Expiry', 'Qty', 'Unit', 'MRP value ₹', 'Purchase value ₹', 'Status'],
    rows: [
      for (final (i, r) in rows.indexed)
        [
          i + 1,
          r.name,
          r.maker,
          r.batchNo,
          formatExpiry(r.expiry),
          r.qty,
          stockUnitLabel(r.category, r.unitsPerPack),
          MoneyCell(r.mrpValue.value),
          if (r.purchaseValue == null) '' else MoneyCell(r.purchaseValue!.value),
          expiryStatus(r.expiry, now),
        ],
    ],
    totals: ['', '${rows.length} batches', '', '', '', '', '', MoneyCell(mrp), MoneyCell(cost), ''],
    footer: signatureLines(store),
  );
}
