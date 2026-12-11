import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../core/db/models.dart';
import '../../../core/money/gst.dart';
import '../../../core/money/paise.dart';
import '../../../core/sales/bill_rules.dart';
import '../../../core/utils/pack.dart';

part 'bill_state.freezed.dart';

/// One line in the bill being built.
@freezed
abstract class BillLine with _$BillLine {
  const factory BillLine({
    required int productId,
    required int batchId,
    required String name,
    required String salt,
    required String maker,
    required String schedule,
    required String batchNo,
    required String expiry,
    required Paise mrp,
    required int gstRate,

    /// In units (tablets); a whole number of packs unless [loose].
    required int qty,

    /// Units available in the batch when added (cap for qty).
    required int maxQty,

    /// Units per pack (1 = not sold loose); MRP is per pack.
    @Default(1) int packSize,
    @Default('') String category,

    /// Qty is entered in loose units (Tab) instead of packs (Strip).
    @Default(false) bool loose,
  }) = _BillLine;

  const BillLine._();

  String get key => '$productId|$batchId';
  bool get isRx => isRxSchedule(schedule);
  bool get sellsLoose => packSize > 1;

  /// Units one step of the qty field stands for.
  int get step => loose ? 1 : packSize;

  /// The number in the qty field: packs, or loose units.
  int get shownQty => qty ~/ step;

  /// Things handed over (packs or loose units), for counts.
  int get count => sellsLoose ? shownQty : qty;

  /// Line total at MRP, pro-rata for loose units (SPEC §4.9).
  Paise get amount => proRataGross(mrp, qty, packSize);

  PackNouns get nouns => PackNouns.of(category);
}

/// What the search dropdown is showing.
sealed class DropMode {
  const DropMode();
}

class DropClosed extends DropMode {
  const DropClosed();
}

class DropResults extends DropMode {
  const DropResults(this.results);
  final SearchResults results;
}

class DropBatchPicker extends DropMode {
  const DropBatchPicker(this.product, this.options, this.expired);
  final StockRow product;
  final List<BatchOption> options;
  final List<BatchOption> expired;
}

class DropSubstitutes extends DropMode {
  const DropSubstitutes(this.product, this.substitutes);
  final StockRow product;
  final List<StockRow> substitutes;
}

/// Manual discount entry: a whole percentage or a flat rupee amount.
enum DiscountKind { percent, flat }

@freezed
abstract class BillState with _$BillState {
  const factory BillState({
    @Default(<BillLine>[]) List<BillLine> lines,
    @Default('') String query,
    @Default(DropClosed()) DropMode drop,

    /// Highlighted row in the dropdown.
    @Default(0) int highlight,
    @Default('') String customer,
    @Default('') String phone,
    @Default('') String doctor,

    /// The prescriber's reg. no. and address, asked for when the bill has a
    /// Schedule H1 item (SPEC §5.5b); filled from the doctor's last bill.
    @Default('') String doctorRegNo,
    @Default('') String doctorAddress,

    /// Hospital / OPD / IP number from the prescription ('' = none).
    @Default('') String patientNo,

    /// B2B bills (SPEC §4.15): the buyer's GSTIN; '' = B2C.
    @Default('') String buyerGstin,
    /// Chip discount (SPEC §4.6); used unless [discountCustom].
    @Default(0) int discountPct,

    /// Manual discount: the cashier types a whole % or a flat ₹ amount.
    @Default(false) bool discountCustom,
    @Default(DiscountKind.percent) DiscountKind discountKind,

    /// What was typed for the manual discount (whole % or rupees).
    @Default('') String discountInput,
    @Default('Cash') String payment,

    /// Credit bills (SPEC §4.10): rupees typed in "Paid now", and how.
    @Default('') String paidNow,
    @Default('Cash') String paidNowMode,

    /// Key of the line just added/incremented (flash) and a counter so the
    /// same line can flash again.
    String? lastAddedKey,
    @Default(0) int flashToken,
    @Default(false) bool saving,

    /// Bumped to ask the UI to focus the search box / customer field.
    @Default(0) int focusSearchToken,
    @Default(0) int focusCustomerToken,
  }) = _BillState;

  const BillState._();

  /// Packs + loose units on the bill (the sidebar badge).
  int get units => lines.fold(0, (a, l) => a + l.count);
  bool get hasRx => lines.any((l) => l.isRx);

  /// A Schedule H1 item: the prescriber's reg. no. and address go in the
  /// H1 register (SPEC §5.5b).
  bool get hasH1 => lines.any((l) => l.schedule == 'H1');
  bool get isEmpty => lines.isEmpty;
  bool get isCredit => payment == creditMode;

  /// The bill's discount. A blank manual entry is no discount; a value
  /// that doesn't parse (e.g. "7.5" as %) is held back as -1 so validation
  /// rejects it rather than silently giving none.
  BillDiscount get discount {
    if (!discountCustom) return PercentDiscount(discountPct);
    final t = discountInput.trim();
    return switch (discountKind) {
      DiscountKind.percent => PercentDiscount(t.isEmpty ? 0 : (int.tryParse(t) ?? -1)),
      DiscountKind.flat => FlatDiscount(t.isEmpty ? Paise.zero : (Paise.tryParse(t) ?? const Paise(-1))),
    };
  }

  /// Paid now, in paise (0 when blank or not a Credit bill).
  Paise get paidNowPaise => isCredit ? (Paise.tryParse(paidNow) ?? Paise.zero) : Paise.zero;

  int qtyInBill(int batchId) => lines.where((l) => l.batchId == batchId).fold(0, (a, l) => a + l.qty);
}
