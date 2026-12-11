@Tags(['perf', 'stress'])
@Timeout(Duration(minutes: 30))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/sales_dao.dart';
import 'package:rx_desk/core/db/models.dart';
import 'package:rx_desk/core/db/report_models.dart';
import 'package:rx_desk/core/db/seed/seed.dart';
import 'package:rx_desk/core/inventory/consumption_rules.dart';
import 'package:rx_desk/core/sales/bill_rules.dart';
import 'package:rx_desk/core/utils/expiry.dart';

import '../helpers/test_db.dart';

/// Stress seed (SPEC §10) and every budget on it, in one run. Slow (several
/// minutes), so it is opt-in:
///
///   flutter test test/perf/stress_seed_test.dart --dart-define=STRESS=true
const bool _enabled = bool.fromEnvironment('STRESS');

void main() {
  late AppDatabase db;
  late SeedReport report;
  final now = DateTime(2026, 11, 9, 14);
  const today = '2026-11-09';
  final timings = <String, double>{};

  setUpAll(() async {
    if (!_enabled) return;
    db = memoryDb();
    report = await seedDemoData(db, now: now, size: SeedSize.stress);
    // ignore: avoid_print
    print(report);
  });
  tearDownAll(() async {
    if (!_enabled) return;
    final w = timings.keys.fold<int>(0, (a, k) => k.length > a ? k.length : a);
    // ignore: avoid_print
    print(['', 'Timings (ms, after warm-up):', for (final e in timings.entries) '  ${e.key.padRight(w)}  ${e.value.toStringAsFixed(1)}'].join('\n'));
    await db.close();
  });

  /// Warm-up run, then the timed one; records and checks [budgetMs].
  Future<void> budget(String name, int budgetMs, Future<Object?> Function() f) async {
    await f();
    final sw = Stopwatch()..start();
    await f();
    final ms = sw.elapsedMicroseconds / 1000;
    timings[name] = ms;
    expect(ms, lessThan(budgetMs), reason: '$name took $ms ms (budget $budgetMs)');
  }

  test('stress set is large', () async {
    expect(report.products, greaterThan(9000));
    expect(report.lines, greaterThan(120000));
    final ops = report.operations!;
    expect(ops.receiptLines, greaterThan(10000));
    expect(ops.customers, 5000);
    expect(await countOf(db, 'stock_movements'), greaterThan(150000));
  }, skip: !_enabled);

  test('billing search keystroke < 30 ms', () async {
    for (final q in ['p', 'pa', 'para', 'para 650', 'zen', 'amoxi', 'metf 500', '8904021650153', 'kestrel cet']) {
      await budget('search "$q"', 30, () => db.catalogDao.search(q, now: now));
    }
  }, skip: !_enabled);

  test('save bill < 50 ms', () async {
    final hit = (await db.catalogDao.search('paracetamol 650', now: now)).rows.first;
    final batch = (await db.catalogDao.batchesOf(hit.id)).firstWhere((b) => b.qty > 5 && b.expiry.compareTo('2027-01') > 0);
    await budget(
      'save bill',
      50,
      () => db.salesDao.saveBill(
        SaveBillRequest(lines: [BillLineRequest(productId: hit.id, batchId: batch.id, qty: 1)]),
        rules: const BillRules(),
        at: now,
      ),
    );
  }, skip: !_enabled);

  test('inventory page < 50 ms', () async {
    for (final q in const [
      InventoryQuery(),
      InventoryQuery(view: InventoryView.low, sort: InventorySort.stock),
      InventoryQuery(view: InventoryView.expiring, sort: InventorySort.expiry),
      InventoryQuery(view: InventoryView.dead),
      InventoryQuery(search: 'para', sort: InventorySort.mrp),
      InventoryQuery(page: 150, sort: InventorySort.stock, ascending: false),
      InventoryQuery(page: 150, sort: InventorySort.expiry),
      InventoryQuery(page: 100, sort: InventorySort.mrp),
    ]) {
      await budget('inventory ${q.view.name}/${q.sort.name}${q.search.isEmpty ? '' : ' "${q.search}"'} p${q.page}', 50, () => db.catalogDao.inventoryPage(q, now: now));
    }
    await budget('inventory counts', 50, () => db.catalogDao.inventoryCounts(now: now));
  }, skip: !_enabled);

  test('sales register FY totals + first page < 150 ms', () async {
    const fy = RegisterFilter(from: '2026-04-01', to: today);
    for (final (name, f) in [
      ('lines', fy),
      ('by medicine', fy.copyWith(group: RegisterGroup.medicine, sort: RegisterSort.units)),
      ('by day', fy.copyWith(group: RegisterGroup.day)),
      ('by maker', fy.copyWith(group: RegisterGroup.maker)),
      ('by hsn', fy.copyWith(group: RegisterGroup.hsn)),
      ('by doctor', fy.copyWith(group: RegisterGroup.doctor, sort: RegisterSort.key)),
      ('rx only', fy.copyWith(schedule: ScheduleFilter.rx)),
      ('search', fy.copyWith(search: 'para', payment: 'UPI')),
    ]) {
      await budget('register $name', 150, () async {
        await db.reportsDao.registerTotals(f);
        return f.group == RegisterGroup.none ? db.reportsDao.registerLines(f) : db.reportsDao.registerGroups(f);
      });
    }
  }, skip: !_enabled);

  test('dashboard < 100 ms', () async {
    await budget('dashboard', 100, () async {
      await db.reportsDao.dailyNet('2025-12-01', today);
      await db.reportsDao.categoryNet('2026-11-01', today);
      return db.reportsDao.dayTotals(today);
    });
  }, skip: !_enabled);

  test('purchases, dues, directory and customers pages < 50 ms', () async {
    await budget('purchases pending', 50, db.purchasesDao.openPage);
    await budget('purchases receipts', 50, db.purchasesDao.receiptPage);
    await budget('stockist dues', 50, () => db.duesDao.duesPage(today: today));
    await budget('dues totals', 50, () => db.duesDao.totals(today: today));
    await budget('dues ageing', 50, () => db.duesDao.ageing(today: today));
    await budget('cheques to clear', 50, db.duesDao.chequesToClear);
    await budget('stockist statement', 50, () => db.duesDao.statement(1));
    await budget('directory', 50, db.sourcesDao.page);
    await budget('directory search', 50, () => db.sourcesDao.page(search: 'para'));
    await budget('customer dues', 50, () => db.customersDao.duesPage(today: today));
    await budget('customer dues search', 50, () => db.customersDao.duesPage(today: today, search: 'lalrin'));
    // Reports for the Medical Officer (SPEC §5.5b).
    final month = monthKey(now);
    await budget('stock statement p1', 50, () => db.reportsDao.stockStatementPage(month));
    await budget('stock statement last month', 50, () => db.reportsDao.stockStatementPage(shiftMonth(month, -1)));
    await budget('stock statement search', 50, () => db.reportsDao.stockStatementPage(month, search: 'para'));
    await budget('expiry list', 50, () => db.reportsDao.expiryPage(now: now, months: 3));
  }, skip: !_enabled);
}
