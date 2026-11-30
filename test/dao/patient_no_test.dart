import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/customers_dao.dart';
import 'package:rx_desk/core/db/daos/sales_dao.dart';
import 'package:rx_desk/core/db/report_models.dart';
import 'package:rx_desk/core/sales/bill_rules.dart';
import 'package:rx_desk/core/sales/return_rules.dart';

import '../helpers/test_db.dart';

/// Patient number (hospital / OPD / IP no.) on bills, schema v17.
void main() {
  late AppDatabase db;
  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  Future<SavedBill> sell(int p, int b, {String patientNo = '', String? phone = '9800000001', DateTime? at, String schedule = ''}) =>
      db.salesDao.saveBill(
        SaveBillRequest(
          lines: [BillLineRequest(productId: p, batchId: b, qty: 1)],
          customerName: 'Esther',
          customerPhone: phone,
          doctorName: 'Dr. K. Lalnunmawii',
          patientNo: patientNo,
        ),
        rules: const BillRules(),
        at: at ?? t0,
      );

  Future<String?> customerPatientNo() async => (await db.select(db.customers).getSingle()).patientNo;

  test('stored on the invoice (cleaned) and remembered on the customer', () async {
    final (p, b) = await addMed(db, qty: 20);
    final bill = await sell(p, b, patientNo: '  OPD   24518 ');
    expect((await db.salesDao.invoiceWithItems(bill.invoiceId))!.invoice.patientNo, 'OPD 24518');
    expect(await customerPatientNo(), 'OPD 24518');

    // A blank one keeps what's remembered; the invoice stays null.
    final blank = await sell(p, b, at: t0.add(const Duration(minutes: 1)));
    expect((await db.salesDao.invoiceWithItems(blank.invoiceId))!.invoice.patientNo, isNull);
    expect(await customerPatientNo(), 'OPD 24518');

    // A different one replaces it.
    await sell(p, b, patientNo: 'IP-77', at: t0.add(const Duration(minutes: 2)));
    expect(await customerPatientNo(), 'IP-77');
  });

  test('no phone: kept on the bill, no customer', () async {
    final (p, b) = await addMed(db, qty: 20);
    final bill = await sell(p, b, patientNo: 'UHID 1', phone: null);
    expect((await db.salesDao.invoiceWithItems(bill.invoiceId))!.invoice.patientNo, 'UHID 1');
    expect(await countOf(db, 'customers'), 0);
  });

  test('too long is refused and nothing is written', () async {
    final (p, b) = await addMed(db, qty: 20);
    await expectLater(
      sell(p, b, patientNo: 'X' * (patientNoMaxLength + 1)),
      throwsA(isA<BillException>().having((e) => e.code, 'code', BillError.invalidPatientNo)),
    );
    expect(await countOf(db, 'invoices'), 0);
  });

  test('a credit note copies it', () async {
    final (p, b) = await addMed(db, qty: 20);
    final bill = await sell(p, b, patientNo: 'OPD-9');
    final item = (await db.salesDao.invoiceWithItems(bill.invoiceId))!.items.single;
    final cn = await db.salesDao.saveCreditNote(
      SaveCreditNoteRequest(invoiceId: bill.invoiceId, lines: [ReturnLineRequest(itemId: item.id, qty: 1)], refundMode: 'Cash'),
      rules: const ReturnRules(),
      at: t0.add(const Duration(hours: 1)),
    );
    expect((await db.salesDao.invoiceWithItems(cn.creditNoteId))!.invoice.patientNo, 'OPD-9');
  });

  test('Invoices search and the sales register find it; register lines carry it', () async {
    final (p, b) = await addMed(db, qty: 20, schedule: 'H');
    await sell(p, b, patientNo: 'OPD-24518');
    await sell(p, b, at: t0.add(const Duration(minutes: 1)));

    final hits = await db.salesDao.invoicePage(const InvoiceListFilter(from: '2026-11-01', to: '2026-11-30', search: 'opd-245'));
    expect(hits.rows, hasLength(1));
    expect(hits.rows.single.patientNo, 'OPD-24518');

    const rx = RegisterFilter(from: '2026-11-01', to: '2026-11-30', schedule: ScheduleFilter.rx);
    final all = await db.reportsDao.registerLines(rx);
    expect(all.rows.map((r) => r.patientNo).toSet(), {'OPD-24518', null});
    final found = await db.reportsDao.registerLines(rx.copyWith(search: 'opd-24518'));
    expect(found.rows.single.patientNo, 'OPD-24518');
  });

  test('Customers screen: add sets it, edit without it keeps it, edit with blank clears it', () async {
    final id = await db.customersDao.addCustomer(name: 'Mawii', phone: '9800000002', patientNo: ' UHID 55 ', at: t0);
    expect((await db.customersDao.customer(id)).patientNo, 'UHID 55');
    await db.customersDao.updateCustomer(id, name: 'Mawii', phone: '9800000002', creditLimit: null);
    expect((await db.customersDao.customer(id)).patientNo, 'UHID 55');
    await db.customersDao.updateCustomer(id, name: 'Mawii', phone: '9800000002', creditLimit: null, patientNo: '');
    expect((await db.customersDao.customer(id)).patientNo, isNull);
    await expectLater(
      db.customersDao.updateCustomer(id, name: 'Mawii', phone: '9800000002', creditLimit: null, patientNo: 'X' * 31),
      throwsA(isA<CustomerException>()),
    );
  });
}
