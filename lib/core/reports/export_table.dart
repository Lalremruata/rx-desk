import 'dart:isolate';
import 'dart:typed_data';

import 'package:excel/excel.dart';

import '../utils/expiry.dart';

/// A money amount in an export cell, written as a number with `#,##0.00`
/// (SPEC §5.5b). A class, not [Paise], so it can be told apart from an int
/// at runtime and sent to an isolate.
final class MoneyCell {
  const MoneyCell(this.paise);
  final int paise;

  double get rupees => paise / 100; // export display only
  String get text => (paise / 100).toStringAsFixed(2);

  @override
  bool operator ==(Object other) => other is MoneyCell && other.paise == paise;
  @override
  int get hashCode => paise.hashCode;
  @override
  String toString() => text;
}

/// A calendar date in an export cell: a real Excel date (`dd-mm-yyyy`).
final class DateOnlyCell {
  const DateOnlyCell(this.year, this.month, this.day);
  factory DateOnlyCell.of(DateTime d) => DateOnlyCell(d.year, d.month, d.day);
  factory DateOnlyCell.key(String yyyyMmDd) => DateOnlyCell.of(parseDateKey(yyyyMmDd));

  final int year;
  final int month;
  final int day;

  String get text => '${day.toString().padLeft(2, '0')}-${month.toString().padLeft(2, '0')}-$year';

  @override
  bool operator ==(Object other) => other is DateOnlyCell && other.year == year && other.month == month && other.day == day;
  @override
  int get hashCode => Object.hash(year, month, day);
  @override
  String toString() => text;
}

/// A plain table to export (sendable to an isolate).
class ExportTable {
  const ExportTable({
    required this.title,
    required this.headerBlock,
    required this.columns,
    required this.rows,
    required this.totals,
    this.footer = const [],
  });

  final String title;

  /// Lines above the table: store name, address, licences, range, filters.
  final List<String> headerBlock;
  final List<String> columns;

  /// Cells are String, int, double, [MoneyCell] or [DateOnlyCell].
  final List<List<Object>> rows;

  /// Empty for no totals row.
  final List<Object> totals;

  /// Lines under the table, e.g. the signature block.
  final List<String> footer;
}

/// .xlsx bytes: header block, bold column row, rows, bold totals row, footer.
/// Money cells use `#,##0.00`, dates `dd-mm-yyyy`. (excel 4.x can't freeze
/// panes or set page setup — SPEC §5.5b "where supported".)
Uint8List buildXlsx(ExportTable t, {String sheetName = 'Sales register'}) {
  final excel = Excel.createExcel();
  final defaultSheet = excel.getDefaultSheet() ?? 'Sheet1';
  excel.rename(defaultSheet, sheetName);
  final sheet = excel[sheetName];
  const moneyFmt = NumFormat.standard_4; // #,##0.00
  final dateFmt = NumFormat.custom(formatCode: 'dd-mm-yyyy');

  CellValue cell(Object v) => switch (v) {
        final int i => IntCellValue(i),
        final double d => DoubleCellValue(d),
        final MoneyCell m => DoubleCellValue(m.rupees),
        final DateOnlyCell d => DateCellValue(year: d.year, month: d.month, day: d.day),
        _ => TextCellValue('$v'),
      };

  void style(int row, int col, Object v, {bool bold = false}) {
    final fmt = switch (v) {
      MoneyCell() => moneyFmt,
      DateOnlyCell() => dateFmt,
      _ => null,
    };
    if (fmt == null && !bold) return;
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row)).cellStyle =
        fmt == null ? CellStyle(bold: bold) : CellStyle(bold: bold, numberFormat: fmt);
  }

  var row = 0;
  for (final (i, h) in t.headerBlock.indexed) {
    sheet.appendRow([TextCellValue(h)]);
    if (i == 0) sheet.cell(CellIndex.indexByColumnRow(columnIndex: 0, rowIndex: 0)).cellStyle = CellStyle(bold: true, fontSize: 14);
    row++;
  }
  sheet.appendRow([]);
  row++;
  sheet.appendRow([for (final c in t.columns) TextCellValue(c)]);
  for (var c = 0; c < t.columns.length; c++) {
    sheet.cell(CellIndex.indexByColumnRow(columnIndex: c, rowIndex: row)).cellStyle = CellStyle(bold: true);
  }
  row++;
  for (final r in t.rows) {
    sheet.appendRow([for (final v in r) cell(v)]);
    for (final (c, v) in r.indexed) {
      style(row, c, v);
    }
    row++;
  }
  if (t.totals.isNotEmpty) {
    sheet.appendRow([for (final v in t.totals) cell(v)]);
    for (final (c, v) in t.totals.indexed) {
      style(row, c, v, bold: true);
    }
    row++;
  }
  if (t.footer.isNotEmpty) {
    sheet.appendRow([]);
    sheet.appendRow([]);
    for (final f in t.footer) {
      sheet.appendRow([TextCellValue(f)]);
    }
  }
  for (var c = 0; c < t.columns.length; c++) {
    sheet.setColumnAutoFit(c);
  }
  return Uint8List.fromList(excel.encode()!);
}

/// CSV fallback. Money as `1234.50`, dates as `dd-mm-yyyy`.
String buildCsv(ExportTable t) {
  String q(Object v) {
    final s = switch (v) {
      final MoneyCell m => m.text,
      final DateOnlyCell d => d.text,
      _ => '$v',
    };
    return s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
  }

  return [
    ...t.headerBlock.map(q),
    '',
    t.columns.map(q).join(','),
    for (final r in t.rows) r.map(q).join(','),
    if (t.totals.isNotEmpty) t.totals.map(q).join(','),
    if (t.footer.isNotEmpty) ...['', ...t.footer.map(q)],
  ].join('\n');
}

/// Builds the workbook off the UI isolate (SPEC §10).
Future<Uint8List> buildXlsxInIsolate(ExportTable t, {String sheetName = 'Sales register'}) =>
    Isolate.run(() => buildXlsx(t, sheetName: sheetName));
