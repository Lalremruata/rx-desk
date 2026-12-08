import 'package:drift/drift.dart';

import '../fy/fy.dart';

/// Debit notes (returns to stockists) when no settings are passed (tests,
/// seeds): `DN/26-27/00001`.
const InvoiceNumberFormat defaultDebitNoteFormat = InvoiceNumberFormat(prefix: 'DN', series: 'DN');

/// Next (seq, number) in [fmt]'s gapless series for FY [fy], bumping
/// `invoice_seq`. Call inside the transaction that saves the document, so a
/// failed save uses no number. [used] says whether a number is already taken:
/// a format change could make a new number collide with an old one, so the
/// sequence skips forward rather than fail.
Future<(int, String)> nextDocNumber(
  DatabaseConnectionUser db,
  InvoiceNumberFormat fmt,
  String fy, {
  required Future<bool> Function(String number) used,
}) async {
  final key = fmt.seqKey(fy);
  final row = await db
      .customSelect('SELECT last_seq FROM invoice_seq WHERE fy = ?1', variables: [Variable.withString(key)])
      .getSingleOrNull();
  var seq = (row?.read<int>('last_seq') ?? 0) + 1;
  var number = fmt.format(fy: fy, seq: seq);
  while (await used(number)) {
    seq++;
    number = fmt.format(fy: fy, seq: seq);
  }
  await db.customStatement(
    'INSERT INTO invoice_seq(fy, last_seq) VALUES (?1, ?2) ON CONFLICT(fy) DO UPDATE SET last_seq = excluded.last_seq',
    [key, seq],
  );
  return (seq, number);
}

/// Whether a debit note number is already on a stockist return.
Future<bool> debitNoteNumberUsed(DatabaseConnectionUser db, String number) async =>
    (await db
            .customSelect('SELECT 1 FROM supplier_ledger WHERE doc_no = ?1 LIMIT 1', variables: [Variable.withString(number)])
            .getSingleOrNull()) !=
        null;
