import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/widgets/widgets.dart';
import 'package:rx_desk/features/billing/application/bill_controller.dart';
import 'package:rx_desk/features/settings/application/app_settings.dart';
import 'package:rx_desk/features/shell/presentation/app_shell.dart';

import '../helpers/billing_fixture.dart';
import '../helpers/pump_app.dart';
import '../helpers/test_db.dart';

Future<void> _run(WidgetTester tester, [int ms = 400]) async {
  for (var t = 0; t <= ms; t += 50) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _key(WidgetTester tester, LogicalKeyboardKey k) async {
  await tester.sendKeyEvent(k);
  await _run(tester, 150);
}

Finder get _search => find.byKey(const ValueKey('billing-search'));

void main() {
  setUpAll(setUpFormatting);

  testWidgets('type → ↓ → Enter → batch → Enter → F10 (BUILD_PLAN phase 4)', (tester) async {
    late AppDatabase db;
    final c = await pumpApp(tester, size: const Size(1440, 900), setUpDb: (d) async {
      db = d;
      await billingFixture(d);
    });
    await _run(tester);
    expect(find.text('Bill is empty'), findsOneWidget);

    await tester.enterText(_search, 'para');
    await _run(tester, 300); // debounce 120 ms
    expect(find.textContaining('3 matches'), findsOneWidget);
    expect(find.text('Paracetamol 650 mg Tablet'), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.arrowDown);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Choose batch · Paracetamol 650 mg Tablet'), findsOneWidget);
    expect(find.text('FEFO · sell first'), findsOneWidget);
    expect(find.text('Expired · blocked'), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Choose batch · Paracetamol 650 mg Tablet'), findsNothing);
    expect(find.text('PCM2540'), findsOneWidget); // line added (FEFO)
    expect(find.text('Bill is empty'), findsNothing);
    // Billing badge in the sidebar shows units.
    expect(find.descendant(of: find.byKey(const ValueKey('nav-billing')), matching: find.text('1')), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.f10);
    await _run(tester, 600);
    // Saved → Invoices, toast with the number, bill reset.
    expect(find.descendant(of: find.byType(PageHeader), matching: find.text('Invoices')), findsOneWidget);
    expect(c.read(toastsProvider).map((t) => t.text).first, 'INV/26-27/00001 saved · ₹31.00 · printing 1 copy');
    expect(c.read(billControllerProvider).lines, isEmpty);
    await tester.runAsync(() async {
      expect(await countOf(db, 'invoices'), 1);
      expect(await qtyOf(db, (await db.catalogDao.batchesOf(1)).firstWhere((b) => b.batchNo == 'PCM2540').id), 49);
    });
  });

  testWidgets('Schedule H without a doctor: label turns required and F10 is blocked', (tester) async {
    late AppDatabase db;
    final c = await pumpApp(tester, size: const Size(1440, 900), setUpDb: (d) async {
      db = d;
      await billingFixture(d);
    });
    await _run(tester);
    await tester.enterText(_search, 'amoxi');
    await _run(tester, 300);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Prescribing doctor — required (Schedule H item in bill)'), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.f10);
    await _run(tester, 300);
    expect(c.read(toastsProvider).last.text, 'Schedule H item in bill — enter the prescribing doctor');
    expect(c.read(billControllerProvider).lines, hasLength(1));
    await tester.runAsync(() async => expect(await countOf(db, 'invoices'), 0));

    // F4 → customer field; then fill the doctor and save.
    await _key(tester, LogicalKeyboardKey.f4);
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('bill-doctor')), matching: find.byType(TextField)), 'Dr. K. Lalnunmawii');
    await _run(tester, 100);
    await tester.ensureVisible(find.byKey(const ValueKey('save-bill')));
    await tester.tap(find.byKey(const ValueKey('save-bill')));
    await _run(tester, 600);
    await tester.runAsync(() async => expect(await countOf(db, 'invoices'), 1));
  });

  testWidgets('Schedule H1 item asks for the doctor’s reg. no. and address, filled from the doctor’s last bill', (tester) async {
    late AppDatabase db;
    final c = await pumpApp(tester, size: const Size(1440, 1000), setUpDb: (d) async {
      db = d;
      await billingFixture(d);
      await addMed(d, name: 'Alprazolam 0.5 mg Tablet', salt: 'Alprazolam', batch: 'ALP1', schedule: 'H1', qty: 30);
      await d.customStatement("INSERT INTO doctors(name, reg_no, address) VALUES ('Dr. K. Lalnunmawii', 'MMC-0412', 'Civil Hospital, Aizawl')");
    });
    await _run(tester);
    // No H1 item yet: no extra fields.
    await tester.enterText(_search, 'crocin');
    await _run(tester, 300);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('bill-doctor-reg')), findsNothing);

    await tester.enterText(_search, 'alpraz');
    await _run(tester, 300);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('bill-doctor-reg')), findsOneWidget);
    expect(find.byKey(const ValueKey('bill-doctor-address')), findsOneWidget);

    await tester.runAsync(() async {
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('bill-doctor')), matching: find.byType(TextField)), 'Dr. K. Lalnunmawii');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await _run(tester, 200);
    expect(c.read(billControllerProvider).doctorRegNo, 'MMC-0412');
    expect(c.read(billControllerProvider).doctorAddress, 'Civil Hospital, Aizawl');
    expect(find.text('Civil Hospital, Aizawl'), findsOneWidget);

    await tester.ensureVisible(find.byKey(const ValueKey('save-bill')));
    await tester.tap(find.byKey(const ValueKey('save-bill')));
    await _run(tester, 600);
    await tester.runAsync(() async {
      final inv = (await db.select(db.invoices).get()).single;
      expect((inv.doctorRegNo, inv.doctorAddress), ('MMC-0412', 'Civil Hospital, Aizawl'));
    });
  });

  testWidgets('barcode scan + Enter adds immediately; Esc clears; F8 cycles payment; F2 new bill', (tester) async {
    final c = await pumpApp(tester, size: const Size(1440, 900), setUpDb: billingFixture);
    await _run(tester);
    await tester.enterText(_search, 'crocin');
    await _key(tester, LogicalKeyboardKey.enter); // before debounce
    expect(c.read(billControllerProvider).lines.single.name, 'Crocin Advance');

    await tester.enterText(_search, 'xyz');
    await _run(tester, 300);
    expect(find.textContaining('No medicine matches'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(c.read(billControllerProvider).query, '');

    await _key(tester, LogicalKeyboardKey.f8);
    expect(c.read(billControllerProvider).payment, 'UPI');

    await _key(tester, LogicalKeyboardKey.f2);
    expect(c.read(billControllerProvider).lines, isEmpty);
    expect(find.text('Bill is empty'), findsOneWidget);
  });

  testWidgets('out of stock shows substitutes; qty field clamps to batch stock', (tester) async {
    final c = await pumpApp(tester, size: const Size(1440, 900), setUpDb: billingFixture);
    await _run(tester);
    await tester.enterText(_search, 'ibuprofen');
    await _run(tester, 300);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(find.text('Ibuprofen 400 mg Tablet is out of stock'), findsOneWidget);
    expect(find.text('Brufen 400'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.enter);
    final line = c.read(billControllerProvider).lines.single;
    expect(line.name, 'Brufen 400');

    final qty = find.byKey(ValueKey('qty-${line.key}'));
    await tester.enterText(qty, '50');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await _run(tester, 200);
    expect(c.read(billControllerProvider).lines.single.qty, 12);
  });

  Future<void> addCrocin(WidgetTester tester) async {
    await tester.enterText(_search, 'crocin');
    await _run(tester, 300);
    await _key(tester, LogicalKeyboardKey.enter); // one batch → added directly
    expect(find.text('CRO77'), findsOneWidget);
  }

  Finder discountField() => find.byKey(const ValueKey('discount-input'));

  testWidgets('Custom discount: ₹ amount shows its %, over the cap is flagged, saves', (tester) async {
    final c = await pumpApp(tester, size: const Size(1440, 900), setUpDb: billingFixture);
    await _run(tester);
    await addCrocin(tester); // ₹25.00
    await tester.tap(find.text('Custom'));
    await _run(tester, 200);
    expect(discountField(), findsOneWidget);
    expect(find.text('Whole number, up to 15%'), findsOneWidget);

    await tester.tap(find.text('₹'));
    await _run(tester, 200);
    await tester.enterText(discountField(), '4');
    await _run(tester, 200);
    expect(find.text('Discount can be at most 15% of the MRP (₹3.75)'), findsOneWidget);

    await tester.enterText(discountField(), '3');
    await _run(tester, 200);
    expect(find.text('= 12.0% of the MRP · max ₹3.75'), findsOneWidget);
    expect(find.text('− ₹3.00'), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.f10);
    await _run(tester, 600);
    expect(c.read(toastsProvider).map((t) => t.text).first, startsWith('INV/26-27/00001 saved · ₹22.00'));
  });

  testWidgets('patient no.: typed, saved on the bill and the customer; offered next time', (tester) async {
    late AppDatabase db;
    await pumpApp(tester, size: const Size(1440, 900), setUpDb: (d) async {
      db = d;
      await billingFixture(d);
    });
    await _run(tester);
    await addCrocin(tester);
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('bill-phone')), matching: find.byType(TextField)), '9800000001');
    await tester.enterText(find.byKey(const ValueKey('bill-patient-no-field')), 'OPD-24518');
    await _run(tester, 200);
    await _key(tester, LogicalKeyboardKey.f10);
    await _run(tester, 600);
    await tester.runAsync(() async {
      expect((await db.select(db.invoices).getSingle()).patientNo, 'OPD-24518');
      expect((await db.select(db.customers).getSingle()).patientNo, 'OPD-24518');
    });

    // Next bill for the same phone: offered, not filled in.
    await tester.tap(find.byKey(const ValueKey('nav-billing')));
    await _run(tester);
    await tester.enterText(find.descendant(of: find.byKey(const ValueKey('bill-phone')), matching: find.byType(TextField)), '9800000001');
    await _run(tester);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await _run(tester, 200);
    expect(find.text('Use OPD-24518'), findsOneWidget);
    await tester.ensureVisible(find.text('Use OPD-24518'));
    await tester.tap(find.text('Use OPD-24518'));
    await _run(tester, 200);
    expect(find.text('Use OPD-24518'), findsNothing);
    expect(find.text('OPD-24518'), findsOneWidget);
  });

  testWidgets('existing customer: typed name lists them; Enter fills name, phone and patient no.', (tester) async {
    final c = await pumpApp(tester, size: const Size(1440, 900), setUpDb: (d) async {
      await billingFixture(d);
      await d.customersDao.addCustomer(name: 'Mawii Ralte', phone: '9862012345', patientNo: 'OPD/2231', at: t0);
      await d.customersDao.addCustomer(name: 'Lal Mawia', phone: '9436100021', at: t0);
    });
    await _run(tester);
    final name = find.descendant(of: find.byKey(const ValueKey('bill-customer')), matching: find.byType(TextField));
    final list = find.byKey(const ValueKey('customer-suggestions'));

    // Esc closes the list and leaves the text.
    await tester.enterText(name, 'mawi');
    await _run(tester, 200);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await _run(tester, 200);
    expect(list, findsOneWidget);
    expect(find.text('Patient no. OPD/2231'), findsOneWidget);
    await _key(tester, LogicalKeyboardKey.escape);
    expect(list, findsNothing);
    expect(c.read(billControllerProvider).customer, 'mawi');

    // Typing again reopens it; Enter picks the first (starts-with) match.
    await tester.enterText(name, 'mawii');
    await _run(tester, 200);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await _run(tester, 200);
    expect(list, findsOneWidget);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(list, findsNothing);
    final bill = c.read(billControllerProvider);
    expect((bill.customer, bill.phone, bill.patientNo), ('Mawii Ralte', '9862012345', 'OPD/2231'));
    // On to the doctor.
    final doctor = tester.widget<TextField>(find.descendant(of: find.byKey(const ValueKey('bill-doctor')), matching: find.byType(TextField)));
    expect(doctor.focusNode?.hasFocus, isTrue);
  });

  testWidgets('3% chip: one tap, saves with the discount', (tester) async {
    final c = await pumpApp(tester, size: const Size(1440, 900), setUpDb: billingFixture);
    await _run(tester);
    await addCrocin(tester); // ₹25.00
    await tester.tap(find.text('3%'));
    await _run(tester, 200);
    expect(find.text('− ₹0.75'), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.f10);
    await _run(tester, 600);
    expect(c.read(toastsProvider).map((t) => t.text).first, startsWith('INV/26-27/00001 saved · ₹24.00'));
  });

  for (final (name, size) in [('tablet portrait', tabletPortrait), ('1280×800', const Size(1280, 800))]) {
    testWidgets('all six discount chips (max 20%) lay out on $name without overflow', (tester) async {
      await pumpApp(tester, size: size, settings: const AppSettings(autoBackup: false, maxDiscountPct: 20), setUpDb: billingFixture);
      await _run(tester);
      await addCrocin(tester);
      for (final d in [0, 3, 5, 10, 15, 20]) {
        expect(find.text('$d%'), findsOneWidget);
      }
      await tester.ensureVisible(find.text('20%'));
      await tester.tap(find.text('20%'));
      await _run(tester, 200);
      expect(find.text('− ₹5.00'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Custom discount lays out on $name without overflow', (tester) async {
      await pumpApp(tester, size: size, setUpDb: billingFixture);
      await _run(tester);
      await addCrocin(tester);
      await tester.ensureVisible(find.text('Custom'));
      await tester.tap(find.text('Custom'));
      await _run(tester, 200);
      await tester.ensureVisible(find.text('₹'));
      await tester.tap(find.text('₹'));
      await _run(tester, 200);
      expect(discountField(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('billing lays out on tablet portrait without overflow', (tester) async {
    await pumpApp(tester, size: tabletPortrait, setUpDb: billingFixture);
    await _run(tester);
    expect(tester.takeException(), isNull);
  });

  testWidgets('F6 holds the bill; Held bills lists it; Recall puts it back', (tester) async {
    await pumpApp(tester, size: const Size(1440, 900), setUpDb: billingFixture);
    await _run(tester);
    await tester.enterText(_search, 'crocin');
    await _run(tester, 300);
    await _key(tester, LogicalKeyboardKey.enter);
    expect(find.text('CRO77'), findsOneWidget);
    expect(find.byKey(const ValueKey('hold-bill')), findsOneWidget);

    await _key(tester, LogicalKeyboardKey.f6);
    await _run(tester, 300);
    expect(find.text('Bill is empty'), findsOneWidget);
    expect(find.text('Held bills (1)'), findsOneWidget);

    // F6 on an empty bill opens the list.
    await _key(tester, LogicalKeyboardKey.f6);
    await _run(tester);
    expect(find.text('Walk-in · Crocin Advance'), findsOneWidget);
    await tester.tap(find.text('Recall'));
    await _run(tester, 600);
    expect(find.text('CRO77'), findsOneWidget);
    expect(find.byKey(const ValueKey('held-bills')), findsNothing);
  });
}
