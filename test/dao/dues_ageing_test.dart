import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/dues_dao.dart';
import 'package:rx_desk/core/db/daos/purchases_dao.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/sales/credit_rules.dart' show AgingBucket;

import '../helpers/test_db.dart';

/// Dues tab: owed by bill age, and bills due soon (SPEC §4.8).
void main() {
  late AppDatabase db;
  late DuesDao dues;
  late int pid;
  var inv = 0;
  const today = '2026-12-09';

  setUp(() async {
    inv = 0;
    db = memoryDb();
    dues = db.duesDao;
    (pid, _) = await addMed(db);
  });
  tearDown(() => db.close());

  Future<int> bill(int rupees, String date, {String supplier = 'Life Drugs Centre', String? due}) async {
    final r = await db.purchasesDao.receive(
      ReceiveRequest(
        supplierName: supplier,
        invoiceNo: 'INV${++inv}',
        receivedDate: date,
        dueDate: due,
        lines: [ReceiveLineInput(productId: pid, batchNo: 'PCM2611', qty: 1, unit: 'Box', stockUnits: 10, amount: Paise.rupees(rupees))],
      ),
      at: t0,
      now: t0,
    );
    return (await (db.select(db.supplierLedger)..where((l) => l.receiptId.equals(r.receiptId))).getSingle()).id;
  }

  Future<int> sid(String name) async => (await db.purchasesDao.allSuppliers()).firstWhere((s) => s.name == name).id;

  test('owed by bill age: bucket edges at 30 / 60 / 90 days; part-paid bills count what’s left', () async {
    await bill(100, '2026-11-09'); // 30 days → 0–30
    await bill(200, '2026-11-08'); // 31 → 31–60
    await bill(300, '2026-10-10'); // 60 → 31–60
    await bill(400, '2026-09-10'); // 90 → 61–90
    await bill(500, '2026-09-09'); // 91 → 90+
    await bill(50, '2026-12-20'); // future-dated → 0–30
    // ₹450 paid goes to the oldest (₹500 90+ bill): ₹50 left there.
    await dues.recordPayment(supplierId: await sid('Life Drugs Centre'), date: today, payment: const PaymentInput(amount: Paise.rupees(450), mode: 'Cash'), at: t0);

    final a = await dues.ageing(today: today);
    expect(
      [for (final b in [AgingBucket.d30, AgingBucket.d60, AgingBucket.d90, AgingBucket.over90]) (a.amount(b), a.count(b))],
      [(const Paise.rupees(150), 2), (const Paise.rupees(500), 2), (const Paise.rupees(400), 1), (const Paise.rupees(50), 1)],
    );
    expect(a.total, const Paise.rupees(1100));

    final d = (await dues.duesPage(today: today)).rows.single;
    expect(d.oldestBill, '2026-09-09');
  });

  test('due soon: today to 7 days on, soonest first, paid bills left out', () async {
    await bill(100, '2026-11-01', due: '2026-12-08'); // overdue — not "soon"
    await bill(200, '2026-11-02', due: '2026-12-09'); // today
    await bill(300, '2026-11-03', due: '2026-12-16', supplier: 'Zion Pharma'); // +7
    await bill(400, '2026-11-04', due: '2026-12-17'); // +8
    final paid = await bill(250, '2026-11-05', due: '2026-12-10');
    await dues.recordPayment(
      supplierId: await sid('Life Drugs Centre'),
      date: today,
      payment: const PaymentInput(amount: Paise.rupees(250), mode: 'Cash'),
      pickedDebitIds: {paid},
      at: t0,
    );

    final soon = await dues.dueSoon(today: today);
    expect([for (final b in soon) (b.dueDate, b.supplierName, b.outstanding)], [
      ('2026-12-09', 'Life Drugs Centre', const Paise.rupees(200)),
      ('2026-12-16', 'Zion Pharma', const Paise.rupees(300)),
    ]);
  });
}
