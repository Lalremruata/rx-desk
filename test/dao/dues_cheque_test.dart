import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/dues_dao.dart';
import 'package:rx_desk/core/db/daos/purchases_dao.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/purchases/dues_rules.dart';
import 'package:rx_desk/core/purchases/purchase_rules.dart';

import '../helpers/test_db.dart';

/// Cheques given to stockists (SPEC §4.8, schema v20): paid when handed
/// over; cleared or bounced later.
void main() {
  late AppDatabase db;
  late DuesDao dues;
  late int pid;
  var inv = 0;
  const today = '2026-11-09';

  setUp(() async {
    inv = 0;
    db = memoryDb();
    dues = db.duesDao;
    (pid, _) = await addMed(db);
  });
  tearDown(() async {
    final bad = await db.customSelect('''
      SELECT id FROM supplier_ledger l
      WHERE open_paise <> CASE WHEN status <> 'active' THEN 0 ELSE amount_paise - COALESCE(CASE WHEN kind IN ('opening', 'bill')
        THEN (SELECT SUM(amount_paise) FROM ledger_allocations a WHERE a.debit_id = l.id)
        ELSE (SELECT SUM(amount_paise) FROM ledger_allocations a WHERE a.credit_id = l.id) END, 0) END
         OR open_paise < 0''').get();
    expect(bad, isEmpty, reason: 'open_paise out of step with allocations');
    await db.close();
  });

  Future<int> bill(int rupees, {String supplier = 'Life Drugs Centre', PaymentInput? paidNow}) async {
    await db.purchasesDao.receive(
      ReceiveRequest(
        supplierName: supplier,
        invoiceNo: 'INV${++inv}',
        receivedDate: '2026-10-01',
        lines: [ReceiveLineInput(productId: pid, batchNo: 'PCM2611', qty: 1, unit: 'Box', stockUnits: 10, amount: Paise.rupees(rupees))],
        paidNow: paidNow,
      ),
      at: t0,
      now: t0,
    );
    return (await db.purchasesDao.allSuppliers()).firstWhere((s) => s.name == supplier).id;
  }

  Future<int> cheque(int sid, int rupees, {String no = '004512', String? date, String bank = 'HDFC'}) => dues.recordPayment(
        supplierId: sid,
        date: today,
        payment: PaymentInput(amount: Paise.rupees(rupees), mode: chequeMode, chequeNo: no, chequeDate: date, chequeBank: bank),
        at: t0,
      );

  Future<LedgerEntry> row(int id) => (db.select(db.supplierLedger)..where((l) => l.id.equals(id))).getSingle();

  test('a cheque is saved as issued, counts as paid now, and lists by cheque date', () async {
    final sid = await bill(1000);
    final later = await cheque(sid, 300, no: '000222', date: '2026-12-01', bank: '');
    final now = await cheque(sid, 200);
    final r = await row(later);
    expect((r.chequeNo, r.chequeDate, r.chequeBank, r.chequeStatus, r.reference), ('000222', '2026-12-01', null, 'issued', '000222'));
    expect((await row(now)).chequeDate, today, reason: 'cheque date defaults to the payment date');
    expect((await dues.supplierDues(sid, today: today)).balance, const Paise.rupees(500));

    final page = await dues.chequesToClear();
    expect([for (final c in page.rows) (c.chequeNo, c.postDated(today))], [('004512', false), ('000222', true)]);
    expect((page.count, page.total), (2, const Paise.rupees(500)));

    // Keyset paging.
    final first = await dues.chequesToClear(limit: 1);
    expect(first.hasMore, isTrue);
    final second = await dues.chequesToClear(after: ChequeCursor(first.rows.last.chequeDate, first.rows.last.ledgerId), limit: 1);
    expect(second.rows.single.chequeNo, '000222');
  });

  test('a cheque needs its number; a paid-now cheque on a bill uses the reference', () async {
    final sid = await bill(1000);
    await expectLater(cheque(sid, 100, no: ' '), throwsA(isA<PurchaseException>()));
    final sid2 = await bill(400, supplier: 'Zion Pharma', paidNow: const PaymentInput(amount: Paise.rupees(400), mode: chequeMode, reference: '7788'));
    final c = (await dues.chequesToClear()).rows.single;
    expect((c.supplierId, c.chequeNo, c.chequeDate), (sid2, '7788', '2026-10-01'));
  });

  test('cleared: leaves the list, money unchanged; can’t clear twice', () async {
    final sid = await bill(1000);
    final id = await cheque(sid, 600);
    await dues.markChequeCleared(id, on: '2026-11-12');
    final r = await row(id);
    expect((r.chequeStatus, r.chequeClearedOn, r.status), ('cleared', '2026-11-12', 'active'));
    expect((await dues.chequesToClear()).count, 0);
    expect((await dues.supplierDues(sid, today: today)).balance, const Paise.rupees(400));
    await expectLater(dues.markChequeCleared(id, on: today), throwsA(isA<PurchaseException>()));
  });

  test('bounced: payment voided, bills owed again, other credit re-applied, row kept', () async {
    final sid = await bill(1000);
    final bad = await cheque(sid, 1000);
    // A later cash payment sat on account; once the cheque bounces it pays the bill.
    await dues.recordPayment(supplierId: sid, date: today, payment: const PaymentInput(amount: Paise.rupees(300), mode: 'Cash'), at: t0);
    expect((await dues.supplierDues(sid, today: today)).advance, const Paise.rupees(300));

    await dues.bounceCheque(bad, reason: 'insufficient funds', at: t0);
    final r = await row(bad);
    expect((r.status, r.chequeStatus, r.voidReason), ('void', 'bounced', 'Cheque bounced — insufficient funds'));
    final d = await dues.supplierDues(sid, today: today);
    expect((d.balance, d.advance, d.outstanding), (const Paise.rupees(700), Paise.zero, const Paise.rupees(700)));
    expect((await dues.chequesToClear()).count, 0);

    final stmt = (await dues.statement(sid)).rows.firstWhere((x) => x.id == bad);
    expect(stmt.chequeText, 'Cheque 004512 · Mon 9 Nov 26 · HDFC · Bounced');
    await expectLater(dues.bounceCheque(bad, reason: '', at: t0), throwsA(isA<PurchaseException>()));
  });

  test('a cleared cheque can still bounce; a cash payment is not a cheque', () async {
    final sid = await bill(1000);
    final id = await cheque(sid, 500);
    await dues.markChequeCleared(id, on: today);
    await dues.bounceCheque(id, reason: '', at: t0);
    expect((await row(id)).voidReason, 'Cheque bounced');
    final cash = await dues.recordPayment(supplierId: sid, date: today, payment: const PaymentInput(amount: Paise.rupees(10), mode: 'Cash'), at: t0);
    await expectLater(dues.markChequeCleared(cash, on: today), throwsA(isA<PurchaseException>()));
    await expectLater(dues.bounceCheque(cash, reason: '', at: t0), throwsA(isA<PurchaseException>()));
  });
}
