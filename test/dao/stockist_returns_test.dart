import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/dues_dao.dart';
import 'package:rx_desk/core/db/daos/purchases_dao.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/purchases/purchase_rules.dart';
import 'package:rx_desk/core/purchases/stockist_return_rules.dart';

import '../helpers/test_db.dart';

/// Expiry returns to a stockist, credit later (SPEC §4.8, schema v18).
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
    (pid, _) = await addMed(db, qty: 0);
  });
  // Invariant: open amounts match allocations; only active rows are open.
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

  /// ₹[rupees] for 10 units of batch [batch] (₹rupees/10 per unit).
  Future<(SavedReceipt, int)> bill(
    int rupees, {
    String supplier = 'Life Drugs Centre',
    String batch = 'NEAR1',
    String expiry = '2026-12',
    int? billed,
    List<({int returnId, Paise amount})> less = const [],
  }) async {
    final r = await db.purchasesDao.receive(
      ReceiveRequest(
        supplierName: supplier,
        invoiceNo: 'INV${++inv}',
        receivedDate: '2026-10-01',
        lines: [ReceiveLineInput(productId: pid, batchNo: batch, expiry: expiry, qty: 1, unit: 'Box', stockUnits: 10, amount: Paise.rupees(rupees))],
        billTotal: billed == null ? null : Paise.rupees(billed),
        lessReturns: less,
      ),
      at: t0,
      now: t0,
    );
    final sid = (await db.purchasesDao.allSuppliers()).firstWhere((s) => s.name == supplier).id;
    return (r, sid);
  }

  Future<int> batchId(String no) async => (await (db.select(db.batches)..where((b) => b.batchNo.equals(no))).getSingle()).id;

  Future<int> returnLater(int sid, int qty, {String batch = 'NEAR1', Paise? rate}) async {
    final b = await batchId(batch);
    final rates = await dues.returnRates([b]);
    return dues.recordReturn(
      supplierId: sid,
      date: today,
      lines: [ReturnLineInput(productId: pid, batchId: b, qty: qty, rate: rate ?? rates[b])],
      at: t0,
      creditLater: true,
    );
  }

  Future<SupplierDues> of(int sid) => dues.supplierDues(sid, today: today);

  test('credit later: stock leaves now, balance unchanged, valued at the bill rate', () async {
    final (_, sid) = await bill(500); // ₹50 a unit
    final id = await returnLater(sid, 4);
    expect(await qtyOf(db, await batchId('NEAR1')), 6);
    final d = await of(sid);
    expect(d.balance, const Paise.rupees(500));
    expect((d.awaitingCredit, d.pendingReturns), (const Paise.rupees(200), 1));
    final p = (await dues.pendingReturns()).single;
    expect((p.ledgerId, p.lines, p.units, p.value, p.ageDays('2026-11-19')), (id, 1, 4, const Paise.rupees(200), 10));
    expect((await dues.returnLinesOf(id)).single.ratePaise, 5000);
    final row = (await dues.statement(sid)).rows.last;
    expect((row.typeLabel, row.credit, row.balance, row.estimate), ('Return · awaiting credit', Paise.zero, const Paise.rupees(500), const Paise.rupees(200)));
  });

  test('settled by credit note: a ledger credit, applied; void puts the return back to pending', () async {
    final (_, sid) = await bill(500);
    final id = await returnLater(sid, 4);
    await dues.settleReturn(id, mode: SettleMode.creditNote, amount: const Paise.rupees(180), date: '2026-11-20', reference: 'CN77', at: t0);
    var d = await of(sid);
    expect(d.balance, const Paise.rupees(320));
    expect(d.pendingReturns, 0);
    final rows = (await dues.statement(sid)).rows;
    final settled = rows.firstWhere((r) => r.id == id);
    expect((settled.typeLabel, settled.credit, settled.amount), ('Return · credit note CN77', Paise.zero, const Paise.rupees(180)));
    final cn = rows.last;
    expect((cn.reference, cn.credit, cn.note), ('CN77', const Paise.rupees(180), 'For return of $today'));
    expect(shortBy(const Paise.rupees(200), settled.amount), const Paise.rupees(20));

    await dues.voidEntry(cn.id, reason: 'Wrong amount', at: t0);
    d = await of(sid);
    expect(d.balance, const Paise.rupees(500));
    expect((d.pendingReturns, d.awaitingCredit), (1, const Paise.rupees(200)));
  });

  test('less on the next bill: the bill as printed, no extra credit', () async {
    final (_, sid) = await bill(500);
    final id = await returnLater(sid, 4);
    // Next bill ₹1,000 of goods, ₹200 taken off: printed total ₹800.
    final (r, _) = await bill(1000, batch: 'NEW1', expiry: '2028-01', billed: 800, less: [(returnId: id, amount: const Paise.rupees(200))]);
    final d = await of(sid);
    expect(d.balance, const Paise.rupees(1300));
    expect(d.pendingReturns, 0);
    final settled = (await dues.statement(sid)).rows.firstWhere((x) => x.id == id);
    expect((settled.typeLabel, settled.settledOn), ('Return · less on bill INV2', '2026-10-01'));
    final row = await (db.select(db.supplierLedger)..where((l) => l.id.equals(id))).getSingle();
    expect(row.settleReceiptId, r.receiptId);
  });

  test('replacement stock and cash back move no balance; cash shows in the day close', () async {
    final (_, sid) = await bill(500);
    final a = await returnLater(sid, 2);
    final b = await returnLater(sid, 2, rate: const Paise(4000));
    await dues.settleReturn(a, mode: SettleMode.replaced, amount: const Paise.rupees(100), date: today, note: '2 strips fresh', at: t0);
    await dues.settleReturn(b, mode: SettleMode.refund, amount: const Paise.rupees(80), date: today, payMode: 'Cash', at: t0);
    final upi = await returnLater(sid, 1);
    await dues.settleReturn(upi, mode: SettleMode.refund, amount: const Paise.rupees(40), date: today, payMode: 'UPI', at: t0);
    expect((await of(sid)).balance, const Paise.rupees(500));
    expect((await db.cashDao.figures(today)).stockistRefunds, const Paise.rupees(80));
    final closing = await db.cashDao.closeDay(date: today, opening: Paise.zero, counted: const Paise.rupees(80), at: t0);
    expect((closing.stockistRefundsPaise, closing.differencePaise), (8000, 0));
  });

  test('refused: wrong stockist, settling twice, missing details', () async {
    final (_, sid) = await bill(500);
    await bill(300, supplier: 'Medi World', batch: 'MW1', expiry: '2028-01');
    final id = await returnLater(sid, 2);
    await expectLater(
      bill(300, supplier: 'Medi World', batch: 'MW2', expiry: '2028-01', less: [(returnId: id, amount: const Paise.rupees(100))]),
      throwsA(isA<PurchaseException>()),
    );
    await expectLater(dues.settleReturn(id, mode: SettleMode.creditNote, amount: const Paise.rupees(1), date: today, at: t0), throwsA(isA<PurchaseException>()));
    await expectLater(dues.settleReturn(id, mode: SettleMode.refund, amount: const Paise.rupees(1), date: today, payMode: 'Cheque', at: t0), throwsA(isA<PurchaseException>()));
    await expectLater(dues.settleReturn(id, mode: SettleMode.replaced, amount: Paise.zero, date: today, at: t0), throwsA(isA<PurchaseException>()));
    await dues.settleReturn(id, mode: SettleMode.replaced, amount: const Paise.rupees(100), date: today, at: t0);
    await expectLater(dues.settleReturn(id, mode: SettleMode.replaced, amount: const Paise.rupees(100), date: today, at: t0), throwsA(isA<PurchaseException>()));
    expect(await countOf(db, 'purchase_receipts'), 2); // the refused receipt rolled back
  });

  test('expiry candidates: expired and near batches, grouped by the latest bill’s stockist, unknown last, paged', () async {
    await bill(500, supplier: 'Medi World');
    await bill(300, batch: 'NEAR2', expiry: '2027-01');
    await bill(300, batch: 'LATE1', expiry: '2028-01'); // outside the window
    final (p2, _) = await addMed(db, name: 'Cetirizine 10 mg Tablet', batch: 'OLD', expiry: '2026-09', qty: 5); // expired, no bill
    final page = await dues.expiryCandidates(now: t0, windowMonths: 3, limit: 2);
    expect(page.rows.map((r) => (r.batchNo, r.supplierName)), [('NEAR2', 'Life Drugs Centre'), ('NEAR1', 'Medi World')]);
    expect(page.rows.first.value, const Paise.rupees(300));
    expect(page.hasMore, isTrue);
    final last = page.rows.last;
    final next = await dues.expiryCandidates(now: t0, windowMonths: 3, after: ExpiryCursor(last.sortKey, last.expiry, last.batchId), limit: 2);
    expect(next.rows.map((r) => (r.batchNo, r.supplierId, r.productId, r.rate)), [('OLD', null, p2, null)]);
    expect(next.hasMore, isFalse);
  });
}
