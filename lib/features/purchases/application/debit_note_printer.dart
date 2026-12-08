import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/widgets.dart';
import '../../invoices/application/invoice_pdf.dart';
import '../../settings/application/settings_providers.dart';
import '../data/purchases_repository.dart';
import 'debit_note_pdf.dart';

/// Prints (or saves as PDF, from the print dialog) the debit note for a
/// return to a stockist (SPEC §4.8). Lives in a keep-alive provider so a
/// dialog can close before printing starts; tests swap it for a fake.
class DebitNotePrinter {
  DebitNotePrinter(this._ref);

  final Ref _ref;

  Future<void> print(int ledgerId) async {
    final toasts = _ref.read(toastsProvider.notifier);
    try {
      final d = await _ref.read(purchasesRepositoryProvider).debitNote(ledgerId);
      if (d == null) {
        toasts.show('That entry isn’t a return', warn: true);
        return;
      }
      final s = _ref.read(settingsProvider);
      final place = [s.city, s.state, s.pin].where((x) => x.trim().isNotEmpty).join(', ');
      final bytes = await buildDebitNotePdf(
        d,
        storeName: s.name,
        storeLines: [
          [s.addr1, s.addr2, place].where((x) => x.trim().isNotEmpty).join(', '),
          [if (s.phone.isNotEmpty) 'Ph ${s.phone}', if (s.gstin.isNotEmpty) 'GSTIN ${s.gstin}'].join(' · '),
        ].where((x) => x.isNotEmpty).toList(),
        fonts: await InvoiceFonts.load(),
        accentArgb: colorFromHex(s.accent).toARGB32(),
      );
      // dynamicLayout: false — see InvoicePrinter (macOS deadlock).
      await Printing.layoutPdf(onLayout: (_) async => bytes, name: 'Debit note ${d.docNo}', dynamicLayout: false);
    } on Object catch (e) {
      toasts.show('Printing failed: $e', warn: true);
    }
  }
}

final debitNotePrinterProvider = Provider<DebitNotePrinter>(DebitNotePrinter.new);
