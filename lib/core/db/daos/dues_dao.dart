import 'package:drift/drift.dart';

import '../../fy/fy.dart';
import '../../money/paise.dart';
import '../../purchases/dues_rules.dart';
import '../../purchases/purchase_rules.dart';
import '../../purchases/stockist_return_rules.dart';
import '../../sales/credit_rules.dart' show AgingBucket;
import '../../utils/expiry.dart';
import '../app_database.dart';
import '../doc_numbers.dart';

part 'dues_dao.g.dart';

// ---------------------------------------------------------------------------
// Inputs and rows (SPEC §4.8).

class PaymentInput {
  const PaymentInput({
    required this.amount,
    required this.mode,
    this.reference = '',
    this.note = '',
    this.chequeNo = '',
    this.chequeDate,
    this.chequeBank = '',
  });
  final Paise amount;
  final String mode;
  final String reference;
  final String note;

  /// Cheque payments (SPEC §4.8): the cheque no. ([reference] when blank),
  /// the date written on it (the payment date when null; later =
  /// post-dated) and the bank.
  final String chequeNo;
  final String? chequeDate;
  final String chequeBank;
}

/// Owed on bills, by bill age (SPEC §4.8): amount and bill count per bucket.
class DuesAgeing {
  const DuesAgeing(this.buckets);
  final Map<AgingBucket, (Paise, int)> buckets;

  Paise amount(AgingBucket b) => buckets[b]?.$1 ?? Paise.zero;
  int count(AgingBucket b) => buckets[b]?.$2 ?? 0;
  Paise get total => buckets.values.fold(Paise.zero, (s, x) => s + x.$1);
}

/// A bill falling due soon.
class DueSoonBill {
  const DueSoonBill({
    required this.ledgerId,
    required this.supplierId,
    required this.supplierName,
    required this.kind,
    required this.reference,
    required this.date,
    required this.dueDate,
    required this.outstanding,
  });

  final int ledgerId;
  final int supplierId;
  final String supplierName;
  final LedgerKind kind;
  final String reference;
  final String date;
  final String dueDate;
  final Paise outstanding;
}

/// Our side of a stockist statement as of their statement date (SPEC §4.8).
class ReconcileSummary {
  const ReconcileSummary({required this.balance, required this.untickedCount, required this.untickedNet});

  /// Our balance on that date (active entries dated on or before it).
  final Paise balance;

  /// Active entries up to that date not yet ticked against a statement,
  /// and their net (debits − credits).
  final int untickedCount;
  final Paise untickedNet;

  /// Ours − theirs.
  Paise difference(Paise theirs) => balance - theirs;

  /// The part of the difference the unticked entries don't explain: entries
  /// they have that we don't, or amounts that differ. Zero = reconciled.
  Paise unexplained(Paise theirs) => difference(theirs) - untickedNet;
}

/// A cheque given to a stockist, in the "cheques to clear" list.
class IssuedCheque {
  const IssuedCheque({
    required this.ledgerId,
    required this.supplierId,
    required this.supplierName,
    required this.chequeNo,
    required this.chequeDate,
    required this.bank,
    required this.amount,
    required this.givenOn,
  });

  final int ledgerId;
  final int supplierId;
  final String supplierName;
  final String chequeNo;

  /// Date written on the cheque.
  final String chequeDate;
  final String bank;
  final Paise amount;

  /// Payment date (when it was handed over).
  final String givenOn;

  /// Dated after [today]: can't be presented yet.
  bool postDated(String today) => chequeDate.compareTo(today) > 0;
}

class ChequePage {
  const ChequePage({required this.rows, required this.hasMore, required this.total, required this.count});
  final List<IssuedCheque> rows;
  final bool hasMore;

  /// All issued cheques (not just this page).
  final Paise total;
  final int count;
}

/// Keyset cursor for the cheques list: (cheque date, id).
class ChequeCursor {
  const ChequeCursor(this.chequeDate, this.id);
  final String chequeDate;
  final int id;
}

class ReturnLineInput {
  const ReturnLineInput({required this.productId, required this.batchId, required this.qty, this.rate});
  final int productId;
  final int batchId;
  final int qty;

  /// Value per sale unit (purchase rate, editable); null = not known.
  final Paise? rate;
}

/// One line on a debit note.
class DebitNoteLine {
  const DebitNoteLine({
    required this.itemName,
    required this.batchNo,
    required this.expiry,
    required this.qty,
    required this.packSize,
    required this.category,
    this.rate,
  });

  final String itemName;
  final String batchNo;
  final String expiry;

  /// Sale units (tablets / strips).
  final int qty;
  final int packSize;
  final String category;

  /// Value per sale unit; null = not known.
  final Paise? rate;

  Paise? get value => rate == null ? null : Paise(rate!.value * qty);
}

/// A return to a stockist as a debit note (SPEC §4.8): what went back and
/// where the credit stands.
class DebitNoteData {
  const DebitNoteData({
    required this.ledgerId,
    required this.docNo,
    required this.date,
    required this.supplierName,
    required this.supplierPhone,
    required this.supplierGstin,
    required this.status,
    required this.amount,
    required this.reference,
    required this.note,
    required this.lines,
    this.settleMode,
    this.settledOn,
    this.creditNoteRef = '',
  });

  final int ledgerId;
  final String docNo;
  final String date;
  final String supplierName;
  final String supplierPhone;
  final String supplierGstin;

  /// 'active' (credited when made) | 'pending' | 'settled'.
  final String status;

  /// What was credited (active / settled); 0 while pending.
  final Paise amount;

  /// Their credit note no. (credited when made) or our reference.
  final String reference;
  final String note;
  final List<DebitNoteLine> lines;
  final String? settleMode;
  final String? settledOn;

  /// Their credit note no. when settled by a credit note.
  final String creditNoteRef;

  /// Σ line values (lines without a rate count 0).
  Paise get value => Paise(lines.fold(0, (s, l) => s + (l.value?.value ?? 0)));
}

/// A return whose credit hasn't come yet (SPEC §4.8).
class PendingReturn {
  const PendingReturn({
    required this.ledgerId,
    required this.supplierId,
    required this.supplierName,
    required this.date,
    required this.reference,
    required this.note,
    required this.value,
    required this.lines,
    required this.units,
    this.docNo = '',
  });

  final int ledgerId;
  final int supplierId;
  final String supplierName;
  final String date;
  final String reference;
  final String note;

  /// Our debit note number.
  final String docNo;

  /// At purchase rate, as valued when returned.
  final Paise value;
  final int lines;
  final int units;

  int ageDays(String today) => parseDateKey(today).difference(parseDateKey(date)).inDays;
}

/// An in-stock batch that is expired or inside the expiry window, with the
/// stockist of its latest bill (null = not known) and its value.
class ExpiryCandidate {
  const ExpiryCandidate({
    required this.batchId,
    required this.productId,
    required this.productName,
    required this.batchNo,
    required this.expiry,
    required this.qty,
    required this.packSize,
    required this.category,
    required this.rate,
    required this.supplierId,
    required this.supplierName,
    required this.sortKey,
  });

