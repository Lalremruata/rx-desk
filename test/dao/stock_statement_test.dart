import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/sales_dao.dart';
import 'package:rx_desk/core/sales/bill_rules.dart';
import 'package:rx_desk/core/sales/return_rules.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late int para, paraBatch, zinc;

  Future<SavedBill> sell(int p, int b, int qty, DateTime at) =>
      db.salesDao.saveBill(SaveBillRequest(lines: [BillLineRequest(productId: p, batchId: b, qty: qty)]), rules: const BillRules(), at: at);

  setUp(() async {
    db = memoryDb();
    // Both added 10 Oct 2026 (t0 − 30 days).
    (para, paraBatch) = await addMed(db);
    (zinc, _) = await addMed(db, name: 'Zinc Tablet', salt: 'Zinc', batch: 'ZN1', qty: 50);
  });
  tearDown(() => db.close());

  test('opening + the month by kind = closing; closing of this month = stock', () async {
    await db.catalogDao.receiveStock(productId: para, batchNo: 'PCM2611', qty: 50, at: DateTime(2026, 11, 5, 10));
    final b = await sell(para, paraBatch, 30, DateTime(2026, 11, 9, 11));
    final cancelled = await sell(para, paraBatch, 10, DateTime(2026, 11, 10, 11));
    await db.salesDao.cancelInvoice(cancelled.invoiceId, at: DateTime(2026, 11, 10, 12));
    await db.catalogDao.adjustStock(batchId: paraBatch, delta: -3, at: DateTime(2026, 11, 12, 9));
    await db.catalogDao.adjustStock(batchId: paraBatch, delta: 1, at: DateTime(2026, 11, 12, 10));
    final item = (await db.salesDao.invoiceWithItems(b.invoiceId))!.items.single;
    await db.salesDao.saveCreditNote(
      SaveCreditNoteRequest(invoiceId: b.invoiceId, lines: [ReturnLineRequest(itemId: item.id, qty: 5)], refundMode: 'Cash'),
      rules: const ReturnRules(),
      at: DateTime(2026, 11, 14, 9),
    );
    await sell(para, paraBatch, 7, DateTime(2026, 12, 2, 11)); // after November
    // Added in December: not in November's statement.
    await addMedAt(db, DateTime(2026, 12, 3));

    final nov = await db.reportsDao.stockStatementPage('2026-11');
    expect(nov.rows.map((r) => r.name), ['Paracetamol 650 mg Tablet', 'Zinc Tablet']);
    final f = nov.rows.first.figures;
    expect(
      (f.opening, f.received, f.issued, f.returned, f.writtenOff, f.adjustedIn, f.supplierReturned, f.repacked, f.closing),
      (100, 50, 30, 5, 3, 1, 0, 0, 123),
    );
    expect(f.computedClosing, f.closing);
    final z = nov.rows.last.figures;
    expect((z.opening, z.closing, z.issued), (50, 50, 0));

    final dec = await db.reportsDao.stockStatementPage('2026-12');
    final d = dec.rows.firstWhere((r) => r.productId == para).figures;
    expect((d.opening, d.issued, d.closing), (123, 7, 116));
    expect(d.closing, await qtyOf(db, paraBatch));

    final oct = await db.reportsDao.stockStatementPage('2026-10');
    final o = oct.rows.firstWhere((r) => r.productId == para).figures;
    expect((o.opening, o.received, o.closing), (0, 100, 100));

    // Search, paging and the export.
    expect((await db.reportsDao.stockStatementPage('2026-11', search: 'zin')).rows.single.productId, zinc);
    final p2 = await db.reportsDao.stockStatementPage('2026-11', pageSize: 1, page: 2);
    expect((p2.total, p2.rows.single.productId), (2, zinc));
    expect(await db.reportsDao.stockStatementAll('2026-11'), hasLength(2));
    // The consumption register's month-end column uses the same closing.
    expect(await db.reportsDao.closingStock('2026-11', [para, zinc]), {para: 123, zinc: 50});
    expect((await db.reportsDao.stockStatementPage('2026-11', pageSize: 1, page: 9)).total, 2);
  });
}

Future<void> addMedAt(AppDatabase db, DateTime at) async {
  final (pid, _) = await addMed(db, name: 'Cetirizine Tablet', salt: 'Cetirizine', batch: 'CTZ1', qty: 20);
  // addMed dates the opening stock 10 Oct; move it to [at].
  await db.customStatement(
    'UPDATE stock_movements SET at = ? WHERE batch_id IN (SELECT id FROM batches WHERE product_id = ?)',
    [at.millisecondsSinceEpoch, pid],
  );
}
