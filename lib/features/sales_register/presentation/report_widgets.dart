import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/reports/export_table.dart';
import '../../../core/router/routes.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/widgets/widgets.dart';
import '../application/consumption_export.dart';
import '../application/report_save.dart';

/// "← Sales register" and the report's title.
class ReportTitleRow extends StatelessWidget {
  const ReportTitleRow({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        TextButton.icon(
          key: const ValueKey('report-back'),
          onPressed: () => context.go(Routes.register),
          icon: const Icon(Icons.arrow_back_rounded, size: 18),
          label: const Text('Sales register'),
        ),
        const SizedBox(width: AppSpace.sm),
        Expanded(child: Semantics(header: true, child: Text(title, style: AppType.cardTitle, overflow: TextOverflow.ellipsis))),
      ],
    );
  }
}

/// ‹ November 2026 ›
class MonthStepper extends StatelessWidget {
  const MonthStepper({super.key, required this.month, required this.onMove});

  /// 'YYYY-MM'.
  final String month;
  final ValueChanged<int> onMove;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(key: const ValueKey('month-prev'), tooltip: 'Previous month', onPressed: () => onMove(-1), icon: const Icon(Icons.chevron_left_rounded)),
        SizedBox(
          width: 150,
          child: Text(monthTitle(month), key: const ValueKey('month-label'), textAlign: TextAlign.center, style: AppType.bodyStrong),
        ),
        IconButton(key: const ValueKey('month-next'), tooltip: 'Next month', onPressed: () => onMove(1), icon: const Icon(Icons.chevron_right_rounded)),
      ],
    );
  }
}

/// Separate PDF and Excel buttons (SPEC §5.5b). [build] makes the table
/// (all rows, not just the page); the buttons save it and show a toast.
class ReportExportButtons extends ConsumerStatefulWidget {
  const ReportExportButtons({super.key, required this.build, required this.fileBase, required this.sheetName, this.countNoun = 'rows'});

  final Future<ExportTable> Function() build;
  final String fileBase;
  final String sheetName;
  final String countNoun;

  @override
  ConsumerState<ReportExportButtons> createState() => _ReportExportButtonsState();
}

class _ReportExportButtonsState extends ConsumerState<ReportExportButtons> {
  ReportFormat? _busy;

  Future<void> _export(ReportFormat f) async {
    setState(() => _busy = f);
    final toasts = ref.read(toastsProvider.notifier);
    try {
      final t = await widget.build();
      final name = await saveReport(ref, t, fileBase: widget.fileBase, format: f, sheetName: widget.sheetName);
      if (name != null) toasts.show('$name saved · ${t.rows.length} ${widget.countNoun}');
    } on Object catch (e) {
      toasts.show('Export failed: $e', warn: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpace.sm,
      children: [
        AppButton.secondary(
          key: const ValueKey('report-pdf'),
          label: _busy == ReportFormat.pdf ? 'Making PDF…' : 'PDF',
          icon: Icons.picture_as_pdf_outlined,
          onPressed: _busy != null ? null : () => _export(ReportFormat.pdf),
        ),
        AppButton.secondary(
          key: const ValueKey('report-excel'),
          label: _busy == ReportFormat.xlsx ? 'Exporting…' : 'Excel',
          icon: Icons.table_view_outlined,
          onPressed: _busy != null ? null : () => _export(ReportFormat.xlsx),
        ),
      ],
    );
  }
}
