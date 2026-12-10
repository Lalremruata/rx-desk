import 'package:drift/drift.dart';

import '../../money/paise.dart';
import '../../purchases/dues_rules.dart';
import '../../sales/bill_rules.dart';
import '../../sales/return_rules.dart';
import '../../utils/expiry.dart';
import '../app_database.dart';
import '../daos/customers_dao.dart';
import '../daos/dues_dao.dart';
import '../daos/purchases_dao.dart';
import '../daos/sales_dao.dart';
import 'catalog_data.dart';

/// How much back-office data [seedOperations] writes.
class OperationsScale {
  const OperationsScale({
    required this.stockists,
    required this.receiptsPerDay,
    required this.maxLinesPerReceipt,
    required this.customers,
    required this.returnEvery,
    required this.cancelEvery,
  });

  /// Stress set: ~40 stockists, ~2k receipts / ~16k receipt lines, ~5k
  /// payments and cheques, 5k customers, ~1 % of bills returned.
  static const stress = OperationsScale(
    stockists: 40,
    receiptsPerDay: 6,
    maxLinesPerReceipt: 14,
    customers: 5000,
    returnEvery: 90,
    cancelEvery: 250,
  );

  final int stockists;
  final int receiptsPerDay;
  final int maxLinesPerReceipt;
  final int customers;

  /// Roughly one bill in [returnEvery] gets a credit note…
  final int returnEvery;

  /// …and one in [cancelEvery] is cancelled.
  final int cancelEvery;
}

class OperationsReport {
  const OperationsReport({
    required this.stockists,
    required this.orderLines,
    required this.receipts,
    required this.receiptLines,
    required this.payments,
    required this.creditNotes,
    required this.cancelled,
    required this.customers,
    required this.closings,
  });

  final int stockists;
  final int orderLines;
  final int receipts;
  final int receiptLines;
  final int payments;
  final int creditNotes;
  final int cancelled;
  final int customers;
  final int closings;

  @override
  String toString() => '$stockists stockists, $orderLines order lines, $receipts receipts ($receiptLines lines), '
      '$payments stockist payments, $creditNotes credit notes, $cancelled cancelled, $customers customers, '
      '$closings cash closings';
}

typedef _Prod = ({int id, String name, String category, int mrp, int gst});

String _ymd(DateTime d) => dateKey(d);

String _expiryAfter(DateTime d, int months) {
  final m0 = d.year * 12 + (d.month - 1) + months;
  return '${m0 ~/ 12}-${(m0 % 12 + 1).toString().padLeft(2, '0')}';
}

String _unitFor(String category) => switch (category) {
      'Tablet' || 'Capsule' => 'Strip',
      'Syrup' => 'Bottle',
      'Injection' => 'Vial',
      'Topical' => 'Tube',
      _ => 'Nos',
    };

