/// Monthly stock statement (SPEC §5.5b): per medicine, Opening + the month's
/// movements by kind = Closing. Quantities are in stock units (tablets for
/// medicines sold loose, otherwise packs). Pure Dart.
library;

/// One SQL aggregate: the month's Σ delta for a movement reason, split by
/// sign (an `adjust` can go either way).
class MovementSum {
  const MovementSum(this.reason, this.delta);

  /// `stock_movements.reason`.
  final String reason;

  /// Σ delta of the rows with this reason and sign (never mixes signs).
  final int delta;
}

class StockStatementFigures {
  const StockStatementFigures({
    required this.opening,
    required this.received,
    required this.issued,
    required this.returned,
    required this.supplierReturned,
    required this.writtenOff,
    required this.adjustedIn,
    required this.repacked,
    required this.closing,
  });

  final int opening;

  /// `receive` + `opening` (stock added when a medicine is created).
  final int received;

  /// Units sold, net of cancelled bills (`sale` + `cancel`), as a positive number.
  final int issued;

  /// Customer returns put back on the shelf (`return` + `restore`).
  final int returned;

  /// Sent back to stockists (`supplier_return`), as a positive number.
  final int supplierReturned;

  /// Damaged / expired / counted short: `write_off` and every negative
  /// correction, as a positive number.
  final int writtenOff;

  /// Counted over: positive corrections.
  final int adjustedIn;

  /// Units-per-pack conversions (`repack`), signed.
  final int repacked;
  final int closing;

  /// Opening + Received − Issued + Returned − Supplier return − Written off
  /// + Adjusted + Repack. Always equals [closing] for figures built by
  /// [stockStatementFigures].
  int get computedClosing => opening + received - issued + returned - supplierReturned - writtenOff + adjustedIn + repacked;

  bool get isEmpty =>
      opening == 0 && closing == 0 && received == 0 && issued == 0 && returned == 0 && supplierReturned == 0 && writtenOff == 0 && adjustedIn == 0 && repacked == 0;
}

/// Figures for one medicine. [stockNow] is Σ batches.qty today,
/// [afterMonth] is Σ delta of movements after the month ended, [month] the
/// month's movement sums. Closing is anchored on today's real stock, so the
/// current month's closing always equals the batches.
StockStatementFigures stockStatementFigures({required int stockNow, required int afterMonth, required List<MovementSum> month}) {
  var received = 0, sold = 0, returned = 0, supplier = 0, writeOff = 0, adjustIn = 0, repack = 0;
  for (final m in month) {
    switch (m.reason) {
      case 'receive' || 'opening':
        received += m.delta;
      case 'sale' || 'cancel':
        sold += m.delta;
      case 'return' || 'restore':
        returned += m.delta;
      case 'supplier_return':
        supplier += m.delta;
      case 'repack':
        repack += m.delta;
      default: // 'adjust', 'write_off' and anything newer: by sign.
        if (m.delta < 0) {
          writeOff += m.delta;
        } else {
          adjustIn += m.delta;
        }
    }
  }
  final closing = stockNow - afterMonth;
  final net = received + sold + returned + supplier + writeOff + adjustIn + repack;
  return StockStatementFigures(
    opening: closing - net,
    received: received,
    issued: -sold,
    returned: returned,
    supplierReturned: -supplier,
    writtenOff: -writeOff,
    adjustedIn: adjustIn,
    repacked: repack,
    closing: closing,
  );
}

/// Local-time bounds of 'YYYY-MM' as epoch ms: [start, end).
(int start, int end) monthBoundsMs(String month) {
  final y = int.parse(month.substring(0, 4));
  final m = int.parse(month.substring(5, 7));
  return (DateTime(y, m).millisecondsSinceEpoch, DateTime(y, m + 1).millisecondsSinceEpoch);
}