  final int batchId;
  final int productId;
  final String productName;
  final String batchNo;
  final String expiry;

  /// Sale units.
  final int qty;
  final int packSize;
  final String category;

  /// Per sale unit; null = not known.
  final Paise? rate;
  final int? supplierId;
  final String? supplierName;

  /// Keyset: stockist (unknown last), then expiry, then batch id.
  final String sortKey;

  Paise get value => returnValue([(qty, rate)]);
}

class ExpiryCursor {
  const ExpiryCursor(this.sortKey, this.expiry, this.batchId);
  final String sortKey;
  final String expiry;
  final int batchId;
}

class ExpiryPage {
  const ExpiryPage({required this.rows, required this.hasMore});
  final List<ExpiryCandidate> rows;
  final bool hasMore;
}

/// A stockist's position.
class SupplierDues {
  const SupplierDues({
    required this.supplierId,
    required this.name,
    required this.creditDays,
    required this.phone,
    required this.gstin,
    required this.outstanding,
    required this.overdue,
    required this.advance,
    required this.openBills,
    required this.oldestDue,
    required this.hasOpening,
    this.awaitingCredit = Paise.zero,
    this.pendingReturns = 0,
    this.oldestBill,
  });

  /// Bill date of the oldest debit still owed (ageing badge).
  final String? oldestBill;

  /// Returns sent back, credit not come yet: Σ their value (not in the
  /// balance).
  final Paise awaitingCredit;
  final int pendingReturns;

  final int supplierId;
  final String name;
  final int creditDays;
  final String phone;
  final String gstin;

  /// Σ outstanding on debits.
  final Paise outstanding;

  /// Part of [outstanding] past its due date.
  final Paise overdue;

  /// Credit not yet applied to any bill.
  final Paise advance;
  final int openBills;
  final String? oldestDue;
  final bool hasOpening;

  /// Net: what the store owes (negative = advance with the stockist).
  Paise get balance => outstanding - advance;
}

class DuesPage {
  const DuesPage({required this.rows, required this.total, required this.ms});
  final List<SupplierDues> rows;
  final int total;
  final double ms;
}

class DuesTotals {
  const DuesTotals({this.owed = Paise.zero, this.overdue = Paise.zero, this.stockists = 0, this.overdueStockists = 0});

  /// Σ positive balances.
  final Paise owed;
  final Paise overdue;

  /// Stockists with a positive balance.
  final int stockists;
  final int overdueStockists;
}

/// A debit (bill or opening balance) with what's still owed on it.
class OpenBill {
  const OpenBill({
    required this.ledgerId,
    required this.kind,
    required this.date,
    required this.reference,
    required this.amount,
    required this.outstanding,
    required this.dueDate,
  });

  final int ledgerId;
  final LedgerKind kind;
  final String date;
  final String reference;
  final Paise amount;
  final Paise outstanding;
  final String dueDate;

  BillStatus get status => billStatus(amount: amount.value, outstanding: outstanding.value);
  bool overdueOn(String today) => isOverdue(dueDate: dueDate, outstanding: outstanding.value, today: today);
}

class StatementRow {
  const StatementRow({
    required this.id,
    required this.date,
    required this.kind,
    required this.reference,
    required this.mode,
    required this.note,
    required this.amount,
    required this.active,
    required this.voidReason,
    required this.balance,
    required this.dueDate,
    this.status = 'active',
    this.estimate,
    this.settleMode,
    this.settledOn,
    this.settledBy = '',
    this.docNo = '',
    this.chequeNo = '',
    this.chequeDate,
    this.chequeBank = '',
    this.chequeStatus,
    this.reconciledOn,
  });

  /// Statement date this entry was ticked against (reconciliation).
  final String? reconciledOn;

  /// Returns: our debit note number ('' before v20 backfill — never in practice).
  final String docNo;

  /// Cheque payments (v20): no., date on the cheque, bank, [ChequeStatus].
  final String chequeNo;
  final String? chequeDate;
  final String chequeBank;
  final String? chequeStatus;

  /// "Cheque 004512 · 12 Jan 2027 · HDFC · Issued"; '' for other rows.
  String get chequeText => chequeStatus == null
      ? ''
      : [
          'Cheque $chequeNo',
          if (chequeDate != null) dayLabel(chequeDate!),
          if (chequeBank.isNotEmpty) chequeBank,
          ChequeStatus.label(chequeStatus),
        ].join(' · ');

  /// 'active' | 'void' | 'pending' | 'settled' (returns).
  final String status;

  /// Credit-later returns: value at purchase rate.
  final Paise? estimate;
  final SettleMode? settleMode;
  final String? settledOn;

  /// The credit note no. or the bill's invoice no. that settled a return.
  final String settledBy;

  bool get pending => status == ReturnStatus.pending;
  bool get settled => status == ReturnStatus.settled;

  /// Type column text.
  String get typeLabel => switch (status) {
        ReturnStatus.pending => 'Return · awaiting credit',
        ReturnStatus.settled => 'Return · ${settleMode?.short ?? 'settled'}${settledBy.isEmpty ? '' : ' $settledBy'}',
        _ => kind.label,
      };

  final int id;
  final String date;
  final LedgerKind kind;
  final String reference;
  final String? mode;
  final String note;
  final Paise amount;
  final bool active;
  final String? voidReason;

  /// Running balance after this row (void rows don't move it).
  final Paise balance;
  final String? dueDate;

  Paise get debit => kind.debit && active ? amount : Paise.zero;
  Paise get credit => !kind.debit && active ? amount : Paise.zero;
}

class StatementCursor {
  const StatementCursor(this.date, this.id);
  final String date;
  final int id;
}

class StatementPage {
  const StatementPage({required this.rows, required this.hasMore});
  final List<StatementRow> rows;
  final bool hasMore;
}

// ---------------------------------------------------------------------------

/// Stockist ledger: bills, payments, credit notes, returns, allocations.
@DriftAccessor(tables: [Suppliers, PurchaseReceipts, SupplierLedger, LedgerAllocations, ReturnLines, Products, Batches])
class DuesDao extends DatabaseAccessor<AppDatabase> with _$DuesDaoMixin {
  DuesDao(super.attachedDatabase);

  Set<ResultSetImplementation<dynamic, dynamic>> get _reads => {suppliers, supplierLedger, ledgerAllocations, purchaseReceipts};

  static int _ts(DateTime at) => at.toUtc().millisecondsSinceEpoch;

