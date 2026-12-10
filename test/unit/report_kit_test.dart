import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/reports/export_table.dart';
import 'package:rx_desk/core/reports/report_header.dart';
import 'package:rx_desk/core/reports/report_pdf.dart';

void main() {
  const store = StoreIdentity(
    name: 'Zion Medicos',
    addressLines: ['Dawrpui', '', 'Aizawl Mizoram 796001'],
    phone: '98620 00000',
    dl20b: 'MZ-20B-118',
    dl21b: 'MZ-21B-118',
    gstin: '15ABCDE1234F1Z5',
    pharmacistName: 'R. Lalremruata',
    pharmacistRegNo: 'MPC-0412',
  );

  test('header carries address, licences and GSTIN; blank lines dropped', () {
    final h = reportHeaderLines(store, title: 'Monthly stock statement', period: 'November 2026', generatedAt: DateTime(2026, 12, 1, 9, 5), generatedBy: 'Owner');
    expect(h, [
      'Zion Medicos',
      'Dawrpui, Aizawl Mizoram 796001',
      'Phone 98620 00000',
      'D.L. No. 20B: MZ-20B-118 · 21B: MZ-21B-118',
      'GSTIN 15ABCDE1234F1Z5',
      'Monthly stock statement',
      'Period: November 2026',
      'Generated 1 Dec 2026 09:05 by Owner',
    ]);
    final bare = reportHeaderLines(const StoreIdentity(name: 'S'), title: 'T', period: 'P', generatedAt: DateTime(2026));
    expect(bare.any((l) => l.startsWith('D.L.') || l.startsWith('GSTIN') || l.startsWith('Phone')), isFalse);
  });

  test('signature block names the pharmacist and leaves the MO line blank', () {
    final s = signatureLines(store);
    expect(s.first, contains('R. Lalremruata · Reg. No. MPC-0412'));
    expect(s, contains('Medical Officer: ____________________'));
  });

  final table = ExportTable(
    title: 'Test',
    headerBlock: const ['Zion Medicos', 'Test'],
    columns: const ['Date', 'Medicine', 'Qty', 'Value ₹'],
    rows: [
      [DateOnlyCell.key('2026-11-09'), 'Amoxicillin, 500 mg', 10, const MoneyCell(123450)],
    ],
    totals: const ['Total', '', 10, MoneyCell(123450)],
    footer: signatureLines(store),
  );

  test('CSV writes money as 1234.50 and dates as dd-mm-yyyy', () {
    final csv = buildCsv(table);
    expect(csv, contains('09-11-2026,"Amoxicillin, 500 mg",10,1234.50'));
    expect(csv, contains('Total,,10,1234.50'));
    expect(csv, contains('Medical Officer: ____________________'));
  });

  test('xlsx money is a number with #,##0.00 and dates are date cells', () {
    final x = Excel.decodeBytes(buildXlsx(table, sheetName: 'Test'));
    final sheet = x['Test'];
    // header block (2) + blank + column row → first data row is index 4.
    final date = sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 4));
    final money = sheet.cell(CellIndex.indexByColumnRow(columnIndex: 3, rowIndex: 4));
    expect(date.value, isA<DateCellValue>());
    expect(money.value, isA<DoubleCellValue>());
    expect((money.value! as DoubleCellValue).value, 1234.5);
    expect(money.cellStyle?.numberFormat.formatCode, '#,##0.00');
  });

  test('PDF builds a multi-page A4 report', () async {
    final big = ExportTable(
      title: 'Big',
      headerBlock: reportHeaderLines(store, title: 'Big', period: 'Nov 2026', generatedAt: DateTime(2026, 12)),
      columns: const ['Medicine', 'Qty', 'Value ₹'],
      rows: [for (var i = 0; i < 400; i++) ['Medicine $i', i, MoneyCell(i * 100)]],
      totals: const ['Total', 0, MoneyCell(0)],
      footer: signatureLines(store),
    );
    final bytes = await buildReportPdf(big, fonts: ReportFontData.fromDirectory('assets/fonts'), accentArgb: 0xFF0F766E);
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(10000));
  });

  test('pdf cell text uses Indian grouping without the ₹ sign', () {
    expect(pdfCellText(const MoneyCell(12345678)), '1,23,456.78');
    expect(pdfCellText(DateOnlyCell.key('2026-04-01')), '01-04-2026');
  });
}
