import '../../../core/db/report_models.dart';
import '../../../core/reports/export_table.dart';
import '../../../core/reports/report_header.dart';
import '../../../core/utils/expiry.dart';
import '../../../core/utils/pack.dart';

export '../../../core/reports/export_table.dart';

/// Builds the export table for exactly what's on screen (SPEC §5.5).
ExportTable registerExportTable({
  required RegisterFilter filter,
  required RegisterTotals totals,
  required List<RegisterLine> lines,
  required List<RegisterGroupRow> groups,
  required StoreIdentity store,
  required String rangeLabel,
  required DateTime generatedAt,
  String generatedBy = '',
}) {
  final filters = <String>[
    if (filter.search.trim().isNotEmpty) 'Search: ${filter.search.trim()}',
    if (filter.maker != null) 'Maker: ${filter.maker}',
    if (filter.category != null) 'Category: ${filter.category}',
    if (filter.schedule != ScheduleFilter.all) 'Schedule: ${filter.schedule.label}',
    if (filter.payment != null) 'Payment: ${filter.payment}',
    if (filter.doctor != null) 'Doctor: ${filter.doctor}',
  ];
  final title = filter.schedule.isRxRegister && filter.group == RegisterGroup.none
      ? 'Schedule H / H1 register'
      : filter.group == RegisterGroup.none
          ? 'Sales register — item lines'
          : 'Sales register — by ${filter.group.label.toLowerCase()}';
  final header = reportHeaderLines(store, title: title, period: rangeLabel, filters: filters, generatedAt: generatedAt, generatedBy: generatedBy);

  if (filter.group != RegisterGroup.none) {
    final share = totals.net.value == 0 ? 0.0 : 1 / totals.net.value;
    return ExportTable(
      title: title,
      headerBlock: header,
      columns: [filter.group.label, 'Bills', 'Units', 'Gross ₹', 'Taxable ₹', 'GST ₹', 'Net ₹', 'Share %'],
      rows: [
        for (final g in groups)
          [
            g.label,
            g.bills,
            g.units,
            MoneyCell(g.gross.value),
            MoneyCell(g.taxable.value),
            MoneyCell(g.tax.value),
            MoneyCell(g.net.value),
            double.parse((g.net.value * share * 100).toStringAsFixed(1)),
          ],
      ],
      totals: [
        'Total',
        totals.bills,
        totals.units,
        MoneyCell(totals.gross.value),
        MoneyCell(totals.taxable.value),
        MoneyCell(totals.tax.value),
        MoneyCell(totals.net.value),
        100.0,
      ],
    );
  }

  DateTime at(RegisterLine l) => DateTime.fromMillisecondsSinceEpoch(l.createdAt, isUtc: true).toLocal();

  // The statutory Schedule H1 register: prescriber's name and address,
  // patient, drug and quantity supplied (SPEC §5.5b), oldest first.
  if (filter.schedule == ScheduleFilter.h1) {
    final ordered = [...lines]..sort((a, b) => a.createdAt != b.createdAt ? a.createdAt.compareTo(b.createdAt) : a.id.compareTo(b.id));
    return ExportTable(
      title: 'Schedule H1 register',
      headerBlock: reportHeaderLines(store, title: 'Schedule H1 register', period: rangeLabel, filters: filters, generatedAt: generatedAt, generatedBy: generatedBy),
      columns: ['Date', 'Bill no', 'Patient', 'Patient no.', 'Prescriber', 'Reg. no.', 'Prescriber address', 'Medicine', 'Batch', 'Qty supplied'],
      rows: [
        for (final l in ordered)
          [
            DateOnlyCell.key(l.saleDate),
            l.billNo,
            l.customer,
            l.patientNo ?? '',
            l.doctor ?? '',
            l.doctorRegNo ?? '',
            l.doctorAddress ?? '',
            l.medicine,
            l.batchNo,
            formatPackQty(l.qty, l.packSize, l.category),
          ],
      ],
      totals: ['Total', '${totals.bills} bills', '', '', '', '', '', '', '', ''],
      footer: signatureLines(store),
    );
  }

  if (filter.schedule.isRxRegister) {
    return ExportTable(
      title: title,
      headerBlock: header,
      columns: ['Date', 'Time', 'Bill no', 'Patient', 'Patient no.', 'Doctor', 'Medicine', 'Schedule', 'Batch', 'Qty'],
      rows: [
        for (final l in lines)
          [DateOnlyCell.key(l.saleDate), formatTime(at(l)), l.billNo, l.customer, l.patientNo ?? '', l.doctor ?? '', l.medicine, l.schedule, l.batchNo, l.qty],
      ],
      totals: ['Total', '', '${totals.bills} bills', '', '', '', '', '', '', totals.units],
      footer: signatureLines(store),
    );
  }
  return ExportTable(
    title: title,
    headerBlock: header,
    columns: ['Date', 'Time', 'Bill no', 'Medicine', 'Salt', 'Maker', 'HSN', 'Batch', 'Qty', 'MRP ₹', 'Discount ₹', 'Taxable ₹', 'GST %', 'Net ₹', 'Payment'],
    rows: [
      for (final l in lines)
        [
          DateOnlyCell.key(l.saleDate),
          formatTime(at(l)),
          l.billNo,
          l.medicine,
          l.salt,
          l.maker,
          l.hsn,
          l.batchNo,
          l.qty,
          MoneyCell(l.mrp.value),
          MoneyCell(l.discount.value),
          MoneyCell(l.taxable.value),
          l.gstRate,
          MoneyCell(l.net.value),
          l.payment,
        ],
    ],
    totals: [
      'Total',
      '',
      '${totals.bills} bills',
      '', '', '', '', '',
      totals.units,
      '',
      MoneyCell(totals.discount.value),
      MoneyCell(totals.taxable.value),
      '',
      MoneyCell(totals.net.value),
      '',
    ],
  );
}
