import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/money/paise.dart';

import '../helpers/test_db.dart';

/// Existing-customer suggestions on the bill (SPEC §5.2).
void main() {
  late AppDatabase db;
  setUp(() => db = memoryDb());
  tearDown(() => db.close());

  Future<int> add(String name, String phone, {String patientNo = '', String gstin = ''}) =>
      db.customersDao.addCustomer(name: name, phone: phone, patientNo: patientNo, gstin: gstin, at: t0);

  test('by name: starts-with before contains, case-insensitive, with patient no. and dues', () async {
    final mawii = await add('Mawii Ralte', '9862012345', patientNo: 'OPD/2231');
    await add('Lal Mawia', '9436100021');
    await add('Esther', '9800000001');
    await db.customersDao.setOpeningBalance(customerId: mawii, date: '2026-04-01', amount: const Paise(45000), at: t0);

    final rows = await db.customersDao.suggestCustomers('MAWI', byPhone: false);
    expect(rows.map((r) => r.name), ['Mawii Ralte', 'Lal Mawia']);
    expect(rows.first.patientNo, 'OPD/2231');
    expect(rows.first.phone, '9862012345');
    expect(rows.first.dues, 45000);
    expect(rows.last.dues, 0);
  });

  test('by phone: prefix only', () async {
    await add('Mawii Ralte', '9862012345');
    await add('Esther', '9800000001');
    await add('Ruth', '7986200000');

    final rows = await db.customersDao.suggestCustomers('986', byPhone: true);
    expect(rows.map((r) => r.name), ['Mawii Ralte']);
  });

  test('at most the limit; % and _ are matched literally; blank finds nothing', () async {
    for (var i = 0; i < 8; i++) {
      await add('Customer $i', '90000000$i$i');
    }
    await add('Shop 100% Pure', '9111111111');
    await add('A_B Clinic', '9222222222');

    expect(await db.customersDao.suggestCustomers('cust', byPhone: false), hasLength(6));
    expect((await db.customersDao.suggestCustomers('100%', byPhone: false)).map((r) => r.name), ['Shop 100% Pure']);
    expect((await db.customersDao.suggestCustomers('a_b', byPhone: false)).map((r) => r.name), ['A_B Clinic']);
    expect(await db.customersDao.suggestCustomers('   ', byPhone: false), isEmpty);
  });
}