/// Back-office history on top of the sales seed, for stress tests (SPEC §10):
/// stockists and their medicine directory, daily orders received against
/// stockist invoices, payments (some by cheque — post-dated, cleared,
/// bounced), credit notes, returns to stockists, customer returns and
/// cancelled bills, a large customer book with dues, and a cash book closed
/// every day. Everything goes through the DAOs, so the books balance.
///
/// Runs over [from] … yesterday, after the sales history is written.
Future<OperationsReport> seedOperations(
  AppDatabase db, {
  required DateTime now,
  required DateTime from,
  OperationsScale scale = OperationsScale.stress,
  void Function(double progress, String stage)? onProgress,
}) async {
  final rnd = Mulberry32(31337);
  final today = DateTime(now.year, now.month, now.day);
  final yesterday = today.subtract(const Duration(days: 1));
  final openTs = from.subtract(const Duration(days: 1));

  final prods = <_Prod>[
    for (final r in await db.customSelect('SELECT id, name, category, mrp_paise, gst_rate FROM products WHERE is_active = 1 ORDER BY id').get())
      (id: r.read<int>('id'), name: r.read<String>('name'), category: r.read<String>('category'), mrp: r.read<int>('mrp_paise'), gst: r.read<int>('gst_rate')),
  ];
  if (prods.isEmpty) throw StateError('Seed the catalogue first');

  // ---- stockists and who supplies what ----
  onProgress?.call(0, 'Stockists');
  final stockists = <(int, String)>[];
  final supplies = <int, List<_Prod>>{};
  await db.transaction(() async {
    for (var i = 0; i < scale.stockists; i++) {
      final w = seedStockistWords[i % seedStockistWords.length];
      final k = seedStockistKinds[(i ~/ seedStockistWords.length + i) % seedStockistKinds.length];
      final name = i < seedStockistWords.length * seedStockistKinds.length ? '$w $k' : '$w $k ${i + 1}';
      final id = await db.purchasesDao.supplierIdFor(name, at: openTs);
      await db.duesDao.updateSupplier(id, creditDays: const [15, 21, 30, 30, 45, 60][rnd.nextInt(6)], phone: '94${(36000000 + i * 104729).toString().padLeft(8, '0')}');
      stockists.add((id, name));
      supplies[id] = [];
    }
    // Each medicine from 1–2 stockists; the directory lists most of them.
    for (final p in prods) {
      final n = rnd.next() < 0.3 ? 2 : 1;
      final picked = <int>{};
      for (var j = 0; j < n; j++) {
        final (sid, sname) = stockists[rnd.nextInt(stockists.length)];
        if (!picked.add(sid)) continue;
        supplies[sid]!.add(p);
        if (rnd.next() < 0.7) {
          await db.sourcesDao.add(
            supplierName: sname,
            productId: p.id,
            mrName: rnd.next() < 0.5 ? seedGivenNames[rnd.nextInt(seedGivenNames.length)] : '',
            at: openTs,
          );
        }
      }
    }
  });

  // ---- daily orders, receipts and payments ----
  var orderLineCount = 0, receiptCount = 0, receiptLineCount = 0, paymentCount = 0;
  final cheques = <(int id, String date)>[];
  final totalDays = yesterday.difference(from).inDays + 1;
  final active = stockists.where((s) => supplies[s.$1]!.isNotEmpty).toList();
  var invSeq = 0;
  // Orders placed in the last week stay open (Pending page).
  final openFrom = today.subtract(const Duration(days: 7));
  for (var d = from, day = 0; !d.isAfter(yesterday); d = DateTime(d.year, d.month, d.day + 1), day++) {
    final date = _ymd(d);
    await db.transaction(() async {
      final receipts = (scale.receiptsPerDay * (0.6 + rnd.next() * 0.8)).round();
      for (var r = 0; r < receipts; r++) {
        final (sid, sname) = active[rnd.nextInt(active.length)];
        final pool = supplies[sid]!;
        final n = 1 + rnd.nextInt(scale.maxLinesPerReceipt);
        final items = <_Prod>{for (var j = 0; j < n; j++) pool[rnd.nextInt(pool.length)]}.toList();
        final qtys = [for (final _ in items) 2 + rnd.nextInt(24)];
        final orderIds = await db.purchasesDao.addOrderLines(
          date,
          [for (final (i, p) in items.indexed) NewOrderLine(productId: p.id, itemName: p.name, qty: qtys[i], unit: _unitFor(p.category))],
          at: d.add(Duration(hours: 9, minutes: rnd.nextInt(60))),
        );
        orderLineCount += orderIds.length;
        if (!d.isBefore(openFrom)) continue;

        final at = d.add(Duration(hours: 12 + rnd.nextInt(6), minutes: rnd.nextInt(60)));
        final lines = <ReceiveLineInput>[];
        for (final (i, p) in items.indexed) {
          final roll = rnd.next();
          if (roll < 0.04) continue; // not supplied this time: stays pending
          final short = roll < 0.12;
          final qty = short ? (qtys[i] ~/ 2).clamp(1, qtys[i]) : qtys[i];
          final free = rnd.next() < 0.15 ? (qty ~/ 10).clamp(1, 5) : 0;
          // PTR ≈ 70 % of MRP before tax; 0–10 % trade discount.
          final rate = (p.mrp * 70 / (100 + p.gst)).round();
          final discBp = const [0, 0, 0, 250, 500, 1000][rnd.nextInt(6)];
          final amount = (rate * qty * (10000 - discBp) / 10000 * (100 + p.gst) / 100).round();
          lines.add(
            ReceiveLineInput(
              orderLineId: orderIds[i],
              productId: p.id,
              batchNo: '${p.name.replaceAll(RegExp('[^A-Za-z]'), '').padRight(3, 'X').substring(0, 3).toUpperCase()}${5000 + day * 20 + r}${i % 10}',
              expiry: _expiryAfter(d, 18 + rnd.nextInt(19)),
              qty: qty,
              unit: _unitFor(p.category),
              stockUnits: qty + free,
              amount: Paise(amount),
              moreExpected: short && rnd.next() < 0.5,
              freeQty: free,
              rate: Paise(rate),
              discBp: discBp,
              gstRate: p.gst,
            ),
          );
        }
        if (lines.isEmpty) continue;
        final sum = lines.fold<int>(0, (a, l) => a + l.amount.value);
        final billTotal = (sum / 100).round() * 100;
        final paidNow = rnd.next() < 0.12;
        await db.purchasesDao.receive(
          ReceiveRequest(
            supplierName: sname,
            invoiceNo: 'SI/${d.year % 100}${d.month.toString().padLeft(2, '0')}/${(++invSeq).toString().padLeft(5, '0')}',
            receivedDate: date,
            lines: lines,
            billTotal: Paise(billTotal),
            paidNow: paidNow ? PaymentInput(amount: Paise(billTotal), mode: 'Cash') : null,
          ),
          at: at,
          now: d,
        );
        receiptCount++;
        receiptLineCount += lines.length;
        if (paidNow) paymentCount++;
      }

      // Each stockist is paid about every 10 days: most of what is due.
      for (final (sid, _) in active) {
        if ((sid + day) % 10 != 0) continue;
        final due = (await db.customSelect(
          "SELECT COALESCE(SUM(open_paise), 0) AS s FROM supplier_ledger WHERE supplier_id = ?1 AND kind = 'bill' "
          "AND status = 'active' AND due_date <= ?2",
          variables: [Variable.withInt(sid), Variable.withString(date)],
        ).getSingle())
            .read<int>('s');
        if (due <= 0) continue;
        final amount = rnd.next() < 0.7 ? due : (due * (0.5 + rnd.next() * 0.4) / 100).round() * 100;
        if (amount <= 0) continue;
        final m = rnd.next();
        final mode = m < 0.3 ? chequeMode : m < 0.65 ? 'NEFT' : m < 0.9 ? 'UPI' : 'Cash';
        final cheque = mode == chequeMode;
        final chequeDate = cheque && rnd.next() < 0.3 ? _ymd(d.add(Duration(days: 5 + rnd.nextInt(20)))) : null;
        final id = await db.duesDao.recordPayment(
          supplierId: sid,
          date: date,
          payment: PaymentInput(
            amount: Paise(amount),
            mode: mode,
            reference: mode == 'NEFT' || mode == 'UPI' ? 'UTR${d.millisecondsSinceEpoch ~/ 1000 % 1000000}$sid' : '',
            chequeNo: cheque ? (100000 + paymentCount).toString() : '',
            chequeDate: chequeDate,
            chequeBank: cheque ? const ['SBI', 'HDFC', 'Axis', 'ICICI'][rnd.nextInt(4)] : '',
          ),
          at: d.add(const Duration(hours: 17)),
        );
        paymentCount++;
        if (cheque) cheques.add((id, chequeDate ?? date));
      }

      // Now and then a rate-difference credit note.
      if (rnd.next() < 0.15) {
        final (sid, _) = active[rnd.nextInt(active.length)];
        await db.duesDao.recordCreditNote(
          supplierId: sid,
          date: date,
          amount: Paise((50 + rnd.nextInt(950)) * 100),
          reference: 'CN-$sid-$day',
          note: 'Rate difference',
          at: d.add(const Duration(hours: 16)),
        );
      }
    });
    if (day % 10 == 0) onProgress?.call(0.75 * day / totalDays, 'Purchases and stockist payments');
  }

  // ---- cheques: older ones cleared, a few bounced, recent ones issued ----
  onProgress?.call(0.75, 'Cheques');
  await db.transaction(() async {
    for (final (id, chequeDate) in cheques) {
      final cd = DateTime.parse(chequeDate);
      if (today.difference(cd).inDays < 6) continue;
      if (rnd.next() < 0.03) {
        await db.duesDao.bounceCheque(id, reason: 'Insufficient funds', at: cd.add(const Duration(days: 3)));
      } else {
        await db.duesDao.markChequeCleared(id, on: _ymd(cd.add(Duration(days: 1 + rnd.nextInt(4)))));
      }
    }
  });

  // ---- returns to stockists: short-dated stock, the last month ----
  onProgress?.call(0.78, 'Returns to stockists');
  final shortDated = await db.customSelect(
    'SELECT b.id AS bid, b.product_id AS pid, b.qty AS qty, CASE WHEN b.mrp_paise > 0 THEN b.mrp_paise ELSE p.mrp_paise END AS mrp '
    'FROM batches b JOIN products p ON p.id = b.product_id WHERE b.qty >= 2 AND b.expiry <= ?1 '
    'ORDER BY b.expiry, b.id LIMIT ?2',
    variables: [Variable.withString(_expiryAfter(today, 2)), Variable.withInt(scale.stockists * 4)],
  ).get();
  final source = {for (final s in active) for (final p in supplies[s.$1]!) p.id: s.$1};
  await db.transaction(() async {
    for (final (i, r) in shortDated.indexed) {
      final sid = source[r.read<int>('pid')] ?? active.first.$1;
      final date = _ymd(today.subtract(Duration(days: 1 + rnd.nextInt(30))));
      final later = i.isEven;
      await db.duesDao.recordReturn(
        supplierId: sid,
        date: date,
        amount: later ? Paise.zero : Paise((r.read<int>('mrp') * r.read<int>('qty') * 0.6 / 100).round() * 100),
        reference: later ? '' : 'CR-$i',
        note: 'Short expiry',
        lines: [ReturnLineInput(productId: r.read<int>('pid'), batchId: r.read<int>('bid'), qty: r.read<int>('qty'), rate: Paise((r.read<int>('mrp') * 0.6).round()))],
        at: DateTime.parse(date).add(const Duration(hours: 15)),
        creditLater: later,
      );
    }
  });

  // ---- customer returns and cancelled bills, in date order ----
  onProgress?.call(0.8, 'Customer returns and cancellations');
  final bills = await db.customSelect(
    "SELECT id, created_at, payment_mode FROM invoices WHERE doc_type = 'invoice' AND status = 'paid' ORDER BY id",
  ).get();
  final events = <(DateTime, int, bool, String)>[];
  for (final b in bills) {
    final id = b.read<int>('id');
    final at = DateTime.fromMillisecondsSinceEpoch(b.read<int>('created_at'), isUtc: true).toLocal();
    // P(return) = 1 / returnEvery, P(cancel) = 1 / cancelEvery.
    final roll = rnd.nextInt(scale.returnEvery * scale.cancelEvery);
    if (roll < scale.cancelEvery) {
      // Returned within a few days.
      final later = at.add(Duration(days: rnd.nextInt(6), hours: 1 + rnd.nextInt(3)));
      if (later.isBefore(now)) events.add((later, id, false, b.read<String>('payment_mode')));
    } else if (roll < scale.cancelEvery + scale.returnEvery) {
      // Cancelled soon after billing.
      events.add((at.add(const Duration(minutes: 20)), id, true, ''));
    }
  }
  events.sort((a, b) => a.$1.compareTo(b.$1));
  var creditNotes = 0, cancelled = 0;
  const returnRules = ReturnRules(windowDays: 0);
  for (var i = 0; i < events.length; i += 200) {
    await db.transaction(() async {
      for (final (at, id, cancel, mode) in events.skip(i).take(200)) {
        if (cancel) {
          await db.salesDao.cancelInvoice(id, at: at, reason: 'Billed by mistake');
          cancelled++;
          continue;
        }
        final ctx = await db.salesDao.returnContext(id);
        if (ctx == null || ctx.items.isEmpty) continue;
        final item = ctx.items[rnd.nextInt(ctx.items.length)];
        await db.salesDao.saveCreditNote(
          SaveCreditNoteRequest(
            invoiceId: id,
            lines: [ReturnLineRequest(itemId: item.id, qty: 1 + rnd.nextInt(item.qty), restock: rnd.next() < 0.9)],
            refundMode: mode == creditMode ? creditMode : 'Cash',
            reason: 'Not needed',
          ),
          rules: returnRules,
          at: at,
        );
        creditNotes++;
      }
    });
  }

  // ---- customer book ----
  onProgress?.call(0.86, 'Customers');
  for (var i = 0; i < scale.customers; i += 500) {
    await db.transaction(() async {
      for (var j = i; j < (i + 500).clamp(0, scale.customers); j++) {
        final name = '${seedInitials[j % seedInitials.length]} ${seedGivenNames[(j ~/ seedInitials.length) % seedGivenNames.length]}'
            '${j >= seedInitials.length * seedGivenNames.length ? ' ${j ~/ (seedInitials.length * seedGivenNames.length) + 1}' : ''}';
        final id = await db.customersDao.addCustomer(
          name: name,
          phone: '7${100000000 + j * 7919}',
          creditLimit: rnd.next() < 0.2 ? (2 + rnd.nextInt(18)) * 100000 : null,
          address: rnd.next() < 0.4 ? 'House ${1 + rnd.nextInt(200)}, Ward ${1 + rnd.nextInt(30)}' : '',
          at: openTs,
        );
        if (rnd.next() < 0.25) {
          final opening = (5 + rnd.nextInt(300)) * 10000;
          await db.customersDao.setOpeningBalance(customerId: id, date: _ymd(from), amount: Paise(opening), at: openTs);
          if (rnd.next() < 0.6) {
            final on = from.add(Duration(days: rnd.nextInt(totalDays)));
            await db.customersDao.recordPayment(
              customerId: id,
              date: _ymd(on),
              payment: CustomerPaymentInput(amount: Paise((opening * (0.3 + rnd.next() * 0.7) / 100).round() * 100), mode: rnd.next() < 0.5 ? 'Cash' : 'UPI'),
              at: on.add(const Duration(hours: 11)),
            );
          }
        }
      }
    });
  }

  // ---- cash book: paid-outs and a closing every day ----
  onProgress?.call(0.9, 'Cash book');
  var closings = 0;
  var opening = 500000; // ₹5,000 float
  const notes = ['Tea and snacks', 'Courier', 'Cleaning', 'Stationery', 'Auto fare', 'Electricity top-up', 'Water cans'];
  for (var i = 0; i < totalDays; i += 30) {
    await db.transaction(() async {
      for (var k = i; k < (i + 30).clamp(0, totalDays); k++) {
        final d = from.add(Duration(days: k));
        final date = _ymd(d);
        for (var p = rnd.nextInt(3); p > 0; p--) {
          await db.cashDao.addPaidOut(
            date: date,
            amount: Paise((20 + rnd.nextInt(480)) * 100),
            note: notes[rnd.nextInt(notes.length)],
            at: d.add(Duration(hours: 10 + rnd.nextInt(9))),
          );
        }
        final expected = (await db.cashDao.figures(date)).expected(Paise(opening)).value;
        // Mostly exact; sometimes a little short or over.
        final diff = rnd.next() < 0.8 ? 0 : (rnd.nextInt(41) - 20) * 100;
        final counted = (expected + diff).clamp(0, 1 << 40);
        final handed = (counted - 500000).clamp(0, counted);
        await db.cashDao.closeDay(
          date: date,
          opening: Paise(opening),
          counted: Paise(counted),
          handedOver: Paise(handed),
          at: d.add(const Duration(hours: 21, minutes: 30)),
        );
        opening = counted - handed;
        closings++;
      }
    });
    onProgress?.call(0.9 + 0.1 * i / totalDays, 'Cash book');
  }

  return OperationsReport(
    stockists: stockists.length,
    orderLines: orderLineCount,
    receipts: receiptCount,
    receiptLines: receiptLineCount,
    payments: paymentCount,
    creditNotes: creditNotes,
    cancelled: cancelled,
    customers: scale.customers,
    closings: closings,
  );
}
