import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/inventory/stock_statement_rules.dart';

void main() {
  test('each reason lands in its column and the columns add up', () {
    final f = stockStatementFigures(
      stockNow: 200,
      afterMonth: -10, // 10 sold after the month → closing 210
      month: const [
        MovementSum('receive', 100),
        MovementSum('opening', 20),
        MovementSum('sale', -60),
        MovementSum('cancel', 5),
        MovementSum('return', 4),
        MovementSum('restore', 1),
        MovementSum('supplier_return', -12),
        MovementSum('write_off', -2),
        MovementSum('adjust', -3),
        MovementSum('adjust', 7),
        MovementSum('repack', 90),
      ],
    );
    expect(f.closing, 210);
    expect(
      (f.received, f.issued, f.returned, f.supplierReturned, f.writtenOff, f.adjustedIn, f.repacked),
      (120, 55, 5, 12, 5, 7, 90),
    );
    expect(f.opening, 210 - (120 - 55 + 5 - 12 - 5 + 7 + 90));
    expect(f.computedClosing, f.closing);
    expect(f.isEmpty, isFalse);
  });

  test('no movements: opening = closing = stock', () {
    final f = stockStatementFigures(stockNow: 40, afterMonth: 0, month: const []);
    expect((f.opening, f.closing, f.issued), (40, 40, 0));
    expect(stockStatementFigures(stockNow: 0, afterMonth: 0, month: const []).isEmpty, isTrue);
  });

  test('month bounds are local midnights, December rolls into January', () {
    final (s, e) = monthBoundsMs('2026-12');
    expect(DateTime.fromMillisecondsSinceEpoch(s), DateTime(2026, 12));
    expect(DateTime.fromMillisecondsSinceEpoch(e), DateTime(2027));
  });
}
