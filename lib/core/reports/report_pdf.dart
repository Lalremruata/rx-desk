import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../money/paise.dart';
import 'export_table.dart';

/// Raw bundled font bytes (sendable to an isolate; fonts are built there).
class ReportFontData {
  const ReportFontData({required this.regular, required this.bold});

  final ByteData regular;
  final ByteData bold;

  static ReportFontData? _cache;

  /// From the app's asset bundle (no runtime font download).
  static Future<ReportFontData> load() async => _cache ??= ReportFontData(
        regular: await rootBundle.load('assets/fonts/Inter-Regular.ttf'),
        bold: await rootBundle.load('assets/fonts/Inter-Bold.ttf'),
      );

  /// From a fonts directory on disk (tests).
  factory ReportFontData.fromDirectory(String dir) {
    ByteData f(String n) => ByteData.sublistView(File('$dir/$n').readAsBytesSync());
    return ReportFontData(regular: f('Inter-Regular.ttf'), bold: f('Inter-Bold.ttf'));
  }
}

/// Text for a cell in the PDF: money with Indian grouping (the column
/// heading carries ₹), dates dd-mm-yyyy.
String pdfCellText(Object v) => switch (v) {
      final MoneyCell m => formatInr(Paise(m.paise)).replaceFirst('₹', ''),
      final DateOnlyCell d => d.text,
      final double d => d == d.roundToDouble() ? d.toStringAsFixed(0) : d.toStringAsFixed(2),
      _ => '$v',
    };

bool _isNumeric(Object v) => v is int || v is double || v is MoneyCell;

/// More than this many columns, or a table too wide for portrait at 8.5 pt
/// → landscape (SPEC §5.5b).
const int portraitMaxColumns = 10;

