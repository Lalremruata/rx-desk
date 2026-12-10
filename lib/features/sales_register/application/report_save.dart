import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/reports/export_table.dart';
import '../../../core/reports/report_header.dart';
import '../../../core/reports/report_pdf.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/save_file.dart';
import '../../settings/application/settings_providers.dart';
import '../../staff/application/session.dart';

enum ReportFormat {
  pdf('PDF'),
  xlsx('Excel');

  const ReportFormat(this.label);
  final String label;
}

/// The store and the signed-in staff member, for report headers.
({StoreIdentity store, String by}) reportSource(WidgetRef ref) =>
    (store: ref.read(settingsProvider).identity, by: ref.read(sessionProvider)?.name ?? '');

/// Builds [t] as a PDF or an Excel workbook off the UI isolate and asks
/// where to save it (SPEC §5.5b). Excel falls back to CSV. Returns the file
/// name saved, or null when cancelled.
Future<String?> saveReport(
  WidgetRef ref,
  ExportTable t, {
  required String fileBase,
  required ReportFormat format,
  String sheetName = 'Report',
}) async {
  final settings = ref.read(settingsProvider);
  String? path;
  switch (format) {
    case ReportFormat.pdf:
      final bytes = await buildReportPdfInIsolate(
        t,
        fonts: await ReportFontData.load(),
        accentArgb: colorFromHex(settings.accent).toARGB32(),
        author: settings.name,
      );
      path = await saveBytesAs('$fileBase.pdf', bytes);
    case ReportFormat.xlsx:
      try {
        path = await saveBytesAs('$fileBase.xlsx', await buildXlsxInIsolate(t, sheetName: _sheetName(sheetName)));
      } on Object {
        path = await saveTextAs('$fileBase.csv', buildCsv(t)); // CSV fallback
      }
  }
  return path?.split(RegExp(r'[/\\]')).last;
}

/// Excel sheet names: ≤ 31 chars, none of : \ / ? * [ ].
String _sheetName(String s) {
  final clean = s.replaceAll(RegExp(r'[:\\/?*\[\]]'), ' ').trim();
  return clean.length <= 31 ? clean : clean.substring(0, 31);
}
