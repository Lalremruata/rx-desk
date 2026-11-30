@Tags(['perf'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/app_database.dart';
import 'package:rx_desk/core/db/daos/dues_dao.dart';

import '../helpers/test_db.dart';

/// Expiry returns (SPEC §4.8): the return list and returns awaiting credit
/// < 50 ms with 20k batches (3k in the window), 40k bill lines and 200
/// pending returns.
void main() {
  late AppDatabase db;

  setUpAll(() async {
    db = memoryDb();
    final (pid, _) = await addMed(db, qty: 0);
    await db.customStatement('''
      WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 20)
      INSERT INTO suppliers(name, created_at) SELECT 'Stockist ' || i, 0 FROM n''');
    // All batches sit on one medicine: skip its search-index refresh per
    // insert (quadratic here; the return list doesn't use search).
    await db.customStatement('DROP TRIGGER batches_fts_ai');
    // 20k batches; expiries spread over 2026-06 … 2030; every 4th sold out.
    await db.customStatement('''
      WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 20000)
      INSERT INTO batches(product_id, batch_no, expiry, qty, purchase_rate_paise, mrp_paise, created_at)
      SELECT $pid, 'B' || i, strftime('%Y-%m', date('2026-06-01', '+' || (i % 55) || ' months')),
             CASE WHEN i % 4 = 0 THEN 0 ELSE 10 + i % 90 END, 2500, 3090, 0
      FROM n''');
    await db.customStatement('''
      WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 5000)
      INSERT INTO purchase_receipts(supplier_id, invoice_no, received_date, total_paise, created_at)
      SELECT 1 + i % 20, 'INV' || i, date('2025-10-01', '+' || (i / 12) || ' days'), 100000, 0 FROM n''');
    // Two bill lines per batch (bought twice), 40k in all.
    await db.customStatement('''
      INSERT INTO receipt_lines(receipt_id, line_no, product_id, batch_id, item_name, batch_no, expiry, qty, unit, stock_units, amount_paise)
      SELECT 1 + (b.id * 7 + k.k) % 5000, k.k, b.product_id, b.id, 'Item', b.batch_no, b.expiry, 1, 'Box', 10, 25000
      FROM batches b, (SELECT 1 AS k UNION ALL SELECT 2) k WHERE b.batch_no LIKE 'B%' ''');
    // 200 returns awaiting credit, one line each.
    await db.customStatement('''
      WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 200)
      INSERT INTO supplier_ledger(supplier_id, entry_date, kind, amount_paise, open_paise, reference, note, status, est_paise, created_at)
      SELECT 1 + i % 20, date('2026-06-01', '+' || i || ' days'), 'return', 0, 0, '', '', 'pending', 50000, 0 FROM n''');
    await db.customStatement('''
      INSERT INTO return_lines(ledger_id, product_id, batch_id, item_name, batch_no, expiry, qty, rate_paise)
      SELECT l.id, $pid, l.id + 1, 'Item', 'B' || l.id, '2026-09', 20, 2500 FROM supplier_ledger l WHERE l.status = 'pending' ''');
  });
  tearDownAll(() => db.close());

  Future<double> timed(Future<void> Function() f) async {
    await f(); // warm-up
    final sw = Stopwatch()..start();
    await f();
    return sw.elapsedMicroseconds / 1000;
  }

  test('expiry list pages, pending returns and dues with awaiting credit < 50 ms', () async {
    final dues = db.duesDao;
    final now = DateTime(2026, 11, 9);
    final first = await dues.expiryCandidates(now: now, windowMonths: 3);
    expect(first.rows, hasLength(100));
    expect(first.hasMore, isTrue);
    final last = first.rows.last;
    expect((await dues.pendingReturns()).length, 200);
    for (final run in [
      () => dues.expiryCandidates(now: now, windowMonths: 3),
      () => dues.expiryCandidates(now: now, windowMonths: 3, after: ExpiryCursor(last.sortKey, last.expiry, last.batchId)),
      dues.pendingReturns,
      () => dues.duesPage(today: '2026-11-09'),
      () => dues.returnRates([for (var i = 1; i <= 50; i++) i]),
    ]) {
      final ms = await timed(run);
      expect(ms, lessThan(50), reason: '$ms ms');
    }
  });
}
