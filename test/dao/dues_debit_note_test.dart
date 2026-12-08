import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/dues_dao.dart';
import 'package:rx_desk/core/fy/fy.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/purchases/purchase_rules.dart';
import 'package:rx_desk/core/purchases/stockist_return_rules.dart';
import 'package:rx_desk/features/invoices/application/invoice_pdf.dart';
import 'package:rx_desk/features/purchases/application/debit_note_pdf.dart';

import '../helpers/test_db.dart';

/// Debit notes for returns to a stockist (SPEC §4.8, schema v20).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized(); // bundled fonts for the PDF
  late AppDatabase db;
  late DuesDao dues;
  late int pid, bid, sid;

  setUp(() async {
    db = memoryDb();
    dues = db.duesDao;
    (pid, bid) = await addMed(db, qty: 50);
    sid = await db.purchasesDao.supplierIdFor('Life Drugs Centre', at: t0);
  });
  tearDown(() => db.close());

  Future<int> giveBack(String date, {int qty = 1, bool later = true, InvoiceNumberFormat? fmt}) => dues.recordReturn(
        supplierId: sid,
        date: date,
        amount: later ? Paise.zero : const Paise.rupees(10),
        reference: later ? '' : 'CN$date',
        creditLater: later,
        lines: [ReturnLineInput(productId: pid, batchId: bid, qty: qty, rate: const Paise(150))],
        at: t0,
        debitNotes: fmt ?? const InvoiceNumberFormat(prefix: 'DN', series: 'DN'),
      );

  Future<String> docNo(int id) async => (await dues.debitNote(id))!.docNo;

  test('gapless per financial year, restarting each April; credit-now returns numbered too', () async {
    final a = await giveBack('2026-11-01');
    final b = await giveBack('2026-11-02', later: false);
    final c = await giveBack('2027-04-01');
    expect([await docNo(a), await docNo(b), await docNo(c)], ['DN/26-27/00001', 'DN/26-27/00002', 'DN/27-28/00001']);
  });

  test('a return that fails uses no number', () async {
    await expectLater(giveBack('2026-11-01', qty: 999), throwsA(isA<PurchaseException>()));
    final ok = await giveBack('2026-11-01');
    expect(await docNo(ok), 'DN/26-27/00001');
  });

  test('a prefix change that collides with an old number skips forward', () async {
    final a = await giveBack('2026-11-01', fmt: const InvoiceNumberFormat(prefix: 'RT', series: 'DN'));
    expect(await docNo(a), 'RT/26-27/00001');
    // Sequence reset by hand (as after restoring an old backup) — next would be RT/…/00001 again.
    await db.customStatement("DELETE FROM invoice_seq WHERE fy = 'DN:26-27'");
    final b = await giveBack('2026-11-02', fmt: const InvoiceNumberFormat(prefix: 'RT', series: 'DN'));
    expect(await docNo(b), 'RT/26-27/00002');
  });

  test('debit note data: stockist, lines with value, status through to settled', () async {
    final id = await giveBack('2026-11-01', qty: 4);
    var d = (await dues.debitNote(id))!;
    expect((d.supplierName, d.status, d.lines.single.qty, d.value), ('Life Drugs Centre', 'pending', 4, const Paise(600)));
    expect(debitNoteStatus(d), 'Awaiting your credit note');

    await dues.settleReturn(id, mode: SettleMode.creditNote, amount: const Paise.rupees(5), date: '2026-11-20', reference: 'CN77', at: t0);
    d = (await dues.debitNote(id))!;
    expect(debitNoteStatus(d), 'Credited by your credit note CN77 · ₹5.00');
    expect(await dues.debitNote(999), isNull);
  });

  test('the PDF builds for pending and credit-now returns', () async {
    final fonts = await InvoiceFonts.load();
    for (final id in [await giveBack('2026-11-01'), await giveBack('2026-11-02', later: false)]) {
      final bytes = await buildDebitNotePdf((await dues.debitNote(id))!, storeName: 'Test Pharmacy', storeLines: const ['Aizawl'], fonts: fonts, accentArgb: 0xFF0F766E);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    }
  });
}