  static void _checkDate(String d) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(d)) throw const PurchaseException('Pick the date');
  }

  Future<Supplier> _supplier(int id) async {
    final s = await (select(suppliers)..where((x) => x.id.equals(id))).getSingleOrNull();
    if (s == null) throw const PurchaseException('Stockist not found');
    return s;
  }

  Future<int> _insert({
    required int supplierId,
    required String date,
    required LedgerKind kind,
    required Paise amount,
    int? receiptId,
    String? dueDate,
    String? mode,
    String reference = '',
    String note = '',
    required DateTime at,
    int? staffId,
  }) {
    if (amount.value <= 0) throw const PurchaseException('Enter an amount above zero');
    _checkDate(date);
    return into(supplierLedger).insert(
      SupplierLedgerCompanion.insert(
        supplierId: supplierId,
        entryDate: date,
        kind: kind.code,
        amountPaise: amount.value,
        openPaise: Value(amount.value),
        receiptId: Value(receiptId),
        dueDate: Value(dueDate),
        mode: Value(mode),
        reference: Value(reference.trim()),
        note: Value(note.trim()),
        staffId: Value(staffId),
        createdAt: _ts(at),
      ),
    );
  }

  // -------------------------------------------------------------------------
  // Allocation state

  Future<List<OpenDebit>> _openDebits(int supplierId) async {
    final rows = await customSelect(
      '''
      SELECT id, COALESCE(due_date, entry_date) AS due, open_paise FROM supplier_ledger
      WHERE supplier_id = ?1 AND status = 'active' AND open_paise > 0 AND kind IN ('opening', 'bill')
      ''',
      variables: [Variable.withInt(supplierId)],
      readsFrom: _reads,
    ).get();
    return [for (final r in rows) OpenDebit(id: r.read<int>('id'), dueDate: r.read<String>('due'), outstanding: r.read<int>('open_paise'))];
  }

  Future<List<OpenCredit>> _openCredits(int supplierId) async {
    final rows = await customSelect(
      '''
      SELECT id, open_paise FROM supplier_ledger
      WHERE supplier_id = ?1 AND status = 'active' AND open_paise > 0 AND kind IN ('payment', 'credit_note', 'return')
      ORDER BY entry_date, id
      ''',
      variables: [Variable.withInt(supplierId)],
      readsFrom: _reads,
    ).get();
    return [for (final r in rows) OpenCredit(id: r.read<int>('id'), unallocated: r.read<int>('open_paise'))];
  }

  Future<void> _addOpen(int ledgerId, int delta) =>
      customUpdate('UPDATE supplier_ledger SET open_paise = open_paise + ?1 WHERE id = ?2',
          variables: [Variable.withInt(delta), Variable.withInt(ledgerId)], updates: {supplierLedger});

  Future<void> _write(List<Allocation> allocations) async {
    for (final a in allocations) {
      await into(ledgerAllocations).insert(
        LedgerAllocationsCompanion.insert(creditId: a.creditId, debitId: a.debitId, amountPaise: a.amount),
      );
      await _addOpen(a.creditId, -a.amount);
      await _addOpen(a.debitId, -a.amount);
    }
  }

  /// Applies all unallocated credit to open debits, oldest first.
  Future<void> _settle(int supplierId) async =>
      _write(settle(await _openCredits(supplierId), await _openDebits(supplierId)));

  // -------------------------------------------------------------------------
  // Writes — each one transaction (savepoint when nested).

  /// The debit for a received stockist invoice; existing advance is applied.
  /// Returns null when nothing is owed (bill total 0).
  Future<int?> addBill({
    required int supplierId,
    required int receiptId,
    required String date,
    required Paise amount,
    required String dueDate,
    required String invoiceNo,
    required DateTime at,
    int? staffId,
  }) {
    return transaction(() async {
      if (amount.value == 0) return null;
      final id = await _insert(
        supplierId: supplierId,
        date: date,
        kind: LedgerKind.bill,
        amount: amount,
        receiptId: receiptId,
        dueDate: dueDate,
        reference: invoiceNo,
        at: at,
        staffId: staffId,
      );
      await _settle(supplierId);
      return id;
    });
  }

  /// A payment to a stockist, applied oldest due first — or only to
  /// [pickedDebitIds]; the rest stays on account.
  Future<int> recordPayment({
    required int supplierId,
    required String date,
    required PaymentInput payment,
    Set<int>? pickedDebitIds,
    required DateTime at,
    int? staffId,
  }) {
    return transaction(() async {
      await _supplier(supplierId);
      if (!paymentModes.contains(payment.mode)) throw const PurchaseException('Pick how it was paid');
      final cheque = payment.mode == chequeMode;
      final chequeNo = (payment.chequeNo.trim().isEmpty ? payment.reference : payment.chequeNo).trim();
      final chequeDate = payment.chequeDate ?? date;
      if (cheque) {
        if (chequeNo.isEmpty) throw const PurchaseException('Enter the cheque no.');
        _checkDate(chequeDate);
      }
      final id = await _insert(
        supplierId: supplierId,
        date: date,
        kind: LedgerKind.payment,
        amount: payment.amount,
        mode: payment.mode,
        reference: payment.reference.trim().isEmpty && cheque ? chequeNo : payment.reference,
        note: payment.note,
        at: at,
        staffId: staffId,
      );
      if (cheque) {
        // Paid when handed over (SPEC §4.8): it counts and is applied now; the
        // status only tracks the bank.
        await (update(supplierLedger)..where((l) => l.id.equals(id))).write(
          SupplierLedgerCompanion(
            chequeNo: Value(chequeNo),
            chequeDate: Value(chequeDate),
            chequeBank: Value(payment.chequeBank.trim().isEmpty ? null : payment.chequeBank.trim()),
            chequeStatus: const Value(ChequeStatus.issued),
          ),
        );
      }
      final debits = await _openDebits(supplierId);
      if (pickedDebitIds != null && pickedDebitIds.any((d) => !debits.any((x) => x.id == d))) {
        throw const PurchaseException('A picked bill is already paid or isn’t this stockist’s');
      }
      final (allocs, _) = allocate(id, payment.amount.value, debits, picked: pickedDebitIds);
      await _write(allocs);
      return id;
    });
  }

  /// A credit note with no stock movement (rate difference, discount…).
  Future<int> recordCreditNote({
    required int supplierId,
    required String date,
    required Paise amount,
    required String reference,
    String note = '',
    required DateTime at,
    int? staffId,
  }) {
    return transaction(() async {
      await _supplier(supplierId);
      final id = await _insert(
        supplierId: supplierId,
        date: date,
        kind: LedgerKind.creditNote,
        amount: amount,
        reference: reference,
        note: note,
        at: at,
        staffId: staffId,
      );
      await _settle(supplierId);
      return id;
    });
  }

  /// Stock sent back to the stockist: batch qty decreases ('supplier_return'
  /// movements). With their credit note ([creditLater] false) the credit is
  /// applied now; with [creditLater] the return waits ('pending', valued at
  /// the line rates, not in the balance) until [settleReturn].
  Future<int> recordReturn({
    required int supplierId,
    required String date,
    Paise amount = Paise.zero,
    String reference = '',
    String note = '',
    required List<ReturnLineInput> lines,
    required DateTime at,
    int? staffId,
    bool creditLater = false,
    InvoiceNumberFormat debitNotes = defaultDebitNoteFormat,
  }) {
    return transaction(() async {
      await _supplier(supplierId);
      if (lines.isEmpty) throw const PurchaseException('Add the medicines being returned');
      final seen = <int>{};
      for (final l in lines) {
        if (!seen.add(l.batchId)) throw const PurchaseException('The same batch is on this return twice');
        if (l.rate != null && l.rate!.value < 0) throw const PurchaseException('A rate can’t be negative');
      }
      final int id;
      if (creditLater) {
        _checkDate(date);
        id = await into(supplierLedger).insert(
          SupplierLedgerCompanion.insert(
            supplierId: supplierId,
            entryDate: date,
            kind: LedgerKind.stockReturn.code,
            amountPaise: 0,
            reference: Value(reference.trim()),
            note: Value(note.trim()),
            status: const Value(ReturnStatus.pending),
            estPaise: Value(returnValue([for (final l in lines) (l.qty, l.rate)]).value),
            staffId: Value(staffId),
            createdAt: _ts(at),
          ),
        );
      } else {
        if (reference.trim().isEmpty) throw const PurchaseException('Enter their credit note no.');
        id = await _insert(
          supplierId: supplierId,
          date: date,
          kind: LedgerKind.stockReturn,
          amount: amount,
          reference: reference,
          note: note,
          at: at,
          staffId: staffId,
        );
      }
      for (final l in lines) {
        final p = await (select(products)..where((x) => x.id.equals(l.productId))).getSingleOrNull();
        final b = await (select(batches)..where((x) => x.id.equals(l.batchId))).getSingleOrNull();
        if (p == null || b == null || b.productId != p.id) throw const PurchaseException('Batch doesn’t belong to that medicine');
        if (l.qty < 1) throw PurchaseException('${p.name} — enter the quantity returned');
        if (l.qty > b.qty) throw PurchaseException('${p.name} batch ${b.batchNo} has only ${b.qty}');
        await attachedDatabase.catalogDao.takeOutStock(
          batchId: b.id,
          qty: l.qty,
          reason: 'supplier_return',
          at: at,
          staffId: staffId,
          refType: 'supplier_ledger',
          refId: id,
        );
        await into(returnLines).insert(
          ReturnLinesCompanion.insert(
            ledgerId: id,
            productId: p.id,
            batchId: b.id,
            itemName: p.name,
            batchNo: b.batchNo,
            expiry: b.expiry,
            qty: l.qty,
            ratePaise: Value(l.rate?.value),
          ),
        );
      }
      // Debit note number last, so a return that fails on a line uses none.
      final (_, docNo) = await nextDocNumber(this, debitNotes, fyLabel(parseDateKey(date)), used: (n) => debitNoteNumberUsed(this, n));
      await (update(supplierLedger)..where((x) => x.id.equals(id))).write(SupplierLedgerCompanion(docNo: Value(docNo)));
      if (!creditLater) await _settle(supplierId);
      return id;
    });
  }

  /// A return as a debit note, or null when [ledgerId] isn't a return.
  Future<DebitNoteData?> debitNote(int ledgerId) async {
    final r = await customSelect(
      '''
      SELECT l.id, l.doc_no, l.entry_date, l.status, l.amount_paise, l.reference, l.note, l.settle_mode, l.settled_on,
        s.name, COALESCE(s.phone, '') AS phone, COALESCE(s.gstin, '') AS gstin,
        COALESCE((SELECT c.reference FROM supplier_ledger c WHERE c.id = l.settle_ledger_id), '') AS cn_ref
      FROM supplier_ledger l JOIN suppliers s ON s.id = l.supplier_id
      WHERE l.id = ?1 AND l.kind = 'return'
      ''',
      variables: [Variable.withInt(ledgerId)],
      readsFrom: _reads,
    ).getSingleOrNull();
    if (r == null) return null;
    final lines = await customSelect(
      '''
      SELECT rl.item_name, rl.batch_no, rl.expiry, rl.qty, rl.rate_paise, p.units_per_pack, p.category
      FROM return_lines rl JOIN products p ON p.id = rl.product_id
      WHERE rl.ledger_id = ?1 ORDER BY rl.id
      ''',
      variables: [Variable.withInt(ledgerId)],
      readsFrom: {returnLines, products},
    ).get();
    return DebitNoteData(
      ledgerId: r.read<int>('id'),
      docNo: r.readNullable<String>('doc_no') ?? '',
      date: r.read<String>('entry_date'),
      supplierName: r.read<String>('name'),
      supplierPhone: r.read<String>('phone'),
      supplierGstin: r.read<String>('gstin'),
      status: r.read<String>('status'),
      amount: Paise(r.read<int>('amount_paise')),
      reference: r.read<String>('reference'),
      note: r.read<String>('note'),
      settleMode: r.readNullable<String>('settle_mode'),
      settledOn: r.readNullable<String>('settled_on'),
      creditNoteRef: r.read<String>('cn_ref'),
      lines: [
        for (final l in lines)
          DebitNoteLine(
            itemName: l.read<String>('item_name'),
            batchNo: l.read<String>('batch_no'),
            expiry: l.read<String>('expiry'),
            qty: l.read<int>('qty'),
            packSize: l.read<int>('units_per_pack'),
            category: l.read<String>('category'),
            rate: l.readNullable<int>('rate_paise') == null ? null : Paise(l.read<int>('rate_paise')),
          ),
      ],
    );
  }

  /// The credit for a return that was waiting for it (SPEC §4.8). A credit
  /// note becomes an active ledger credit (applied now); less on a bill,
  /// replacement stock and a refund move no balance — the bill was entered
  /// as printed, already lower. The return keeps [amount] for information.
  Future<void> settleReturn(
    int id, {
    required SettleMode mode,
    required Paise amount,
    required String date,
    String reference = '',
    String? payMode,
    int? receiptId,
    String note = '',
    required DateTime at,
    int? staffId,
  }) {
    return transaction(() async {
      final e = await (select(supplierLedger)..where((l) => l.id.equals(id))).getSingleOrNull();
      if (e == null || e.kind != LedgerKind.stockReturn.code) throw const PurchaseException('Return not found');
      if (e.status != ReturnStatus.pending) throw const PurchaseException('This return isn’t waiting for credit');
      if (amount.value <= 0) throw const PurchaseException('Enter the amount credited');
      _checkDate(date);
      int? creditId;
      switch (mode) {
        case SettleMode.creditNote:
          if (reference.trim().isEmpty) throw const PurchaseException('Enter their credit note no.');
          creditId = await _insert(
            supplierId: e.supplierId,
            date: date,
            kind: LedgerKind.creditNote,
            amount: amount,
            reference: reference,
            note: note.trim().isEmpty ? 'For return of ${e.entryDate}' : note,
            at: at,
            staffId: staffId,
          );
        case SettleMode.lessOnBill:
          final r = receiptId == null ? null : await (select(purchaseReceipts)..where((x) => x.id.equals(receiptId))).getSingleOrNull();
          if (r == null) throw const PurchaseException('Pick the bill it was taken off');
          if (r.supplierId != e.supplierId) throw const PurchaseException('That bill is from another stockist');
        case SettleMode.replaced:
          break;
        case SettleMode.refund:
          if (!refundModes.contains(payMode)) throw const PurchaseException('Pick Cash or UPI');
      }
      final n = [e.note, if (mode != SettleMode.creditNote) note.trim()].where((x) => x.isNotEmpty).join(' · ');
      await (update(supplierLedger)..where((l) => l.id.equals(id))).write(
        SupplierLedgerCompanion(
          status: const Value(ReturnStatus.settled),
          amountPaise: Value(amount.value),
          settleMode: Value(mode.code),
          settledOn: Value(date),
          settleLedgerId: Value(creditId),
          settleReceiptId: Value(mode == SettleMode.lessOnBill ? receiptId : null),
          mode: Value(mode == SettleMode.refund ? payMode : null),
          note: Value(n),
        ),
      );
      if (creditId != null) await _settle(e.supplierId);
    });
  }

  /// Value per sale unit of each batch for a return: its latest stockist
  /// line's rate, else the batch's purchase rate (SPEC §4.8).
  Future<Map<int, Paise?>> returnRates(Iterable<int> batchIds) async {
    final ids = batchIds.toSet().toList();
    if (ids.isEmpty) return const {};
    final rows = await customSelect(
      '''
      SELECT b.id, b.purchase_rate_paise, rl.amount_paise AS line_amount, rl.stock_units AS line_units
      FROM batches b
      LEFT JOIN receipt_lines rl ON rl.id = (SELECT x.id FROM receipt_lines x WHERE x.batch_id = b.id ORDER BY x.receipt_id DESC, x.id DESC LIMIT 1)
      WHERE b.id IN (${List.filled(ids.length, '?').join(', ')})
      ''',
      variables: [for (final i in ids) Variable.withInt(i)],
      readsFrom: {batches},
    ).get();
    return {for (final r in rows) r.read<int>('id'): _rate(r)};
  }

  static Paise? _rate(QueryRow r) {
    final amount = r.readNullable<int>('line_amount');
    return returnRate(
      lineAmount: amount == null ? null : Paise(amount),
      lineStockUnits: r.readNullable<int>('line_units'),
      batchRatePaise: r.readNullable<int>('purchase_rate_paise'),
    );
  }

  /// What was owed before RxDesk — one active entry per stockist.
  Future<int> setOpeningBalance({required int supplierId, required String date, required Paise amount, required DateTime at, int? staffId}) {
    return transaction(() async {
      await _supplier(supplierId);
      final existing = await (select(supplierLedger)
            ..where((l) => l.supplierId.equals(supplierId) & l.kind.equals(LedgerKind.opening.code) & l.status.equals('active')))
          .get();
      if (existing.isNotEmpty) throw const PurchaseException('Opening balance is already set — void it first to change it');
      final id = await _insert(
        supplierId: supplierId,
        date: date,
        kind: LedgerKind.opening,
        amount: amount,
        dueDate: date,
        reference: 'Opening balance',
        at: at,
        staffId: staffId,
      );
      await _settle(supplierId);
      return id;
    });
  }

  /// Voids a payment, credit note or opening balance. The row stays; its
  /// allocations are released and other credit is re-applied.
  Future<void> voidEntry(int id, {required String reason, required DateTime at}) {
    return transaction(() async {
      final e = await (select(supplierLedger)..where((l) => l.id.equals(id))).getSingleOrNull();
      if (e == null) throw const PurchaseException('Entry not found');
      if (e.status != 'active') throw const PurchaseException('Already void');
      final kind = LedgerKind.parse(e.kind);
      if (!kind.voidable) throw PurchaseException('A ${kind.label.toLowerCase()} can’t be voided');
      if (reason.trim().isEmpty) throw const PurchaseException('Give a reason for voiding');
      final released = await (select(ledgerAllocations)..where((a) => a.creditId.equals(id) | a.debitId.equals(id))).get();
      for (final a in released) {
        await _addOpen(a.creditId == id ? a.debitId : a.creditId, a.amountPaise);
      }
      await (delete(ledgerAllocations)..where((a) => a.creditId.equals(id) | a.debitId.equals(id))).go();
      await (update(supplierLedger)..where((l) => l.id.equals(id))).write(
        SupplierLedgerCompanion(status: const Value('void'), voidReason: Value(reason.trim()), openPaise: const Value(0)),
      );
      // A credit note that settled a return: the return waits again.
      await (update(supplierLedger)..where((l) => l.settleLedgerId.equals(id) & l.status.equals(ReturnStatus.settled))).write(
        const SupplierLedgerCompanion(
          status: Value(ReturnStatus.pending),
          amountPaise: Value(0),
          settleMode: Value(null),
          settledOn: Value(null),
          settleLedgerId: Value(null),
        ),
      );
      await _settle(e.supplierId);
    });
  }

  Future<LedgerEntry> _cheque(int id) async {
    final e = await (select(supplierLedger)..where((l) => l.id.equals(id))).getSingleOrNull();
    if (e == null || e.kind != LedgerKind.payment.code || e.chequeStatus == null) throw const PurchaseException('That isn’t a cheque payment');
    return e;
  }

  /// The bank paid out an issued cheque. Money is unchanged — it was paid
  /// when handed over.
  Future<void> markChequeCleared(int id, {required String on}) {
    return transaction(() async {
      final e = await _cheque(id);
      if (e.chequeStatus != ChequeStatus.issued || e.status != 'active') {
        throw PurchaseException('This cheque is already ${ChequeStatus.label(e.chequeStatus).toLowerCase()}');
      }
      _checkDate(on);
      await (update(supplierLedger)..where((l) => l.id.equals(id))).write(
        SupplierLedgerCompanion(chequeStatus: const Value(ChequeStatus.cleared), chequeClearedOn: Value(on)),
      );
    });
  }

  /// The cheque bounced: the payment is voided (its allocations released,
  /// other credit re-applied), so the bills are owed again. The row stays
  /// as history.
  Future<void> bounceCheque(int id, {required String reason, required DateTime at}) {
    return transaction(() async {
      final e = await _cheque(id);
      if (e.chequeStatus == ChequeStatus.bounced || e.status != 'active') throw const PurchaseException('This cheque is already bounced');
      final why = reason.trim().isEmpty ? 'Cheque bounced' : 'Cheque bounced — ${reason.trim()}';
      await voidEntry(id, reason: why, at: at);
      await (update(supplierLedger)..where((l) => l.id.equals(id))).write(
        const SupplierLedgerCompanion(chequeStatus: Value(ChequeStatus.bounced)),
      );
    });
  }

  /// Issued cheques (all stockists), earliest cheque date first, keyset
  /// paged; with the count and total of all of them.
  Future<ChequePage> chequesToClear({ChequeCursor? after, int limit = 50}) async {
    final vars = <Variable<Object>>[];
    var cursor = '';
    if (after != null) {
      vars
        ..add(Variable.withString(after.chequeDate))
        ..add(Variable.withInt(after.id));
      cursor = 'AND (l.cheque_date, l.id) > (?1, ?2)';
    }
    vars.add(Variable.withInt(limit + 1));
    const issued = "l.cheque_status = 'issued' AND l.status = 'active'";
    final rows = await customSelect(
      '''
      SELECT l.id, l.supplier_id, s.name, l.cheque_no, l.cheque_date, COALESCE(l.cheque_bank, '') AS bank, l.amount_paise, l.entry_date
      FROM supplier_ledger l JOIN suppliers s ON s.id = l.supplier_id
      WHERE $issued $cursor
      ORDER BY l.cheque_date, l.id
      LIMIT ?${vars.length}
      ''',
      variables: vars,
      readsFrom: _reads,
    ).get();
    final sum = await customSelect(
      'SELECT COUNT(*) AS n, COALESCE(SUM(l.amount_paise), 0) AS t FROM supplier_ledger l WHERE $issued',
      readsFrom: _reads,
    ).getSingle();
    return ChequePage(
      rows: [
        for (final r in rows.take(limit))
          IssuedCheque(
            ledgerId: r.read<int>('id'),
            supplierId: r.read<int>('supplier_id'),
            supplierName: r.read<String>('name'),
            chequeNo: r.read<String>('cheque_no'),
            chequeDate: r.read<String>('cheque_date'),
            bank: r.read<String>('bank'),
            amount: Paise(r.read<int>('amount_paise')),
            givenOn: r.read<String>('entry_date'),
          ),
      ],
      hasMore: rows.length > limit,
      total: Paise(sum.read<int>('t')),
      count: sum.read<int>('n'),
    );
  }

  // -------------------------------------------------------------------------
  // Statement reconciliation — marks only; money and allocations untouched.

  static const _net = "CASE WHEN kind IN ('opening', 'bill') THEN amount_paise ELSE -amount_paise END";

  Future<ReconcileSummary> reconcileSummary(int supplierId, {required String asOf}) async {
    _checkDate(asOf);
    final r = await customSelect(
      '''
      SELECT COALESCE(SUM($_net), 0) AS bal,
             COALESCE(SUM(CASE WHEN reconciled_on IS NULL THEN 1 ELSE 0 END), 0) AS n,
             COALESCE(SUM(CASE WHEN reconciled_on IS NULL THEN $_net ELSE 0 END), 0) AS net
      FROM supplier_ledger
      WHERE supplier_id = ?1 AND status = 'active' AND entry_date <= ?2
      ''',
      variables: [Variable.withInt(supplierId), Variable.withString(asOf)],
      readsFrom: _reads,
    ).getSingle();
    return ReconcileSummary(balance: Paise(r.read<int>('bal')), untickedCount: r.read<int>('n'), untickedNet: Paise(r.read<int>('net')));
  }

  /// Ticks entries as matching the stockist's statement of [on], or clears
  /// the tick (null). Only active entries dated on or before [on] can be ticked.
  Future<void> setReconciled(List<int> ids, {required String? on}) {
    return transaction(() async {
      if (ids.isEmpty) return;
      if (on != null) _checkDate(on);
      final rows = await (select(supplierLedger)..where((l) => l.id.isIn(ids))).get();
      if (rows.length != ids.toSet().length) throw const PurchaseException('Entry not found');
      if (on != null && rows.any((e) => e.status != 'active' || e.entryDate.compareTo(on) > 0)) {
        throw const PurchaseException('Only entries on or before the statement date can be ticked');
      }
      await (update(supplierLedger)..where((l) => l.id.isIn(ids))).write(SupplierLedgerCompanion(reconciledOn: Value(on)));
    });
  }

  Future<void> updateSupplier(int id, {required int creditDays, String? phone, String? gstin}) {
    return transaction(() async {
      await _supplier(id);
      if (creditDays < 0 || creditDays > 365) throw const PurchaseException('Credit days must be 0–365');
      final g = (gstin ?? '').trim().toUpperCase();
      if (g.isNotEmpty && !RegExp(r'^[0-9A-Z]{15}$').hasMatch(g)) throw const PurchaseException('GSTIN is 15 letters / digits');
      await (update(suppliers)..where((s) => s.id.equals(id))).write(
        SuppliersCompanion(
          creditDays: Value(creditDays),
          phone: Value((phone ?? '').trim().isEmpty ? null : phone!.trim()),
          gstin: Value(g.isEmpty ? null : g),
        ),
      );
    });
  }

  // -------------------------------------------------------------------------
  // Queries

  /// Per-stockist totals; ?1 = today. Reads only open entries
  /// (idx_ledger_open).
  static const String _duesSql = '''
    SELECT s.id, s.name, s.credit_days, COALESCE(s.phone, '') AS phone, COALESCE(s.gstin, '') AS gstin,
      COALESCE(SUM(CASE WHEN d.debit = 1 THEN d.open ELSE 0 END), 0) AS outstanding,
      COALESCE(SUM(CASE WHEN d.debit = 1 AND d.due < ?1 THEN d.open ELSE 0 END), 0) AS overdue,
      COALESCE(SUM(CASE WHEN d.debit = 0 THEN d.open ELSE 0 END), 0) AS advance,
      COALESCE(SUM(d.debit), 0) AS open_bills,
      MIN(CASE WHEN d.debit = 1 THEN d.due END) AS oldest_due,
      MIN(CASE WHEN d.debit = 1 THEN d.billed END) AS oldest_bill,
      EXISTS (SELECT 1 FROM supplier_ledger o WHERE o.supplier_id = s.id AND o.kind = 'opening' AND o.status = 'active') AS has_opening,
      (SELECT COALESCE(SUM(p.est_paise), 0) FROM supplier_ledger p WHERE p.supplier_id = s.id AND p.status = 'pending') AS awaiting,
      (SELECT COUNT(*) FROM supplier_ledger p WHERE p.supplier_id = s.id AND p.status = 'pending') AS pending_returns
    FROM suppliers s
    LEFT JOIN (
      SELECT supplier_id, COALESCE(due_date, entry_date) AS due, entry_date AS billed, open_paise AS open,
             CASE WHEN kind IN ('opening', 'bill') THEN 1 ELSE 0 END AS debit
      FROM supplier_ledger WHERE status = 'active' AND open_paise > 0
    ) d ON d.supplier_id = s.id
  ''';

  static SupplierDues _dues(QueryRow r) => SupplierDues(
        supplierId: r.read<int>('id'),
        name: r.read<String>('name'),
        creditDays: r.read<int>('credit_days'),
        phone: r.read<String>('phone'),
        gstin: r.read<String>('gstin'),
        outstanding: Paise(r.read<int>('outstanding')),
        overdue: Paise(r.read<int>('overdue')),
        advance: Paise(r.read<int>('advance')),
        openBills: r.read<int>('open_bills'),
        oldestDue: r.readNullable<String>('oldest_due'),
        hasOpening: r.read<int>('has_opening') == 1,
        awaitingCredit: Paise(r.read<int>('awaiting')),
        pendingReturns: r.read<int>('pending_returns'),
        oldestBill: r.readNullable<String>('oldest_bill'),
      );

  /// What's owed on bills, by how old the bill is (bill date, not due
  /// date): one grouped query. Advances aren't netted off.
  Future<DuesAgeing> ageing({required String today}) async {
    final rows = await customSelect(
      '''
      SELECT CASE WHEN age <= 30 THEN 1 WHEN age <= 60 THEN 2 WHEN age <= 90 THEN 3 ELSE 4 END AS b,
             SUM(open_paise) AS amt, COUNT(*) AS n
      FROM (
        SELECT open_paise, MAX(0, CAST(julianday(?1) - julianday(entry_date) AS INTEGER)) AS age
        FROM supplier_ledger
        WHERE status = 'active' AND open_paise > 0 AND kind IN ('opening', 'bill')
      )
      GROUP BY b
      ''',
      variables: [Variable.withString(today)],
      readsFrom: _reads,
    ).get();
    final by = {for (final r in rows) r.read<int>('b'): (Paise(r.read<int>('amt')), r.read<int>('n'))};
    (Paise, int) at(int b) => by[b] ?? (Paise.zero, 0);
    return DuesAgeing({
      AgingBucket.d30: at(1),
      AgingBucket.d60: at(2),
      AgingBucket.d90: at(3),
      AgingBucket.over90: at(4),
    });
  }

  /// Bills falling due from [today] to [days] days on, soonest first.
  Future<List<DueSoonBill>> dueSoon({required String today, int days = dueSoonDays, int limit = 20}) async {
    final rows = await customSelect(
      '''
      SELECT l.id, l.supplier_id, s.name, l.kind, l.reference, l.entry_date, COALESCE(l.due_date, l.entry_date) AS due, l.open_paise
      FROM supplier_ledger l JOIN suppliers s ON s.id = l.supplier_id
      WHERE l.status = 'active' AND l.open_paise > 0 AND l.kind IN ('opening', 'bill')
        AND COALESCE(l.due_date, l.entry_date) BETWEEN ?1 AND ?2
      ORDER BY due, l.id
      LIMIT ?3
      ''',
      variables: [Variable.withString(today), Variable.withString(_plusDays(today, days)), Variable.withInt(limit)],
      readsFrom: _reads,
    ).get();
    return [
      for (final r in rows)
        DueSoonBill(
          ledgerId: r.read<int>('id'),
          supplierId: r.read<int>('supplier_id'),
          supplierName: r.read<String>('name'),
          kind: LedgerKind.parse(r.read<String>('kind')),
          reference: r.read<String>('reference'),
          date: r.read<String>('entry_date'),
          dueDate: r.read<String>('due'),
          outstanding: Paise(r.read<int>('open_paise')),
        ),
    ];
  }

  /// Stockists, most overdue first, then by balance; page with offset (the
  /// list is a few hundred stockists at most).
  Future<DuesPage> duesPage({required String today, String search = '', int page = 1, int pageSize = 50}) async {
    final sw = Stopwatch()..start();
    final q = search.trim().toLowerCase();
    final like = Variable.withString('%$q%');
    final total = (await customSelect(
      q.isEmpty ? 'SELECT COUNT(*) AS c FROM suppliers' : 'SELECT COUNT(*) AS c FROM suppliers WHERE lower(name) LIKE ?1',
      variables: [if (q.isNotEmpty) like],
      readsFrom: {suppliers},
    ).getSingle())
        .read<int>('c');
    final size = pageSize.clamp(1, 500);
    final pages = total == 0 ? 1 : (total + size - 1) ~/ size;
    final p = page.clamp(1, pages);
    final rows = await customSelect(
      '''
      $_duesSql
      WHERE ?2 = '' OR lower(s.name) LIKE ?3
      GROUP BY s.id
      ORDER BY overdue DESC, outstanding - advance DESC, lower(s.name)
      LIMIT ?4 OFFSET ?5
      ''',
      variables: [
        Variable.withString(today),
        Variable.withString(q),
        like,
        Variable.withInt(size),
        Variable.withInt((p - 1) * size),
      ],
      readsFrom: _reads,
    ).get();
    return DuesPage(rows: rows.map(_dues).toList(), total: total, ms: sw.elapsedMicroseconds / 1000);
  }

  Future<SupplierDues> supplierDues(int supplierId, {required String today}) async {
    final r = await customSelect(
      '$_duesSql WHERE s.id = ?2 GROUP BY s.id',
      variables: [Variable.withString(today), Variable.withInt(supplierId)],
      readsFrom: _reads,
    ).getSingleOrNull();
    if (r == null) throw const PurchaseException('Stockist not found');
    return _dues(r);
  }

  /// Totals across stockists, and the top [limit] by overdue then balance.
  Future<(DuesTotals, List<SupplierDues>)> totals({required String today, int limit = 4}) async {
    final rows = await customSelect(
      'SELECT * FROM ($_duesSql GROUP BY s.id) WHERE outstanding - advance > 0 ORDER BY overdue DESC, outstanding - advance DESC, lower(name)',
      variables: [Variable.withString(today)],
      readsFrom: _reads,
    ).get();
    final all = rows.map(_dues).toList();
    return (
      DuesTotals(
        owed: all.map((d) => d.balance).sum(),
        overdue: all.map((d) => d.overdue).sum(),
        stockists: all.length,
        overdueStockists: all.where((d) => d.overdue.value > 0).length,
      ),
      all.take(limit).toList(),
    );
  }

  /// Debits with something still owed, oldest due first.
  Future<List<OpenBill>> openBills(int supplierId) async {
    final rows = await customSelect(
      '''
      SELECT id, kind, entry_date, reference, amount_paise, COALESCE(due_date, entry_date) AS due, open_paise AS open
      FROM supplier_ledger
      WHERE supplier_id = ?1 AND status = 'active' AND open_paise > 0 AND kind IN ('opening', 'bill')
      ORDER BY due, id
      ''',
      variables: [Variable.withInt(supplierId)],
      readsFrom: _reads,
    ).get();
    return [
      for (final r in rows)
        OpenBill(
          ledgerId: r.read<int>('id'),
          kind: LedgerKind.parse(r.read<String>('kind')),
          date: r.read<String>('entry_date'),
          reference: r.read<String>('reference'),
          amount: Paise(r.read<int>('amount_paise')),
          outstanding: Paise(r.read<int>('open')),
          dueDate: r.read<String>('due'),
        ),
    ];
  }

  /// Ledger rows oldest first with a running balance; keyset on (date, id).
  Future<StatementPage> statement(int supplierId, {StatementCursor? after, int limit = 50}) async {
    final vars = <Variable<Object>>[Variable.withInt(supplierId)];
    var cursor = '';
    if (after != null) {
      vars
        ..add(Variable.withString(after.date))
        ..add(Variable.withInt(after.id));
      cursor = 'WHERE (entry_date, id) > (?2, ?3)';
    }
    vars.add(Variable.withInt(limit + 1));
    final rows = await customSelect(
      '''
      SELECT * FROM (
        SELECT l.id, l.entry_date, l.kind, l.reference, l.mode, l.note, l.amount_paise, l.status, l.void_reason, l.due_date,
               l.est_paise, l.settle_mode, l.settled_on, COALESCE(c.reference, r.invoice_no, '') AS settled_by,
               COALESCE(l.doc_no, '') AS doc_no, COALESCE(l.cheque_no, '') AS cheque_no, l.cheque_date,
               COALESCE(l.cheque_bank, '') AS cheque_bank, l.cheque_status, l.reconciled_on,
               SUM(CASE WHEN l.status <> 'active' THEN 0
                        WHEN l.kind IN ('opening', 'bill') THEN l.amount_paise ELSE -l.amount_paise END)
                 OVER (ORDER BY l.entry_date, l.id ROWS UNBOUNDED PRECEDING) AS balance
        FROM supplier_ledger l
        LEFT JOIN supplier_ledger c ON c.id = l.settle_ledger_id
        LEFT JOIN purchase_receipts r ON r.id = l.settle_receipt_id
        WHERE l.supplier_id = ?1
      ) $cursor
      ORDER BY entry_date, id LIMIT ?${vars.length}
      ''',
      variables: vars,
      readsFrom: _reads,
    ).get();
    return StatementPage(
      rows: [
        for (final r in rows.take(limit))
          StatementRow(
            id: r.read<int>('id'),
            date: r.read<String>('entry_date'),
            kind: LedgerKind.parse(r.read<String>('kind')),
            reference: r.read<String>('reference'),
            mode: r.readNullable<String>('mode'),
            note: r.read<String>('note'),
            amount: Paise(r.read<int>('amount_paise')),
            active: r.read<String>('status') == 'active',
            voidReason: r.readNullable<String>('void_reason'),
            balance: Paise(r.read<int>('balance')),
            dueDate: r.readNullable<String>('due_date'),
            status: r.read<String>('status'),
            estimate: r.readNullable<int>('est_paise') == null ? null : Paise(r.read<int>('est_paise')),
            settleMode: SettleMode.parse(r.readNullable<String>('settle_mode')),
            settledOn: r.readNullable<String>('settled_on'),
            settledBy: r.read<String>('settled_by'),
            docNo: r.read<String>('doc_no'),
            chequeNo: r.read<String>('cheque_no'),
            chequeDate: r.readNullable<String>('cheque_date'),
            chequeBank: r.read<String>('cheque_bank'),
            chequeStatus: r.readNullable<String>('cheque_status'),
            reconciledOn: r.readNullable<String>('reconciled_on'),
          ),
      ],
      hasMore: rows.length > limit,
    );
  }

  Future<List<ReturnLine>> returnLinesOf(int ledgerId) =>
      (select(returnLines)..where((l) => l.ledgerId.equals(ledgerId))).get();

  /// Returns waiting for credit, oldest first; all stockists or one.
  Future<List<PendingReturn>> pendingReturns({int? supplierId, int limit = 200}) async {
    final rows = await customSelect(
      '''
      SELECT l.id, l.supplier_id, s.name, l.entry_date, l.reference, l.note, COALESCE(l.est_paise, 0) AS est, COALESCE(l.doc_no, '') AS doc_no,
        (SELECT COUNT(*) FROM return_lines x WHERE x.ledger_id = l.id) AS lines,
        (SELECT COALESCE(SUM(x.qty), 0) FROM return_lines x WHERE x.ledger_id = l.id) AS units
      FROM supplier_ledger l JOIN suppliers s ON s.id = l.supplier_id
      WHERE l.status = 'pending' AND (?1 IS NULL OR l.supplier_id = ?1)
      ORDER BY l.entry_date, l.id
      LIMIT ?2
      ''',
      variables: [Variable(supplierId), Variable.withInt(limit)],
      readsFrom: {..._reads, returnLines},
    ).get();
    return [
      for (final r in rows)
        PendingReturn(
          ledgerId: r.read<int>('id'),
          supplierId: r.read<int>('supplier_id'),
          supplierName: r.read<String>('name'),
          date: r.read<String>('entry_date'),
          reference: r.read<String>('reference'),
          note: r.read<String>('note'),
          value: Paise(r.read<int>('est')),
          lines: r.read<int>('lines'),
          units: r.read<int>('units'),
          docNo: r.read<String>('doc_no'),
        ),
    ];
  }

  /// In-stock batches expired or expiring within [windowMonths] (hidden
  /// medicines too — the stock still has to go back), grouped by the
  /// stockist of their latest bill (unknown last), soonest expiry first.
  /// Keyset pages (rule 11).
  Future<ExpiryPage> expiryCandidates({required DateTime now, required int windowMonths, ExpiryCursor? after, int limit = 100}) async {
    final vars = <Variable<Object>>[Variable.withString(addMonthsKey(now, windowMonths))];
    var cursor = '';
    if (after != null) {
      vars
        ..add(Variable.withString(after.sortKey))
        ..add(Variable.withString(after.expiry))
        ..add(Variable.withInt(after.batchId));
      cursor = 'WHERE (sort_key, expiry, batch_id) > (?2, ?3, ?4)';
    }
    vars.add(Variable.withInt(limit + 1));
    final rows = await customSelect(
      '''
      SELECT * FROM (
        SELECT b.id AS batch_id, b.batch_no, b.expiry, b.qty, b.purchase_rate_paise, p.id AS product_id, p.name AS product_name,
          p.units_per_pack, p.category, rl.amount_paise AS line_amount, rl.stock_units AS line_units,
          s.id AS supplier_id, s.name AS supplier_name,
          CASE WHEN s.id IS NULL THEN '~' ELSE lower(s.name) || char(31) || s.id END AS sort_key
        FROM batches b JOIN products p ON p.id = b.product_id
        LEFT JOIN receipt_lines rl ON rl.id = (SELECT x.id FROM receipt_lines x WHERE x.batch_id = b.id ORDER BY x.receipt_id DESC, x.id DESC LIMIT 1)
        LEFT JOIN purchase_receipts pr ON pr.id = rl.receipt_id
        LEFT JOIN suppliers s ON s.id = pr.supplier_id
        WHERE b.qty > 0 AND b.expiry <= ?1
      ) $cursor
      ORDER BY sort_key, expiry, batch_id
      LIMIT ?${vars.length}
      ''',
      variables: vars,
      readsFrom: {batches, products, suppliers, purchaseReceipts},
    ).get();
    return ExpiryPage(
      rows: [
        for (final r in rows.take(limit))
          ExpiryCandidate(
            batchId: r.read<int>('batch_id'),
            productId: r.read<int>('product_id'),
            productName: r.read<String>('product_name'),
            batchNo: r.read<String>('batch_no'),
            expiry: r.read<String>('expiry'),
            qty: r.read<int>('qty'),
            packSize: r.read<int>('units_per_pack'),
            category: r.read<String>('category'),
            rate: _rate(r),
            supplierId: r.readNullable<int>('supplier_id'),
            supplierName: r.readNullable<String>('supplier_name'),
            sortKey: r.read<String>('sort_key'),
          ),
      ],
      hasMore: rows.length > limit,
    );
  }

}

String _plusDays(String key, int days) {
  final d = parseDateKey(key);
  return dateKey(DateTime(d.year, d.month, d.day + days));
}
