import 'package:drift/drift.dart' show OrderingTerm;
import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/sales_dao.dart';
import 'package:rx_desk/core/db/report_models.dart';
import 'package:rx_desk/core/reports/report_header.dart';
import 'package:rx_desk/core/sales/bill_rules.dart';
import 'package:rx_desk/core/sales/return_rules.dart';
import 'package:rx_desk/features/sales_register/application/register_export.dart';

import '../helpers/test_db.dart';

void main() {
  late AppDatabase db;
  late int h1, h1Batch, h, hBatch;

  setUp(() async {
    db = memoryDb();
    (h1, h1Batch) = await addMed(db, name: 'Alprazolam 0.5 mg Tablet', salt: 'Alprazolam', batch: 'ALP1', schedule: 'H1', packSize: 10);
    (h, hBatch) = await addMed(db, name: 'Amoxicillin 500 mg Capsule', salt: 'Amoxicillin', batch: 'AMX1', schedule: 'H', qty: 50);
  });
  tearDown(() => db.close());

  Future<SavedBill> bill(List<BillLineRequest> lines, {String reg = '', String address = '', required DateTime at}) => db.salesDao.saveBill(
        SaveBillRequest(lines: lines, customerName: 'Esther', doctorName: 'Dr. K. Lalnunmawii', doctorRegNo: reg, doctorAddress: address, patientNo: 'OPD-24518'),
        rules: const BillRules(),
        at: at,
      );

  test('doctor details are snapshotted per bill and remembered; blank keeps the old ones', () async {
    await bill([BillLineRequest(productId: h1, batchId: h1Batch, qty: 10)], reg: 'MMC-0412', address: 'Civil Hospital,\nAizawl', at: DateTime(2026, 11, 3, 10));
    expect(await db.salesDao.doctorDetails('DR. K. LALNUNMAWII'), (regNo: 'MMC-0412', address: 'Civil Hospital, Aizawl'));
    // A later bill with a new address updates the doctor; old bill keeps its snapshot.
    await bill([BillLineRequest(productId: h1, batchId: h1Batch, qty: 5)], address: 'Synod Hospital, Durtlang', at: DateTime(2026, 11, 4, 10));
    expect(await db.salesDao.doctorDetails('Dr. K. Lalnunmawii'), (regNo: 'MMC-0412', address: 'Synod Hospital, Durtlang'));
    expect(await countOf(db, 'doctors'), 1);
    final invs = await (db.select(db.invoices)..orderBy([(i) => OrderingTerm(expression: i.id)])).get();
    expect(invs.map((i) => i.doctorAddress), ['Civil Hospital, Aizawl', 'Synod Hospital, Durtlang']);
    expect(invs.map((i) => i.doctorRegNo), ['MMC-0412', null]);
    expect(await db.salesDao.doctorDetails('Dr. Nobody'), isNull);
  });

  test('H1 register: only H1 lines, prescriber details, returns as minus rows', () async {
    final b = await bill(
      [BillLineRequest(productId: h1, batchId: h1Batch, qty: 20), BillLineRequest(productId: h, batchId: hBatch, qty: 10)],
      reg: 'MMC-0412',
      address: 'Civil Hospital, Aizawl',
      at: DateTime(2026, 11, 3, 10),
    );
    final items = (await db.salesDao.invoiceWithItems(b.invoiceId))!.items;
    final h1Item = items.firstWhere((i) => i.productId == h1);
    await db.salesDao.saveCreditNote(
      SaveCreditNoteRequest(invoiceId: b.invoiceId, lines: [ReturnLineRequest(itemId: h1Item.id, qty: 5)], refundMode: 'Cash'),
      rules: const ReturnRules(),
      at: DateTime(2026, 11, 5, 9),
    );

    const f = RegisterFilter(from: '2026-11-01', to: '2026-11-30', schedule: ScheduleFilter.h1);
    final lines = await db.reportsDao.registerLines(f);
    final t = registerExportTable(
      filter: f,
      totals: await db.reportsDao.registerTotals(f),
      lines: lines.rows,
      groups: const [],
      store: const StoreIdentity(name: 'Zion Medicos'),
      rangeLabel: 'Nov 2026',
      generatedAt: DateTime(2026, 11, 30),
    );
    expect(t.title, 'Schedule H1 register');
    expect(t.columns, ['Date', 'Bill no', 'Patient', 'Patient no.', 'Prescriber', 'Reg. no.', 'Prescriber address', 'Medicine', 'Batch', 'Qty supplied']);
    expect(t.rows, hasLength(2)); // the sale and its return; no Schedule H line
    expect(t.rows.first.sublist(2, 10), ['Esther', 'OPD-24518', 'Dr. K. Lalnunmawii', 'MMC-0412', 'Civil Hospital, Aizawl', 'Alprazolam 0.5 mg Tablet', 'ALP1', '2 strips']);
    expect(t.rows.last[1], startsWith('CN')); // return under the credit-note number, oldest first
    expect(t.rows.last[5], 'MMC-0412'); // copied onto the credit note
    expect(t.rows.last[9], '−5 tabs');
    expect(t.footer, isNotEmpty);
  });
}
