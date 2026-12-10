import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/reports/export_table.dart';
import 'package:rx_desk/core/reports/report_header.dart';
import 'package:rx_desk/features/sales_register/application/expiry_list.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  final now = DateTime(2026, 11, 20, 10);

  setUp(() async {
    db = memoryDb();
    // 10 tabs per strip, MRP ₹30.90 a strip: 25 tabs expired in October.
    final (para, _) = await addMed(db, qty: 25, packSize: 10, expiry: '2026-10');
    await db.catalogDao.receiveStock(productId: para, batchNo: 'PCM2701', expiry: '2027-01', qty: 40, purchaseRate: const Paise(200), at: now);
    await db.catalogDao.receiveStock(productId: para, batchNo: 'PCM2708', expiry: '2027-08', qty: 100, at: now); // far off
    await addMed(db, name: 'Ascoril LS Syrup', salt: 'Ambroxol', batch: 'ASC1', category: 'Syrup', expiry: '2026-11', qty: 3, mrp: 11800);
    await addMed(db, name: 'Zinc Tablet', salt: 'Zinc', batch: 'ZN0', expiry: '2026-09', qty: 0); // no stock
  });
  tearDown(() => db.close());

  test('expired and expiring within the window, soonest first, with values', () async {
    final p = await db.reportsDao.expiryPage(now: now, months: 3);
    expect(p.rows.map((r) => r.batchNo), ['PCM2611', 'ASC1', 'PCM2701']);
    expect(p.total, 3);
    // 25 tabs × ₹30.90 / 10 = ₹77.25; 3 × ₹118 = ₹354; 40 × ₹30.90 / 10 = ₹123.60.
    expect(p.rows.map((r) => r.mrpValue.value), [7725, 35400, 12360]);
    expect(p.mrpValue.value, 7725 + 35400 + 12360);
    expect(p.purchaseValue.value, 40 * 200);
    expect(p.rows.last.purchaseValue, const Paise(8000));

    expect((await db.reportsDao.expiryPage(now: now, months: 1)).rows.map((r) => r.batchNo), ['PCM2611', 'ASC1']);
    expect((await db.reportsDao.expiryPage(now: now, months: 3, pageSize: 2, page: 2)).rows.single.batchNo, 'PCM2701');

    final t = expiryTable(await db.reportsDao.expiryAll(now: now, months: 3), months: 3, now: now, store: const StoreIdentity(name: 'Zion Medicos'));
    expect(t.rows.map((r) => r.last), ['Expired', 'Expires this month', 'Expires in 2 months']);
    expect(t.rows.first[6], 'tabs');
    expect(t.totals[7], const MoneyCell(7725 + 35400 + 12360));
    expect(t.headerBlock, contains('Value of expired stock at MRP: ₹77.25'));
    expect(t.rows.every((r) => r.length == t.columns.length), isTrue);
  });
}
