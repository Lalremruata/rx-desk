import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/dues_dao.dart';
import 'package:rx_desk/core/db/daos/purchases_dao.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/purchases/purchase_rules.dart';

import '../helpers/test_db.dart';

/// Matching our stockist ledger against their statement (SPEC §4.8, v20).
void main() {
  late AppDatabase db;
  late DuesDao dues;
  late int pid, sid;
  var inv = 0;

  setUp(() async {
    inv = 0;
    db = memoryDb();
    dues = db.duesDao;
    (pid, _) = await addMed(db);
  });
  tearDown(() => db.close());

  Future<int> bill(int rupees, String date) async {
    final r = await db.purchasesDao.receive(
      ReceiveRequest(
        supplierName: 'Life Drugs Centre',
        invoiceNo: 'INV${++inv}',
        receivedDate: date,
        lines: [ReceiveLineInput(productId: pid, batchNo: 'PCM2611', qty: 1, unit: 'Box', stockUnits: 10, amount: Paise.rupees(rupees))],
      ),
      at: t0,
      now: t0,
    );
    sid = (await db.purchasesDao.allSuppliers()).single.id;
    return (await (db.select(db.supplierLedger)..where((l) => l.receiptId.equals(r.receiptId))).getSingle()).id;
  }

  Future<int> pay(int rupees, String date) =>
      dues.recordPayment(supplierId: sid, date: date, payment: PaymentInput(amount: Paise.rupees(rupees), mode: 'UPI'), at: t0);

  test('balance as of a date; unticked entries explain the difference', () async {
    final b1 = await bill(1000, '2026-10-01');
    final p1 = await pay(400, '2026-10-20');
    final b2 = await bill(300, '2026-10-28');
    await bill(999, '2026-11-05'); // after their statement date

    var s = await dues.reconcileSummary(sid, asOf: '2026-10-31');
    expect((s.balance, s.untickedCount, s.untickedNet), (const Paise.rupees(900), 3, const Paise.rupees(900)));

    // Their statement of 31 Oct shows ₹600: they don't have INV2 (₹300) yet.
    await dues.setReconciled([b1, p1], on: '2026-10-31');
    s = await dues.reconcileSummary(sid, asOf: '2026-10-31');
    expect((s.untickedCount, s.untickedNet), (1, const Paise.rupees(300)));
    expect(s.difference(const Paise.rupees(600)), const Paise.rupees(300));
    expect(s.unexplained(const Paise.rupees(600)), Paise.zero);
    // Had they said ₹550, ₹50 is something we don't have.
    expect(s.unexplained(const Paise.rupees(550)), const Paise.rupees(50));

    final rows = (await dues.statement(sid)).rows;
    expect({for (final r in rows) r.id: r.reconciledOn}[b1], '2026-10-31');
    expect({for (final r in rows) r.id: r.reconciledOn}[b2], isNull);

    // Untick; balances never move.
    await dues.setReconciled([p1], on: null);
    s = await dues.reconcileSummary(sid, asOf: '2026-10-31');
    expect((s.balance, s.untickedCount), (const Paise.rupees(900), 2));
    expect((await dues.supplierDues(sid, today: '2026-11-09')).balance, const Paise.rupees(1899));
  });

  test('void entries leave the balance; can’t tick after the date or a void entry', () async {
    await bill(1000, '2026-10-01');
    final p = await pay(200, '2026-10-10');
    await dues.voidEntry(p, reason: 'twice', at: t0);
    final s = await dues.reconcileSummary(sid, asOf: '2026-10-31');
    expect((s.balance, s.untickedCount), (const Paise.rupees(1000), 1));
    await expectLater(dues.setReconciled([p], on: '2026-10-31'), throwsA(isA<PurchaseException>()));
    final late = await pay(100, '2026-11-02');
    await expectLater(dues.setReconciled([late], on: '2026-10-31'), throwsA(isA<PurchaseException>()));
    await expectLater(dues.setReconciled([9999], on: '2026-10-31'), throwsA(isA<PurchaseException>()));
  });
}
