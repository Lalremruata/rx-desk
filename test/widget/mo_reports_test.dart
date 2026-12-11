import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/sales_dao.dart';
import 'package:rx_desk/core/sales/bill_rules.dart';
import 'package:rx_desk/features/settings/application/app_settings.dart';
import 'package:rx_desk/features/staff/application/session.dart';

import '../helpers/pump_app.dart';
import '../helpers/test_db.dart';

Future<void> _run(WidgetTester tester, [int ms = 500]) async {
  for (var t = 0; t <= ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tap(WidgetTester tester, String key, [int ms = 500]) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.pump();
  await tester.tap(find.byKey(ValueKey(key)));
  await _run(tester, ms);
}

/// Paracetamol 200 (added Oct), 8 sold in November; Zinc expired in October.
Future<void> _data(AppDatabase db) async {
  final (p, b) = await addMed(db, qty: 200);
  for (final (q, at) in [(5, DateTime(2026, 11, 2, 10)), (3, DateTime(2026, 11, 5, 10))]) {
    await db.salesDao.saveBill(SaveBillRequest(lines: [BillLineRequest(productId: p, batchId: b, qty: q)]), rules: const BillRules(), at: at);
  }
  await addMed(db, name: 'Zinc Tablet', salt: 'Zinc', batch: 'ZN1', qty: 40, expiry: '2026-10');
}

void main() {
  setUpAll(setUpFormatting);

  testWidgets('stock statement: opening, issued and closing for the month; PDF and Excel buttons', (tester) async {
    await pumpApp(tester, size: const Size(1440, 1000), location: '/register/stock-statement', setUpDb: _data);
    await _run(tester);
    expect(find.text('Monthly stock statement'), findsWidgets);
    expect(find.text('November 2026'), findsOneWidget);
    final row = find.ancestor(of: find.byKey(const ValueKey('srow-1')), matching: find.byType(Row)).first;
    for (final t in ['200', '8', '192']) {
      expect(find.descendant(of: row, matching: find.text(t)), findsOneWidget, reason: t);
    }
    expect(find.byKey(const ValueKey('srow-2')), findsOneWidget); // Zinc: stock, no movement
    expect(find.byKey(const ValueKey('report-pdf')), findsOneWidget);
    expect(find.byKey(const ValueKey('report-excel')), findsOneWidget);

    await _tap(tester, 'month-prev');
    expect(find.text('October 2026'), findsOneWidget);
    final oct = find.ancestor(of: find.byKey(const ValueKey('srow-1')), matching: find.byType(Row)).first;
    expect(find.descendant(of: oct, matching: find.text('200')), findsNWidgets(2)); // received, closing
  });

  testWidgets('expiry list: expired batch with its value; window switch', (tester) async {
    await pumpApp(tester, size: const Size(1440, 1000), location: '/register/expiry', setUpDb: _data);
    await _run(tester);
    expect(find.text('Expiry / near-expiry list'), findsOneWidget);
    expect(find.byKey(const ValueKey('erow-2')), findsOneWidget);
    expect(find.text('Expired'), findsOneWidget);
    expect(find.byKey(const ValueKey('erow-1')), findsNothing); // Aug 2027
    await tester.tap(find.text('6 months'));
    await _run(tester);
    expect(find.byKey(const ValueKey('erow-1')), findsNothing);
  });

  testWidgets('saved reports open the new screens', (tester) async {
    await pumpApp(tester, size: const Size(1440, 1000), location: '/register', setUpDb: _data);
    await _run(tester);
    await _tap(tester, 'saved-stock-statement');
    expect(find.text('Monthly stock statement'), findsWidgets);
    await _tap(tester, 'report-back');
    await _tap(tester, 'saved-expiry');
    expect(find.text('Expiry / near-expiry list'), findsOneWidget);
  });

  for (final loc in ['/register/stock-statement', '/register/expiry']) {
    testWidgets('Cashier can’t open $loc', (tester) async {
      await pumpApp(tester, location: loc, session: const SessionUser(name: 'C', role: StaffRole.cashier), setUpDb: _data);
      await _run(tester);
      expect(find.byKey(const ValueKey('report-pdf')), findsNothing);
    });
  }
}
