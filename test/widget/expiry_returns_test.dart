import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/dues_dao.dart';
import 'package:rx_desk/core/db/daos/purchases_dao.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/widgets/widgets.dart';
import 'package:rx_desk/features/purchases/application/debit_note_printer.dart';

import '../helpers/fake_printer.dart';
import '../helpers/pump_app.dart';
import '../helpers/test_db.dart';

Future<void> _run(WidgetTester tester, [int ms = 600]) async {
  for (var t = 0; t <= ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _type(WidgetTester tester, String key, String text) async {
  await tester.ensureVisible(find.byKey(ValueKey(key)));
  await tester.enterText(find.byKey(ValueKey(key)), text);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tap(f);
  await _run(tester);
}

List<String> _toasts(ProviderContainer c) => [for (final t in c.read(toastsProvider)) t.text];

/// Paracetamol: a near-expiry batch NEAR1 (Dec 2026, 10 strips at ₹50 from
/// Life Drugs Centre, bill ₹500 = ledger 1); Cetirizine: an expired batch
/// with no bill (stockist not known).
Future<int> _seed(AppDatabase db) async {
  final (pid, _) = await addMed(db, qty: 0);
  await addMed(db, name: 'Cetirizine 10 mg Tablet', batch: 'OLD', expiry: '2026-09', qty: 5);
  await db.purchasesDao.receive(
    ReceiveRequest(
      supplierName: 'Life Drugs Centre',
      invoiceNo: 'INV-1',
      receivedDate: '2026-10-01',
      lines: [ReceiveLineInput(productId: pid, batchNo: 'NEAR1', expiry: '2026-12', qty: 1, unit: 'Box', stockUnits: 10, amount: const Paise.rupees(500))],
    ),
    at: t0,
    now: t0,
  );
  return (await (db.select(db.batches)..where((b) => b.batchNo.equals('NEAR1'))).getSingle()).id;
}

void main() {
  setUpAll(setUpFormatting);

  testWidgets('Returns tab: tick → return, credit later → credit received (credit note) → statement', (tester) async {
    late AppDatabase db;
    late int near;
    final c = await pumpApp(
      tester,
      size: const Size(1440, 1000),
      location: '/purchases',
      setUpDb: (d) async {
        db = d;
        near = await _seed(d);
      },
    );
    await _run(tester);
    await tester.tap(find.text('Returns'));
    await _run(tester);
    expect(find.text('Life Drugs Centre'), findsOneWidget);
    expect(find.text('Stockist not known'), findsOneWidget);
    expect(find.text('Expired'), findsOneWidget);
    expect(find.text('1 month'), findsOneWidget);

    await _tap(tester, find.byKey(ValueKey('cand-$near')));
    expect(find.text('1 ticked · ₹500.00'), findsOneWidget);
    await _tap(tester, find.text('Return to Life Drugs Centre…'));
    expect(find.text('Value at purchase rate: ₹500.00'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byKey(const ValueKey('ret-print'))).value, isTrue);
    await _tap(tester, find.byKey(const ValueKey('ret-save')));
    expect(_toasts(c).last, 'Return saved · −10 units · ₹500.00 awaiting credit');
    await tester.runAsync(() async => expect(await qtyOf(db, near), 0));
    // The debit note went to the printer once the dialog closed.
    final printer = c.read(debitNotePrinterProvider) as FakeDebitNotePrinter;
    expect(printer.printed, [2]);

    // Awaiting credit shows its number and can print it again.
    expect(find.text('Awaiting credit'), findsOneWidget);
    expect(find.textContaining('DN/26-27/00001'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('pending-dn-2')));
    expect(printer.printed, [2, 2]);

    // → their credit note for ₹450.
    await _tap(tester, find.byKey(const ValueKey('settle-2')));
    await _type(tester, 'settle-amount', '450');
    expect(find.text('₹50.00 less than the value'), findsOneWidget);
    await _type(tester, 'settle-ref', 'CN9');
    await _tap(tester, find.byKey(const ValueKey('settle-save')));
    expect(_toasts(c).last, 'Return settled · credit note · ₹450.00');
    expect(find.text('Awaiting credit'), findsNothing);

    await tester.tap(find.text('Dues'));
    await _run(tester);
    await _tap(tester, find.byKey(const ValueKey('statement-1')));
    expect(tester.widget<Text>(find.byKey(const ValueKey('stmt-balance'))).data, '₹50.00');
    expect(find.textContaining('Settled: credit note CN9 · ₹450.00 (₹50.00 less)'), findsOneWidget);
  });

  testWidgets('receive: less on this bill settles the return; the bill is entered as printed', (tester) async {
    late AppDatabase db;
    final c = await pumpApp(
      tester,
      size: const Size(1440, 1000),
      location: '/purchases',
      setUpDb: (d) async {
        db = d;
        final near = await _seed(d);
        await d.duesDao.recordReturn(
          supplierId: 1,
          date: '2026-11-05',
          lines: [ReturnLineInput(productId: 1, batchId: near, qty: 4, rate: const Paise.rupees(50))],
          at: t0,
          creditLater: true,
        );
      },
    );
    await _run(tester);
    await _tap(tester, find.byKey(const ValueKey('receive-invoice')));
    await _type(tester, 'recv-supplier', 'Life Drugs Centre');
    await _run(tester, 200);
    expect(find.byKey(const ValueKey('recv-less')), findsOneWidget);
    await _type(tester, 'recv-invoice', 'INV-2');
    await _type(tester, 'recv-add-item', 'para');
    await _run(tester, 300);
    await tester.tap(find.byKey(const ValueKey('pick-1')));
    await _run(tester, 100);
    await _type(tester, 'recv-qty-0', '1');
    await _type(tester, 'recv-batch-0', 'NEAR1');
    await _type(tester, 'recv-amount-0', '1000');
    await _type(tester, 'recv-less-2', '200');
    expect(find.textContaining('₹800.00 will be owed'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('recv-save-invoice')));
    expect(_toasts(c).last, startsWith('Invoice INV-2 saved'));
    expect(_toasts(c).last, contains('₹800.00'));
    await tester.runAsync(() async {
      final d = await db.duesDao.supplierDues(1, today: '2026-11-09');
      expect((d.balance, d.pendingReturns), (const Paise.rupees(1300), 0));
    });
  });

  for (final (name, size) in [('tablet portrait', tabletPortrait), ('1280×800', const Size(1280, 800))]) {
    testWidgets('Returns tab, return and settle dialogs lay out on $name', (tester) async {
      await pumpApp(
        tester,
        size: size,
        location: '/purchases',
        setUpDb: (d) async {
          final near = await _seed(d);
          await d.duesDao.recordReturn(
            supplierId: 1,
            date: '2026-11-05',
            reference: 'EXP/12',
            lines: [ReturnLineInput(productId: 1, batchId: near, qty: 4, rate: const Paise.rupees(50))],
            at: t0,
            creditLater: true,
          );
        },
      );
      await _run(tester);
      await tester.tap(find.text('Returns'));
      await _run(tester);
      expect(find.text('Awaiting credit'), findsOneWidget);
      await _tap(tester, find.byType(Checkbox).last);
      await _tap(tester, find.text('Return…'));
      expect(find.text('Pick the stockist'), findsWidgets);
      await _tap(tester, find.text('Cancel').last);
      await _tap(tester, find.byKey(const ValueKey('settle-2')));
      await _tap(tester, find.text('Less on a bill'));
      expect(find.text('Bill it was taken off'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }
}
