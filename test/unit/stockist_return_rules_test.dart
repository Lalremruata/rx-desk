import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/purchases/purchase_rules.dart';
import 'package:rx_desk/core/purchases/stockist_return_rules.dart';

void main() {
  test('returnRate: latest bill line first, then the batch rate, else unknown', () {
    expect(returnRate(lineAmount: const Paise(10000), lineStockUnits: 30, batchRatePaise: 999), const Paise(333)); // 333.3 → 333
    expect(returnRate(lineAmount: const Paise(10001), lineStockUnits: 2), const Paise(5001)); // 5000.5 rounds half-up
    expect(returnRate(lineAmount: Paise.zero, lineStockUnits: 10, batchRatePaise: 450), const Paise(450));
    expect(returnRate(batchRatePaise: 0), isNull);
    expect(returnRate(), isNull);
  });

  test('returnValue sums qty × rate; unknown rates count 0', () {
    expect(returnValue([(4, const Paise(5000)), (3, null), (2, const Paise(125))]), const Paise(20250));
    expect(returnValue(const []), Paise.zero);
  });

  test('shortBy: only when credited less than the value', () {
    expect(shortBy(const Paise(20000), const Paise(18000)), const Paise(2000));
    expect(shortBy(const Paise(20000), const Paise(25000)), Paise.zero);
  });

  test('SettleMode codes round-trip', () {
    for (final m in SettleMode.values) {
      expect(SettleMode.parse(m.code), m);
    }
    expect(SettleMode.parse(null), isNull);
  });

  test('the expiry window used for the return list', () {
    final now = DateTime(2026, 11, 9);
    expect(receiveExpiryCheck('2026-10', now, 3), ExpiryCheck.expired);
    expect(receiveExpiryCheck('2026-11', now, 3), ExpiryCheck.near); // this month
    expect(receiveExpiryCheck('2027-02', now, 3), ExpiryCheck.near); // window month
    expect(receiveExpiryCheck('2027-03', now, 3), ExpiryCheck.ok);
  });
}