/// A4 report: header block, a table whose column row repeats on every page,
/// totals row, signature block, "Page X of Y" (SPEC §5.5b).
Future<Uint8List> buildReportPdf(ExportTable t, {required ReportFontData fonts, required int accentArgb, String author = ''}) {
  final regular = pw.Font.ttf(fonts.regular);
  final bold = pw.Font.ttf(fonts.bold);
  final accent = PdfColor.fromInt(accentArgb);
  const muted = PdfColors.grey700;
  // Characters each column wants: the longest word of its heading (bold, so
  // a little wider; never broken mid-word) or its widest value, capped so
  // long names wrap instead of squeezing the rest.
  final want = [
    for (var c = 0; c < t.columns.length; c++)
      [
        ...t.columns[c].split(RegExp(r'\s+')).map((w) => (w.length * 1.15).ceil()),
        for (final r in t.rows.take(500))
          if (c < r.length) pdfCellText(r[c]).length.clamp(0, 26),
        if (c < t.totals.length) pdfCellText(t.totals[c]).length.clamp(0, 26),
      ].fold<int>(4, (a, b) => b > a ? b : a),
  ];
  const margin = 12 * PdfPageFormat.mm;
  double need(double size, double padH) => want.fold<double>(0, (a, n) => a + n * size * 0.56 + 2 * padH);
  // Portrait when the table fits at 8.5 pt (and ≤ 10 columns), else landscape,
  // shrinking the type for very wide tables (31-day registers).
  final portraitWidth = PdfPageFormat.a4.width - 2 * margin;
  final landscapeWidth = PdfPageFormat.a4.height - 2 * margin;
  final wide = t.columns.length > portraitMaxColumns || need(8.5, 3) > portraitWidth;
  final veryWide = wide && need(7.5, 3) > landscapeWidth;
  final fontSize = veryWide ? 6.0 : wide ? 7.5 : 8.5;
  final format = (wide ? PdfPageFormat.a4.landscape : PdfPageFormat.a4).copyWith(
    marginLeft: margin,
    marginRight: margin,
    marginTop: margin,
    marginBottom: margin,
  );
  final cellStyle = pw.TextStyle(font: regular, fontSize: fontSize);
  final boldStyle = pw.TextStyle(font: bold, fontSize: fontSize);
  final pad = pw.EdgeInsets.symmetric(horizontal: veryWide ? 1.5 : 3, vertical: 2);

  // A column is right-aligned when its first non-blank value is a number.
  final numeric = List<bool>.generate(t.columns.length, (c) {
    for (final r in t.rows) {
      if (c < r.length && '${r[c]}'.isNotEmpty) return _isNumeric(r[c]);
    }
    return c < t.totals.length && _isNumeric(t.totals[c]);
  });

  // Columns share the width in proportion to what they want (+ padding).
  final widths = <int, pw.TableColumnWidth>{
    for (var c = 0; c < t.columns.length; c++) c: pw.FlexColumnWidth(want[c] * fontSize * 0.56 + 2 * pad.horizontal / 2),
  };

  pw.Widget cell(Object v, int c, pw.TextStyle style) => pw.Padding(
        padding: pad,
        child: pw.Text(pdfCellText(v), style: style, textAlign: numeric[c] ? pw.TextAlign.right : pw.TextAlign.left),
      );

  pw.TableRow row(List<Object> values, pw.TextStyle style, {bool repeat = false, PdfColor? fill}) => pw.TableRow(
        repeat: repeat,
        decoration: fill == null ? null : pw.BoxDecoration(color: fill),
        children: [for (var c = 0; c < t.columns.length; c++) cell(c < values.length ? values[c] : '', c, style)],
      );

  final header = t.headerBlock;
  final doc = pw.Document(title: t.title, author: author, creator: 'RxDesk');
  doc.addPage(
    pw.MultiPage(
      pageFormat: format,
      maxPages: 100000,
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
      footer: (ctx) => pw.Container(
        alignment: pw.Alignment.centerRight,
        margin: const pw.EdgeInsets.only(top: 6),
        child: pw.Text('${t.title} · Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 7.5, color: muted)),
      ),
      build: (_) => [
        if (header.isNotEmpty) pw.Text(header.first, style: pw.TextStyle(font: bold, fontSize: 14, color: accent)),
        for (final (i, h) in header.indexed.skip(1))
          pw.Text(h, style: h == t.title ? pw.TextStyle(font: bold, fontSize: 11) : pw.TextStyle(fontSize: i < 5 ? 9 : 8.5, color: muted)),
        pw.SizedBox(height: 8),
        pw.Table(
          border: const pw.TableBorder(
            horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: 0.4),
            bottom: pw.BorderSide(color: PdfColors.grey500, width: 0.6),
            top: pw.BorderSide(color: PdfColors.grey500, width: 0.6),
          ),
          defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
          columnWidths: widths,
          children: [
            row(t.columns, boldStyle, repeat: true, fill: PdfColors.grey200),
            for (final r in t.rows) row(r, cellStyle),
            if (t.totals.isNotEmpty) row(t.totals, boldStyle, fill: PdfColors.grey100),
          ],
        ),
        if (t.rows.isEmpty) pw.Padding(padding: const pw.EdgeInsets.all(8), child: pw.Text('Nothing to report for this period.', style: const pw.TextStyle(color: muted))),
        if (t.footer.isNotEmpty) ...[
          pw.SizedBox(height: 36),
          pw.Wrap(
            spacing: 28,
            runSpacing: 14,
            children: [for (final f in t.footer) pw.Text(f, style: const pw.TextStyle(fontSize: 9))],
          ),
        ],
      ],
    ),
  );
  return doc.save();
}

/// Builds the PDF off the UI isolate (SPEC §10).
Future<Uint8List> buildReportPdfInIsolate(ExportTable t, {required ReportFontData fonts, required int accentArgb, String author = ''}) =>
    Isolate.run(() => buildReportPdf(t, fonts: fonts, accentArgb: accentArgb, author: author));
