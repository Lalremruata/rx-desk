/// Expiry returns to a stockist, credit later (SPEC §4.8). Pure Dart —
/// amounts are integer paise.
library;

import '../money/paise.dart';
import 'purchase_rules.dart';

/// Ledger status of a return: credited when made ('active', today's path),
/// waiting for the stockist's credit, or settled later.
abstract final class ReturnStatus {
  static const String active = 'active';
  static const String pending = 'pending';
  static const String settled = 'settled';
  static const String void_ = 'void';
}

/// How the stockist gave the credit for a return.
enum SettleMode {
  creditNote('credit_note', 'Credit note', 'credit note'),
  lessOnBill('less_on_bill', 'Less on a bill', 'less on bill'),
  replaced('replaced', 'Replacement stock', 'replaced'),
  refund('refund', 'Cash / UPI back', 'paid back');

  const SettleMode(this.code, this.label, this.short);
  final String code;

  /// Pill label in the settle dialog.
  final String label;

  /// After "Return · " in a statement.
  final String short;

  static SettleMode? parse(String? code) {
    for (final m in values) {
      if (m.code == code) return m;
    }
    return null;
  }
}

/// Modes a stockist can pay a return back in.
const List<String> refundModes = ['Cash', 'UPI'];

/// Value per sale unit for a returned batch: what its latest stockist bill
/// line cost per unit, else the batch's own purchase rate, else unknown
/// (the user types it).
Paise? returnRate({Paise? lineAmount, int? lineStockUnits, int? batchRatePaise}) {
  if (lineAmount != null && lineStockUnits != null) {
    final r = purchaseRate(lineAmount, lineStockUnits);
    if (r != null) return r;
  }
  if (batchRatePaise != null && batchRatePaise > 0) return Paise(batchRatePaise);
  return null;
}

/// Σ qty × rate (units × paise per unit). Lines without a rate count 0.
Paise returnValue(Iterable<(int qty, Paise? rate)> lines) =>
    Paise(lines.fold<int>(0, (s, l) => s + l.$1 * (l.$2?.value ?? 0)));

/// How much less than the return's value the stockist credited (0 when
/// they credited the value or more).
Paise shortBy(Paise value, Paise credited) => Paise(value.value > credited.value ? value.value - credited.value : 0);
