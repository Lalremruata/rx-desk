import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/seed/catalog_data.dart';
import 'package:rx_desk/core/db/seed/operations_seed.dart';
import 'package:rx_desk/core/db/seed/seed.dart';

import '../helpers/test_db.dart';

void main() {
  test('bulk catalogue: unique barcodes, deterministic', () {
    final now = DateTime(2026, 11, 9);
    final a = bulkProducts(now, 3000), b = bulkProducts(now, 3000);
    expect(a.map((p) => p.barcode).toSet(), hasLength(3000));
    expect([for (final p in a) p.name], [for (final p in b) p.name]);
    for (final p in a) {
      expect(p.mrpPaise, greaterThan(0));
      expect(p.batches.map((x) => x.batchNo).toSet(), hasLength(p.batches.length));
    }
  });

  test('operations seed on the demo set: books stay consistent', () async {
    final db = memoryDb();
    addTearDown(db.close);
    final now = DateTime(2026, 11, 9, 14);
    final sales = await seedDemoData(db, now: now);
    final start = DateTime(2026, 11, 9).subtract(const Duration(days: 343));
    final ops = await seedOperations(
      db,
      now: now,
      from: start,
      scale: const OperationsScale(stockists: 6, receiptsPerDay: 1, maxLinesPerReceipt: 4, customers: 60, returnEvery: 60, cancelEvery: 120),
    );
    // ignore: avoid_print
    print('$sales; $ops');

    expect(ops.receipts, greaterThan(200));
    expect(ops.payments, greaterThan(50));
    expect(ops.creditNotes, greaterThan(50));
    expect(ops.cancelled, greaterThan(20));
    expect(ops.closings, 343);
    expect(await countOf(db, 'customers'), greaterThanOrEqualTo(60));
    expect(await countOf(db, 'product_sources'), greaterThan(500));

    Future<int> one(String sql) async => (await db.customSelect(sql).getSingle()).read<int>('c');
    // Stock = Σ movements, never negative.
    expect(await one('SELECT COUNT(*) AS c FROM batches WHERE qty < 0'), 0);
    expect(
      await one('SELECT COUNT(*) AS c FROM batches b WHERE b.qty <> (SELECT COALESCE(SUM(delta), 0) FROM stock_movements m WHERE m.batch_id = b.id)'),
      0,
    );
    // Daily summary = invoice lines (credit notes included).
    final items = await db.customSelect('SELECT SUM(i.net_paise) AS n FROM invoice_items i JOIN invoices v ON v.id = i.invoice_id '
        "WHERE v.status <> 'cancelled'").getSingle();
    final summ = await db.customSelect('SELECT SUM(net_paise) AS n FROM daily_sales_summary').getSingle();
    expect(summ.read<int>('n'), items.read<int>('n'));
    // Gapless invoice and credit-note numbering per FY.
    final gaps = await db.customSelect(
      'SELECT fy, doc_type, COUNT(*) AS c, MIN(seq) AS lo, MAX(seq) AS hi FROM invoices GROUP BY fy, doc_type',
    ).get();
    for (final g in gaps) {
      final lo = g.read<int>('lo');
      expect(g.read<int>('hi') - lo + 1, g.read<int>('c'), reason: '${g.read<String>('fy')} ${g.read<String>('doc_type')}');
    }
    // Stockist bills: open never negative nor above the bill.
    expect(await one("SELECT COUNT(*) AS c FROM supplier_ledger WHERE kind = 'bill' AND (open_paise < 0 OR open_paise > amount_paise)"), 0);
    // Some cheques in each state.
    final states = {
      for (final r in await db.customSelect('SELECT cheque_status AS s, COUNT(*) AS c FROM supplier_ledger WHERE cheque_status IS NOT NULL GROUP BY 1').get())
        r.read<String>('s'): r.read<int>('c'),
    };
    expect(states['cleared'], greaterThan(0));
  });
}
