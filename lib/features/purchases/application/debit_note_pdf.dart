import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../../core/db/daos/dues_dao.dart';
import '../../../core/money/paise.dart';
import '../../../core/utils/expiry.dart';
import '../../../core/utils/pack.dart';
import '../../invoices/application/invoice_pdf.dart';

/// Where the credit for a returned lot stands, in words for the debit note.
String debitNoteStatus(DebitNoteData d) => switch (d.status) {
      'pending' => 'Awaiting your credit note',
      'settled' => switch (d.settleMode) {
          'credit_note' => 'Credited by your credit note${d.creditNoteRef.isEmpty ? '' : ' ${d.creditNoteRef}'} · ${formatInr(d.amount)}',
          'less_on_bill' => 'Credited as less on your bill · ${formatInr(d.amount)}',
          'replaced' => 'Replaced with fresh stock',
          'refund' => 'Refunded · ${formatInr(d.amount)}',
          _ => 'Credited · ${formatInr(d.amount)}',
        },
      _ => 'Credited by your credit note${d.reference.isEmpty ? '' : ' ${d.reference}'} · ${formatInr(d.amount)}',
    };

/// A4 debit note to send back with returned goods (SPEC §4.8). Values are at
/// purchase rate, GST included as billed — no tax split.
Future<Uint8List> buildDebitNotePdf(
  DebitNoteData d, {
  required String storeName,
  required List<String> storeLines,
  required InvoiceFonts fonts,
  required int accentArgb,
}) {
  final accent = PdfColor.fromInt(accentArgb);
  const muted = PdfColors.grey700;
  final pdf = pw.Document(title: 'Debit note ${d.docNo}', author: storeName, creator: 'RxDesk');
  final theme = pw.ThemeData.withFont(base: fonts.regular, bold: fonts.bold).copyWith(defaultTextStyle: const pw.TextStyle(fontSize: 9.5));
  const small = pw.TextStyle(fontSize: 8.5, color: muted);
  final strong = pw.TextStyle(font: fonts.bold);
  final anyRate = d.lines.any((l) => l.rate != null);

  pw.Widget cell(String text, {bool end = false, pw.TextStyle? style}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: pw.Text(text, textAlign: end ? pw.TextAlign.right : pw.TextAlign.left, style: style),
      );

  pdf.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.copyWith(
        marginLeft: 14 * PdfPageFormat.mm,
        marginRight: 14 * PdfPageFormat.mm,
        marginTop: 14 * PdfPageFormat.mm,
        marginBottom: 14 * PdfPageFormat.mm,
      ),
      theme: theme,
      header: (ctx) => ctx.pageNumber == 1
          ? pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(storeName, style: pw.TextStyle(font: fonts.bold, fontSize: 15, color: accent)),
                          for (final l in storeLines) pw.Text(l, style: small),
                        ],
                      ),
                    ),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        pw.Text('DEBIT NOTE', style: pw.TextStyle(font: fonts.bold, letterSpacing: 1)),
                        pw.Text(d.docNo, style: pw.TextStyle(font: fonts.bold, fontSize: 13)),
                        pw.Text(dayLabel(d.date), style: small),
                      ],
                    ),
                  ],
                ),
                pw.SizedBox(height: 10),
                pw.Text('To', style: small),
                pw.Text(d.supplierName, style: strong),
                if (d.supplierPhone.isNotEmpty) pw.Text(d.supplierPhone, style: small),
                if (d.supplierGstin.isNotEmpty) pw.Text('GSTIN ${d.supplierGstin}', style: small),
                pw.SizedBox(height: 6),
                pw.Text('We have returned the goods below. Please credit our account.', style: small),
                pw.SizedBox(height: 8),
              ],
            )
          : pw.Text('Debit note ${d.docNo} (continued)', style: small),
      footer: (ctx) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: small),
      ),
      build: (_) => [
        pw.Table(
          border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.5)),
          columnWidths: const {
            0: pw.FixedColumnWidth(20),
            1: pw.FlexColumnWidth(),
            2: pw.FixedColumnWidth(70),
            3: pw.FixedColumnWidth(54),
            4: pw.FixedColumnWidth(86),
            5: pw.FixedColumnWidth(58),
            6: pw.FixedColumnWidth(66),
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: PdfColors.grey200),
              children: [
                cell('#', style: strong),
                cell('Item', style: strong),
                cell('Batch', style: strong),
                cell('Exp', style: strong),
                cell('Qty', end: true, style: strong),
                cell('Rate', end: true, style: strong),
                cell('Value', end: true, style: strong),
              ],
            ),
            for (final (i, l) in d.lines.indexed)
              pw.TableRow(
                children: [
                  cell('${i + 1}'),
                  cell(l.itemName),
                  cell(l.batchNo),
                  cell(formatExpiry(l.expiry)),
                  cell(formatPackQty(l.qty, l.packSize, l.category), end: true),
                  cell(l.rate == null ? '—' : formatInr(l.rate!), end: true),
                  cell(l.value == null ? '—' : formatInr(l.value!), end: true),
                ],
              ),
          ],
        ),
        pw.SizedBox(height: 10),
        if (anyRate)
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text('Value at purchase rate: ${formatInr(d.value)}', style: pw.TextStyle(font: fonts.bold, fontSize: 12)),
          ),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text('Rates per sale unit as billed, GST included.', style: small),
        ),
        pw.SizedBox(height: 10),
        pw.Text(debitNoteStatus(d), style: strong),
        if (d.note.isNotEmpty) pw.Text(d.note, style: small),
        pw.SizedBox(height: 36),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text('Received by (stockist)', style: small),
            pw.Text('For $storeName', style: small),
          ],
        ),
      ],
    ),
  );
  return pdf.save();
}
