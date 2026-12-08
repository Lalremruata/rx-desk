import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/db/app_database.dart';
import '../../../core/db/daos/dues_dao.dart';
import '../../../core/db/daos/purchases_dao.dart';
import '../../../core/db/db_provider.dart';
import '../../../core/db/models.dart';
import '../../../core/money/paise.dart';
import '../../../core/purchases/dues_rules.dart';
import '../../../core/purchases/stockist_return_rules.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/utils/expiry.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/pack.dart';
import '../../../core/utils/save_file.dart';
import '../../../core/widgets/widgets.dart';
import '../../inventory/application/inventory_providers.dart';
import '../../sales_register/application/register_export.dart';
import '../../settings/application/app_settings.dart';
import '../../settings/application/settings_providers.dart';
import '../../staff/application/guarded_actions.dart';
import '../../staff/application/session.dart';
import '../application/debit_note_printer.dart';
import '../application/purchases_providers.dart';
import '../data/purchases_repository.dart';
import 'purchase_dialogs.dart';

Future<void> showPaymentDialog(BuildContext context, {required int supplierId, Set<int> pickedBills = const {}}) => showAppDialog<void>(
  context,
  maxWidth: 720,
  topPadding: 40,
  builder: (_) => PaymentDialog(supplierId: supplierId, initialPicked: pickedBills),
);

Future<bool?> showReturnDialog(BuildContext context, {int? supplierId, List<ReturnPrefill> lines = const []}) =>
    showAppDialog<bool>(context, maxWidth: 820, topPadding: 40, builder: (_) => ReturnDialog(supplierId: supplierId, initialLines: lines));

Future<void> showStatementDialog(BuildContext context, {required int supplierId}) =>
    showAppDialog<void>(context, maxWidth: 1000, topPadding: 32, builder: (_) => StatementDialog(supplierId: supplierId));

final _money = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))];
const _moneyKb = TextInputType.numberWithOptions(decimal: true);

String _today(WidgetRef ref) => dateKey(ref.read(nowProvider)());

// ---------------------------------------------------------------------------
// Record payment

class PaymentDialog extends ConsumerStatefulWidget {
  const PaymentDialog({super.key, required this.supplierId, this.initialPicked = const {}});

  final int supplierId;
  final Set<int> initialPicked;

  @override
  ConsumerState<PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends ConsumerState<PaymentDialog> {
  late String date = _today(ref);
  String amount = '', mode = 'Cash', reference = '', note = '';
  String chequeNo = '', bank = '';
  late String chequeDate = date;
  late Set<int> picked = {...widget.initialPicked};
  String? error, chequeError;
  bool saving = false;

  bool get _cheque => mode == chequeMode;

  Future<void> _save() async {
    final a = Paise.tryParse(amount);
    if (a == null || a.value <= 0) {
      setState(() => error = 'Enter the amount paid');
      return;
    }
    if (_cheque && chequeNo.trim().isEmpty) {
      setState(() => chequeError = 'Enter the cheque no.');
      return;
    }
    setState(() {
      error = null;
      chequeError = null;
      saving = true;
    });
    try {
      await ref
          .read(guardedActionsProvider)
          .recordSupplierPayment(
            supplierId: widget.supplierId,
            date: date,
            payment: _cheque
                ? PaymentInput(amount: a, mode: mode, note: note, chequeNo: chequeNo, chequeDate: chequeDate, chequeBank: bank)
                : PaymentInput(amount: a, mode: mode, reference: reference, note: note),
            pickedBillIds: picked.isEmpty ? null : picked,
          );
      ref.read(toastsProvider.notifier).show(
            _cheque
                ? '${formatInr(a)} paid by cheque ${chequeNo.trim()}${chequeDate.compareTo(date) > 0 ? ' · post-dated ${dayLabel(chequeDate)}' : ''}'
                : '${formatInr(a)} paid by $mode',
          );
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = ref.watch(supplierDuesProvider(widget.supplierId)).value;
    final bills = ref.watch(openBillsProvider(widget.supplierId)).value ?? const <OpenBill>[];
    final today = dateKey(ref.watch(nowProvider)());
    final a = Paise.tryParse(amount) ?? Paise.zero;
    final (allocs, left) = allocate(0, a.value, [
      for (final b in bills) OpenDebit(id: b.ledgerId, dueDate: b.dueDate, outstanding: b.outstanding.value),
    ], picked: picked.isEmpty ? null : picked);
    final byBill = {for (final x in allocs) x.debitId: x.amount};

    return AppDialogPanel(
      semanticLabel: 'Record payment',
      children: [
        PurchaseDialogHeader(
          title: 'Record payment',
          subtitle: d == null ? null : '${d.name} · owed ${formatInr(d.balance)}${d.overdue.value > 0 ? ' · ${formatInr(d.overdue)} overdue' : ''}',
        ),
        FieldGrid(
          minColumnWidth: 200,
          children: [
            PurchaseDateField(fieldKey: const ValueKey('pay-date'), label: 'Paid on', value: date, onChanged: (v) => setState(() => date = v)),
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AppTextField(
                  fieldKey: const ValueKey('pay-amount'),
                  label: 'Amount (₹)',
                  hint: '0.00',
                  value: amount,
                  error: error,
                  autofocus: true,
                  keyboardType: _moneyKb,
                  inputFormatters: _money,
                  onChanged: (v) => setState(() => amount = v),
                ),
                if (d != null && d.balance.value > 0)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      key: const ValueKey('pay-all'),
                      onPressed: () => setState(() => amount = d.balance.toInputString()),
                      child: Text('Pay all ${formatInr(d.balance)}'),
                    ),
                  ),
              ],
            ),
            FieldSpan(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Paid by', style: AppType.label),
                  const SizedBox(height: 6),
                  SegmentedPills<String>(
                    semanticLabel: 'Paid by',
                    options: [for (final m in paymentModes) PillOption(m, m)],
                    selected: mode,
                    onChanged: (v) => setState(() => mode = v),
                  ),
                ],
              ),
            ),
            if (_cheque) ...[
              AppTextField(
                fieldKey: const ValueKey('pay-cheque-no'),
                label: 'Cheque no.',
                hint: 'Required',
                value: chequeNo,
                error: chequeError,
                onChanged: (v) => setState(() => chequeNo = v),
              ),
              PurchaseDateField(
                fieldKey: const ValueKey('pay-cheque-date'),
                label: 'Date on cheque',
                value: chequeDate,
                onChanged: (v) => setState(() => chequeDate = v),
              ),
              AppTextField(
                fieldKey: const ValueKey('pay-cheque-bank'),
                label: 'Bank',
                hint: 'Optional',
                value: bank,
                onChanged: (v) => setState(() => bank = v),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  chequeDate.compareTo(date) > 0
                      ? 'Post-dated. Counts as paid now; mark it cleared when the bank pays it.'
                      : 'Counts as paid now; mark it cleared when the bank pays it.',
                  style: AppType.caption,
                ),
              ),
            ] else
              AppTextField(label: 'Reference', hint: 'UTR / note no.', value: reference, onChanged: (v) => setState(() => reference = v)),
            FieldSpan(
              child: AppTextField(label: 'Note', hint: 'Optional', value: note, onChanged: (v) => setState(() => note = v)),
            ),
          ],
        ),
        Text(picked.isEmpty ? 'Applied to the oldest bills first. Tick bills to pay only those.' : 'Paying only the ticked bills.', style: AppType.caption),
        if (bills.isEmpty)
          const EmptyState(title: 'No open bills', message: 'The whole amount will be kept on account.')
        else
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.border),
              borderRadius: const BorderRadius.all(Radius.circular(12)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, b) in bills.indexed)
                  Container(
                    decoration: BoxDecoration(
                      border: i == 0 ? null : const Border(top: BorderSide(color: AppColors.divider)),
                    ),
                    padding: const EdgeInsets.only(right: 14),
                    child: Row(
                      children: [
                        Checkbox(
                          key: ValueKey('pay-bill-${b.ledgerId}'),
                          value: picked.contains(b.ledgerId),
                          semanticLabel: 'Pay ${b.reference}',
                          onChanged: (_) => setState(() => picked.contains(b.ledgerId) ? picked.remove(b.ledgerId) : picked.add(b.ledgerId)),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                b.kind == LedgerKind.opening ? 'Opening balance' : 'Inv ${b.reference}',
                                style: AppType.bodyStrong,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                '${dayLabel(b.date)} · due ${dayLabel(b.dueDate)}${b.overdueOn(today) ? ' · ${daysOverdue(b.dueDate, today)} days overdue' : ''}',
                                style: AppType.caption.copyWith(color: b.overdueOn(today) ? StatusTone.danger.colors.fg : null),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: 120,
                          child: Text(
                            formatInr(b.outstanding),
                            textAlign: TextAlign.right,
                            style: AppType.smallStrong.copyWith(fontFeatures: AppType.tabular),
                          ),
                        ),
                        SizedBox(
                          width: 140,
                          child: Text(
                            byBill[b.ledgerId] == null
                                ? ''
                                : byBill[b.ledgerId] == b.outstanding.value
                                ? '→ clears'
                                : '→ ${formatInr(Paise(byBill[b.ledgerId]!))}',
                            textAlign: TextAlign.right,
                            style: AppType.caption.copyWith(color: StatusTone.success.colors.fg),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        if (left > 0)
          Text(
            '${formatInr(Paise(left))} stays on account (advance) and goes to the next bill.',
            key: const ValueKey('pay-left'),
            style: AppType.smallStrong.copyWith(color: StatusTone.info.colors.fg),
          ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: AppSpace.gap10,
          children: [
            AppButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
            AppButton(key: const ValueKey('pay-save'), label: saving ? 'Saving…' : 'Record payment', onPressed: saving ? null : _save),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Return / credit note

/// A batch to return, chosen from the expiry list (SPEC §4.8).
class ReturnPrefill {
  const ReturnPrefill({required this.product, required this.batchId, required this.qty, this.rate});
  final StockRow product;
  final int batchId;
  final int qty;
  final Paise? rate;
}

class _ReturnDraft {
  _ReturnDraft(this.product, {this.batchId, this.qty = '', this.rate = ''});
  final int key = _next++;
  static int _next = 0;
  final StockRow product;
  int? batchId;
  String qty;

  /// Value per sale unit, ₹ as typed.
  String rate;

  Paise get value => returnValue([(int.tryParse(qty) ?? 0, Paise.tryParse(rate))]);
}

/// How the return dialog records it.
enum _ReturnKind { later, now, creditOnly }

class ReturnDialog extends ConsumerStatefulWidget {
  const ReturnDialog({super.key, this.supplierId, this.initialLines = const []});

  /// Null: the user picks the stockist (expiry list, stockist not known).
  final int? supplierId;
  final List<ReturnPrefill> initialLines;

  @override
  ConsumerState<ReturnDialog> createState() => _ReturnDialogState();
}

class _ReturnDialogState extends ConsumerState<ReturnDialog> {
  _ReturnKind kind = _ReturnKind.later;
  late int? supplierId = widget.supplierId;
  late String date = _today(ref);
  String amount = '', reference = '', note = '';
  late final List<_ReturnDraft> lines = [
    for (final l in widget.initialLines)
      _ReturnDraft(l.product, batchId: l.batchId, qty: '${l.qty}', rate: l.rate == null ? '' : l.rate!.toInputString()),
  ];
  Map<String, String> errors = const {};
  bool saving = false;

  /// Print the debit note to send with the goods once saved.
  bool printNote = true;

  bool get _stock => kind != _ReturnKind.creditOnly;

  /// A batch picked by hand: fill its value per unit when not typed yet.
  Future<void> _fillRate(_ReturnDraft l) async {
    final id = l.batchId;
    if (id == null || l.rate.trim().isNotEmpty) return;
    final r = (await ref.read(purchasesRepositoryProvider).returnRates([id]))[id];
    if (!mounted || r == null || l.batchId != id || l.rate.trim().isNotEmpty) return;
    setState(() => l.rate = r.toInputString());
  }

  Future<void> _save() async {
    final a = Paise.tryParse(amount);
    final e = <String, String>{
      if (supplierId == null) 'supplier': 'Pick the stockist',
      if (kind != _ReturnKind.later && (a == null || a.value <= 0)) 'amount': 'Credit amount',
      if (kind != _ReturnKind.later && reference.trim().isEmpty) 'ref': 'Their credit note no.',
      if (_stock)
        for (final l in lines) ...{
          if (l.batchId == null) '${l.key}-batch': 'Pick a batch',
          if ((int.tryParse(l.qty) ?? 0) < 1) '${l.key}-qty': 'Qty',
          if (l.rate.trim().isNotEmpty && Paise.tryParse(l.rate) == null) '${l.key}-rate': 'Check the rate',
        },
    };
    setState(() => errors = e);
    if (_stock && lines.isEmpty) {
      ref.read(toastsProvider.notifier).show('Add the medicines being returned', warn: true);
      return;
    }
    if (e.isNotEmpty) return;
    setState(() => saving = true);
    try {
      final g = ref.read(guardedActionsProvider);
      final sid = supplierId!;
      final input = [
        for (final l in lines) ReturnLineInput(productId: l.product.id, batchId: l.batchId!, qty: int.parse(l.qty), rate: Paise.tryParse(l.rate)),
      ];
      final units = lines.fold<int>(0, (s, l) => s + (int.tryParse(l.qty) ?? 0));
      int? returnId;
      switch (kind) {
        case _ReturnKind.later:
          returnId = await g.recordSupplierReturn(supplierId: sid, date: date, reference: reference, note: note, lines: input, creditLater: true);
          final v = lines.map((l) => l.value).sum();
          ref.read(toastsProvider.notifier).show('Return saved · −${formatCount(units)} units · ${formatInr(v)} awaiting credit');
        case _ReturnKind.now:
          returnId = await g.recordSupplierReturn(supplierId: sid, date: date, amount: a!, reference: reference, note: note, lines: input);
          ref.read(toastsProvider.notifier).show('Return saved · −${formatCount(units)} units · ${formatInr(a)} credit');
        case _ReturnKind.creditOnly:
          await g.recordCreditNote(supplierId: sid, date: date, amount: a!, reference: reference, note: note);
          ref.read(toastsProvider.notifier).show('Credit note ${reference.trim()} · ${formatInr(a)}');
      }
      // Read before closing: this dialog's ref is gone once it pops.
      final printer = ref.read(debitNotePrinterProvider);
      if (mounted) Navigator.of(context).pop(true);
      // After closing, so the print dialog isn't stacked on this one.
      if (returnId != null && printNote) await printer.print(returnId);
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sid = supplierId;
    final d = sid == null ? null : ref.watch(supplierDuesProvider(sid)).value;
    final now = ref.watch(nowProvider)();
    final total = lines.map((l) => l.value).sum();
    return AppDialogPanel(
      semanticLabel: 'Return or credit note',
      children: [
        PurchaseDialogHeader(title: 'Return / credit note', subtitle: d?.name),
        if (widget.supplierId == null)
          AppDropdown<int?>(
            label: 'Stockist',
            labelAbove: true,
            semanticLabel: 'Stockist',
            value: supplierId,
            options: [
              const DropdownOption(null, 'Pick the stockist'),
              for (final x in ref.watch(suppliersProvider).value ?? const <Supplier>[]) DropdownOption(x.id, x.name),
            ],
            onChanged: (v) => setState(() => supplierId = v),
          ),
        if (errors['supplier'] != null) Text(errors['supplier']!, style: AppType.caption.copyWith(color: StatusTone.danger.colors.fg)),
        Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.sm,
          children: [
            SegmentedPills<_ReturnKind>(
              key: const ValueKey('ret-kind'),
              semanticLabel: 'Kind',
              options: const [
                PillOption(_ReturnKind.later, 'Return, credit later'),
                PillOption(_ReturnKind.now, 'Return + credit now'),
              ],
              selected: kind,
              onChanged: (v) => setState(() => kind = v),
            ),
            SegmentedPills<_ReturnKind>(
              semanticLabel: 'Credit note only',
              options: const [PillOption(_ReturnKind.creditOnly, 'Credit note only')],
              selected: kind,
              onChanged: (v) => setState(() => kind = v),
            ),
          ],
        ),
        Text(
          switch (kind) {
            _ReturnKind.later =>
              'Stock leaves inventory now. What you owe doesn’t change until the stockist gives the credit — less on a bill, a credit note, fresh stock or money back.',
            _ReturnKind.now => 'Stock leaves inventory now; their credit note lowers what you owe. Expired batches can be returned.',
            _ReturnKind.creditOnly => 'A credit from the stockist with no stock going back (rate difference, scheme, damage claim).',
          },
          style: AppType.caption,
        ),
        FieldGrid(
          minColumnWidth: 200,
          children: [
            PurchaseDateField(label: 'Date', value: date, onChanged: (v) => setState(() => date = v)),
            AppTextField(
              fieldKey: const ValueKey('ret-ref'),
              label: kind == _ReturnKind.later ? 'Your reference' : 'Credit note no.',
              hint: kind == _ReturnKind.later ? 'Optional — the debit note no. is given on saving' : 'As on their note',
              value: reference,
              error: errors['ref'],
              onChanged: (v) => setState(() => reference = v),
            ),
            if (kind != _ReturnKind.later)
              AppTextField(
                fieldKey: const ValueKey('ret-amount'),
                label: 'Credit amount (₹)',
                hint: '0.00',
                value: amount,
                error: errors['amount'],
                keyboardType: _moneyKb,
                inputFormatters: _money,
                onChanged: (v) => setState(() => amount = v),
              ),
            AppTextField(label: 'Note', hint: 'Optional', value: note, onChanged: (v) => setState(() => note = v)),
          ],
        ),
        if (_stock) ...[
          for (final (i, l) in lines.indexed)
            _ReturnLineRow(
              key: ValueKey('ret-line-${l.key}'),
              index: i,
              line: l,
              errors: errors,
              now: now,
              onChanged: () => setState(() {}),
              onBatchPicked: () {
                setState(() {});
                _fillRate(l);
              },
              onRemove: () => setState(() => lines.remove(l)),
            ),
          ProductPicker(fieldKey: const ValueKey('ret-add'), label: 'Add medicine to return', onPicked: (p) => setState(() => lines.add(_ReturnDraft(p)))),
          if (lines.isNotEmpty)
            Text(
              'Value at purchase rate: ${formatInr(total)}',
              key: const ValueKey('ret-total'),
              style: AppType.bodyStrong.copyWith(fontFeatures: AppType.tabular),
            ),
        ],
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: AppSpace.gap10,
          children: [
            if (_stock)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Checkbox(
                    key: const ValueKey('ret-print'),
                    value: printNote,
                    semanticLabel: 'Print the debit note after saving',
                    onChanged: (v) => setState(() => printNote = v ?? false),
                  ),
                  GestureDetector(
                    onTap: () => setState(() => printNote = !printNote),
                    child: Text('Print debit note', style: AppType.small),
                  ),
                ],
              ),
            AppButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
            AppButton(
              key: const ValueKey('ret-save'),
              label: saving ? 'Saving…' : (_stock ? 'Save return' : 'Save credit note'),
              onPressed: saving ? null : _save,
            ),
          ],
        ),
      ],
    );
  }
}

class _ReturnLineRow extends ConsumerWidget {
  const _ReturnLineRow({
    super.key,
    required this.index,
    required this.line,
    required this.errors,
    required this.now,
    required this.onChanged,
    required this.onBatchPicked,
    required this.onRemove,
  });

  final int index;
  final _ReturnDraft line;
  final Map<String, String> errors;
  final DateTime now;
  final VoidCallback onChanged;
  final VoidCallback onBatchPicked;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final batches = [
      for (final b in ref.watch(productBatchesProvider(line.product.id)).value ?? const <StockBatch>[])
        if (b.qty > 0) b,
    ];
    final chosen = batches.where((b) => b.id == line.batchId).firstOrNull;
    final unitNoun = line.product.sellsLoose ? PackNouns.of(line.product.category).unit : PackNouns.of(line.product.category).pack;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.border),
        borderRadius: const BorderRadius.all(Radius.circular(12)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(line.product.name, style: AppType.bodyStrong, overflow: TextOverflow.ellipsis),
              ),
              if (line.value.value > 0)
                Text(formatInr(line.value), style: AppType.small.copyWith(fontFeatures: AppType.tabular, color: AppColors.textSecondary)),
              IconButton(
                tooltip: 'Remove ${line.product.name}',
                onPressed: onRemove,
                icon: const Icon(Icons.delete_outline_rounded, size: 20, color: AppColors.textMuted),
              ),
            ],
          ),
          if (batches.isEmpty)
            Text('No batch of this medicine has stock to return.', style: AppType.caption.copyWith(color: StatusTone.warning.colors.fg))
          else
            FieldGrid(
              minColumnWidth: 180,
              children: [
                AppDropdown<int?>(
                  label: 'Batch',
                  labelAbove: true,
                  value: line.batchId,
                  semanticLabel: 'Batch',
                  options: [
                    const DropdownOption(null, 'Pick a batch'),
                    for (final b in batches)
                      DropdownOption(
                        b.id,
                        '${b.batchNo} · exp ${formatExpiry(b.expiry)}${isExpired(b.expiry, now) ? ' (expired)' : ''} · '
                        '${formatPackQty(b.qty, line.product.packSize, line.product.category)} in stock',
                      ),
                  ],
                  onChanged: (v) {
                    line.batchId = v;
                    onBatchPicked();
                  },
                ),
                AppTextField(
                  fieldKey: ValueKey('ret-qty-$index'),
                  label: line.product.sellsLoose
                      ? (chosen == null
                          ? 'Qty (${PackNouns.of(line.product.category).units})'
                          : 'Qty in ${PackNouns.of(line.product.category).units} (max ${chosen.qty})')
                      : (chosen == null ? 'Qty' : 'Qty (max ${chosen.qty})'),
                  hint: '0',
                  value: line.qty,
                  error: errors['${line.key}-qty'] ?? errors['${line.key}-batch'],
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  onChanged: (v) {
                    line.qty = v;
                    onChanged();
                  },
                ),
                AppTextField(
                  fieldKey: ValueKey('ret-rate-$index'),
                  label: 'Rate per $unitNoun (₹)',
                  hint: 'Purchase rate',
                  value: line.rate,
                  error: errors['${line.key}-rate'],
                  keyboardType: _moneyKb,
                  inputFormatters: _money,
                  onChanged: (v) {
                    line.rate = v;
                    onChanged();
                  },
                ),
              ],
            ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Credit received for a return (SPEC §4.8)

Future<bool?> showSettleReturnDialog(BuildContext context, {required int ledgerId, required int supplierId, required String supplierName, required Paise value, required String returnedOn}) =>
    showAppDialog<bool>(
      context,
      maxWidth: 640,
      topPadding: 40,
      builder: (_) => SettleReturnDialog(ledgerId: ledgerId, supplierId: supplierId, supplierName: supplierName, value: value, returnedOn: returnedOn),
    );

class SettleReturnDialog extends ConsumerStatefulWidget {
  const SettleReturnDialog({
    super.key,
    required this.ledgerId,
    required this.supplierId,
    required this.supplierName,
    required this.value,
    required this.returnedOn,
  });

  final int ledgerId;
  final int supplierId;
  final String supplierName;
  final Paise value;
  final String returnedOn;

  @override
  ConsumerState<SettleReturnDialog> createState() => _SettleReturnDialogState();
}

class _SettleReturnDialogState extends ConsumerState<SettleReturnDialog> {
  SettleMode mode = SettleMode.creditNote;
  late String date = _today(ref);
  late String amount = widget.value.value > 0 ? widget.value.toInputString() : '';
  String reference = '', note = '', payMode = 'Cash';
  int? receiptId;
  Map<String, String> errors = const {};
  bool saving = false;

  Future<void> _save() async {
    final a = Paise.tryParse(amount);
    final e = <String, String>{
      if (a == null || a.value <= 0) 'amount': 'Amount credited',
      if (mode == SettleMode.creditNote && reference.trim().isEmpty) 'ref': 'Their credit note no.',
      if (mode == SettleMode.lessOnBill && receiptId == null) 'receipt': 'Pick the bill',
    };
    setState(() => errors = e);
    if (e.isNotEmpty) return;
    setState(() => saving = true);
    try {
      await ref.read(guardedActionsProvider).settleSupplierReturn(
            widget.ledgerId,
            mode: mode,
            amount: a!,
            date: date,
            reference: reference,
            payMode: mode == SettleMode.refund ? payMode : null,
            receiptId: receiptId,
            note: note,
          );
      ref.read(toastsProvider.notifier).show('Return settled · ${mode.short} · ${formatInr(a)}');
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = Paise.tryParse(amount);
    final short = a == null ? Paise.zero : shortBy(widget.value, a);
    final receipts = mode == SettleMode.lessOnBill ? ref.watch(supplierReceiptsProvider(widget.supplierId)).value ?? const <SupplierReceipt>[] : const <SupplierReceipt>[];
    return AppDialogPanel(
      semanticLabel: 'Credit received',
      children: [
        PurchaseDialogHeader(
          title: 'Credit received',
          subtitle: '${widget.supplierName} · return of ${dayLabel(widget.returnedOn)}${widget.value.value > 0 ? ' · value ${formatInr(widget.value)}' : ''}',
        ),
        Text('How did ${widget.supplierName} give the credit?', style: AppType.label),
        Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.sm,
          children: [
            SegmentedPills<SettleMode>(
              key: const ValueKey('settle-mode'),
              semanticLabel: 'Credit given as',
              options: const [PillOption(SettleMode.creditNote, 'Credit note'), PillOption(SettleMode.lessOnBill, 'Less on a bill')],
              selected: mode,
              onChanged: (v) => setState(() => mode = v),
            ),
            SegmentedPills<SettleMode>(
              semanticLabel: 'Credit given as',
              options: const [PillOption(SettleMode.replaced, 'Replacement stock'), PillOption(SettleMode.refund, 'Cash / UPI back')],
              selected: mode,
              onChanged: (v) => setState(() => mode = v),
            ),
          ],
        ),
        Text(
          switch (mode) {
            SettleMode.creditNote => 'Their credit note lowers what you owe.',
            SettleMode.lessOnBill => 'They took it off a bill. That bill was entered as printed, so what you owe doesn’t change again.',
            SettleMode.replaced => 'Fresh stock instead of money — receive it as usual (e.g. as free qty). What you owe doesn’t change.',
            SettleMode.refund => 'They paid it back. Cash counts in the day close. What you owe doesn’t change.',
          },
          style: AppType.caption,
        ),
        FieldGrid(
          minColumnWidth: 200,
          children: [
            PurchaseDateField(label: 'Date', value: date, onChanged: (v) => setState(() => date = v)),
            AppTextField(
              fieldKey: const ValueKey('settle-amount'),
              label: 'Amount credited (₹)',
              hint: '0.00',
              value: amount,
              error: errors['amount'],
              helper: short.value > 0 ? '${formatInr(short)} less than the value' : null,
              keyboardType: _moneyKb,
              inputFormatters: _money,
              onChanged: (v) => setState(() => amount = v),
            ),
            if (mode == SettleMode.creditNote)
              AppTextField(
                fieldKey: const ValueKey('settle-ref'),
                label: 'Credit note no.',
                hint: 'As on their note',
                value: reference,
                error: errors['ref'],
                onChanged: (v) => setState(() => reference = v),
              ),
            if (mode == SettleMode.lessOnBill)
              AppDropdown<int?>(
                label: 'Bill it was taken off',
                labelAbove: true,
                semanticLabel: 'Bill it was taken off',
                value: receiptId,
                options: [
                  const DropdownOption(null, 'Pick the bill'),
                  for (final r in receipts) DropdownOption(r.id, '${r.invoiceNo} · ${dayLabel(r.receivedDate)} · ${formatInr(r.billTotal)}'),
                ],
                onChanged: (v) => setState(() => receiptId = v),
              ),
            if (mode == SettleMode.refund)
              AppDropdown<String>(
                label: 'Paid back in',
                labelAbove: true,
                semanticLabel: 'Paid back in',
                value: payMode,
                options: [for (final m in refundModes) DropdownOption(m, m)],
                onChanged: (v) => setState(() => payMode = v),
              ),
            AppTextField(label: 'Note', hint: 'Optional', value: note, onChanged: (v) => setState(() => note = v)),
          ],
        ),
        if (errors['receipt'] != null) Text(errors['receipt']!, style: AppType.caption.copyWith(color: StatusTone.danger.colors.fg)),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: AppSpace.gap10,
          children: [
            AppButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
            AppButton(key: const ValueKey('settle-save'), label: saving ? 'Saving…' : 'Save', onPressed: saving ? null : _save),
          ],
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Statement

class StatementDialog extends ConsumerStatefulWidget {
  const StatementDialog({super.key, required this.supplierId});

  final int supplierId;

  @override
  ConsumerState<StatementDialog> createState() => _StatementDialogState();
}

class _StatementDialogState extends ConsumerState<StatementDialog> {
  final List<StatementCursor> cursors = [];
  bool exporting = false;

  // Reconciliation against the stockist's statement (SPEC §4.8).
  bool reconciling = false;
  late String recDate = _today(ref);
  String theirBalance = '';

  Future<void> _tick(StatementRow r, bool on) async {
    try {
      await ref.read(guardedActionsProvider).setReconciled([r.id], on: on ? recDate : null);
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    }
  }

  Widget _reconcilePanel(int sid) {
    final s = ref.watch(reconcileSummaryProvider((sid, recDate))).value;
    final theirs = Paise.tryParse(theirBalance);
    Widget line(String label, String value, {Key? key, Color? color, bool strong = false}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: AppType.small)),
          Text(
            value,
            key: key,
            style: (strong ? AppType.smallStrong : AppType.small).copyWith(fontFeatures: AppType.tabular, color: color),
          ),
        ],
      ),
    );
    final unexplained = s == null || theirs == null ? null : s.unexplained(theirs);
    return AppCard(
      key: const ValueKey('reconcile-panel'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Match against their statement', style: AppType.bodyStrong),
          Text('Tick each entry that is also on their statement. Ticks only mark entries; amounts don’t change.', style: AppType.caption),
          const SizedBox(height: AppSpace.md),
          FieldGrid(
            minColumnWidth: 200,
            children: [
              PurchaseDateField(
                fieldKey: const ValueKey('rec-date'),
                label: 'Their statement date',
                value: recDate,
                onChanged: (v) => setState(() => recDate = v),
              ),
              AppTextField(
                fieldKey: const ValueKey('rec-balance'),
                label: 'Their closing balance (₹)',
                hint: 'What they say you owe',
                value: theirBalance,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                onChanged: (v) => setState(() => theirBalance = v),
              ),
            ],
          ),
          if (s != null) ...[
            const SizedBox(height: AppSpace.md),
            line('Our balance on ${dayLabel(recDate)}', formatInr(s.balance), key: const ValueKey('rec-ours')),
            if (theirs != null) ...[
              line('Their balance', formatInr(theirs)),
              line('Difference', formatInr(s.difference(theirs)), key: const ValueKey('rec-diff'), strong: true),
            ],
            line(
              '${formatCount(s.untickedCount)} ${s.untickedCount == 1 ? 'entry' : 'entries'} not ticked',
              formatInr(s.untickedNet),
              key: const ValueKey('rec-unticked'),
            ),
            if (unexplained != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpace.sm),
                child: Text(
                  unexplained.value == 0
                      ? s.untickedCount == 0
                          ? 'Matches their statement.'
                          : 'The difference is the entries not ticked — they may not have them yet.'
                      : '${formatInr(unexplained)} not explained by the unticked entries — something on their statement is missing here or has a different amount.',
                  key: const ValueKey('rec-verdict'),
                  style: AppType.smallStrong.copyWith(color: (unexplained.value == 0 ? StatusTone.success : StatusTone.danger).colors.fg),
                ),
              ),
          ],
        ],
      ),
    );
  }

  static const _columns = [
    GridColumn.fixed('Date', 104),
    GridColumn.fixed('Type', 110),
    GridColumn('Reference', flex: 1.4, minWidth: 150),
    GridColumn.fixed('Due', 104),
    GridColumn.fixed('Debit', 110, alignEnd: true),
    GridColumn.fixed('Credit', 110, alignEnd: true),
    GridColumn.fixed('Balance', 120, alignEnd: true),
    GridColumn.fixed('', 96, alignEnd: true),
  ];

  Future<void> _void(StatementRow r) async {
    final reason = await showAppDialog<String>(context, builder: (_) => _VoidDialog(row: r));
    if (reason == null) return;
    try {
      await ref.read(guardedActionsProvider).voidLedgerEntry(r.id, reason: reason);
      ref.read(toastsProvider.notifier).show('${r.kind.label} ${formatInr(r.amount)} voided');
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    }
  }

  Future<void> _export(SupplierDues d) async {
    setState(() => exporting = true);
    try {
      final repo = ref.read(purchasesRepositoryProvider);
      final rows = <StatementRow>[];
      StatementCursor? after;
      while (true) {
        final p = await repo.statement(widget.supplierId, after: after, limit: 500);
        rows.addAll(p.rows);
        if (!p.hasMore) break;
        after = StatementCursor(p.rows.last.date, p.rows.last.id);
      }
      final now = ref.read(nowProvider)();
      double r(Paise p) => p.value / 100; // export display only
      final table = ExportTable(
        title: 'Stockist statement',
        headerBlock: [
          ref.read(settingsProvider).name,
          'Statement — ${d.name}${d.gstin.isEmpty ? '' : ' (GSTIN ${d.gstin})'}',
          'Credit terms ${d.creditDays} days',
          'Generated ${formatDate(now)} ${formatTime(now)}',
        ],
        columns: const ['Date', 'Type', 'Reference', 'Due', 'Debit ₹', 'Credit ₹', 'Balance ₹', 'Note', 'Matched'],
        rows: [
          for (final x in rows)
            [
              x.date,
              x.typeLabel,
              [
                x.docNo,
                if (x.chequeStatus != null)
                  x.chequeText
                else ...[
                  x.reference,
                  if (x.mode != null) x.mode!,
                ],
                if (x.pending && x.estimate != null) 'value ${formatInr(x.estimate!)}',
                if (x.settled) 'credited ${formatInr(x.amount)}${x.settledOn == null ? '' : ' on ${x.settledOn}'}',
              ].where((s) => s.isNotEmpty).join(' · '),
              x.dueDate ?? '',
              x.debit.value == 0 ? '' : r(x.debit),
              x.credit.value == 0 ? '' : r(x.credit),
              r(x.balance),
              x.status == 'void' ? 'VOID: ${x.voidReason ?? ''}' : x.note,
              x.reconciledOn ?? '',
            ],
        ],
        totals: ['Balance', '', '', '', '', '', r(d.balance), '', ''],
      );
      final name = 'statement-${d.name.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-')}-${dateKey(now)}';
      String? path;
      try {
        path = await saveBytesAs('$name.xlsx', await buildXlsxInIsolate(table, sheetName: 'Statement'));
      } on Object {
        path = await saveTextAs('$name.csv', buildCsv(table));
      }
      if (path != null) ref.read(toastsProvider.notifier).show('${path.split(RegExp(r'[/\\]')).last} saved · ${rows.length} entries');
    } on Object catch (e) {
      ref.read(toastsProvider.notifier).show('Export failed: $e', warn: true);
    } finally {
      if (mounted) setState(() => exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sid = widget.supplierId;
    final d = ref.watch(supplierDuesProvider(sid)).value;
    final c = cursors.isEmpty ? null : cursors.last;
    final page = ref.watch(statementPageProvider((sid, c?.date, c?.id))).value;
    final rows = page?.rows ?? const <StatementRow>[];
    final canPay = ref.watch(canProvider(Permission.supplierPayments));
    final canStock = ref.watch(canProvider(Permission.changeStock));
    final today = dateKey(ref.watch(nowProvider)());

    Widget stat(String label, String value, {StatusTone? tone, Key? key}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: AppType.caption),
        Text(
          value,
          key: key,
          style: AppType.cardTitle.copyWith(color: tone?.colors.fg, fontFeatures: AppType.tabular),
        ),
      ],
    );

    return AppDialogPanel(
      semanticLabel: 'Stockist statement',
      children: [
        PurchaseDialogHeader(
          title: d?.name ?? 'Statement',
          subtitle: d == null ? null : ['${d.creditDays} days credit', if (d.phone.isNotEmpty) d.phone, if (d.gstin.isNotEmpty) 'GSTIN ${d.gstin}'].join(' · '),
        ),
        if (d != null)
          Wrap(
            spacing: AppSpace.xl,
            runSpacing: AppSpace.md,
            children: [
              stat('Owed', formatInr(d.balance), key: const ValueKey('stmt-balance')),
              stat('Overdue', formatInr(d.overdue), tone: d.overdue.value > 0 ? StatusTone.danger : null),
              if (d.advance.value > 0) stat('On account', formatInr(d.advance), tone: StatusTone.info),
              stat('Open bills', formatCount(d.openBills)),
              if (d.pendingReturns > 0)
                stat('Awaiting credit', formatInr(d.awaitingCredit), tone: StatusTone.warning, key: const ValueKey('stmt-awaiting')),
            ],
          ),
        Wrap(
          spacing: AppSpace.gap10,
          runSpacing: AppSpace.gap10,
          children: [
            AppButton(
              key: const ValueKey('stmt-pay'),
              label: 'Record payment',
              icon: Icons.payments_outlined,
              onPressed: canPay ? () => showPaymentDialog(context, supplierId: sid) : null,
            ),
            AppButton.secondary(
              key: const ValueKey('stmt-return'),
              label: 'Return / credit note',
              icon: Icons.assignment_return_outlined,
              onPressed: canPay ? () => showReturnDialog(context, supplierId: sid) : null,
            ),
            AppButton.secondary(
              label: 'Terms',
              icon: Icons.edit_outlined,
              onPressed: canPay && d != null ? () => showAppDialog<void>(context, builder: (_) => _TermsDialog(dues: d)) : null,
            ),
            if (d != null && !d.hasOpening)
              AppButton.secondary(
                key: const ValueKey('stmt-opening'),
                label: 'Opening balance',
                icon: Icons.history_rounded,
                onPressed: canPay ? () => showAppDialog<void>(context, builder: (_) => _OpeningDialog(supplierId: sid)) : null,
              ),
            AppButton.secondary(
              key: const ValueKey('stmt-reconcile'),
              label: reconciling ? 'Done matching' : 'Match statement',
              icon: Icons.fact_check_outlined,
              onPressed: canPay ? () => setState(() => reconciling = !reconciling) : null,
            ),
            AppButton.secondary(
              label: exporting ? 'Exporting…' : 'Export',
              icon: Icons.download_rounded,
              onPressed: exporting || d == null ? null : () => _export(d),
            ),
          ],
        ),
        if (!canStock && canPay) Text('Returning stock also needs “Change stock”.', style: AppType.caption),
        if (reconciling) _reconcilePanel(sid),
        AppCard(
          padding: EdgeInsets.zero,
          clip: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DataGrid(
                semanticLabel: 'Ledger',
                columns: _columns,
                rowCount: rows.length,
                empty: page == null ? const SizedBox(height: 80) : const EmptyState(title: 'No entries yet'),
                cells: (context, i) {
                  final r = rows[i];
                  final isVoid = r.status == 'void';
                  final dim = isVoid ? AppColors.textMuted : null;
                  final overdue = r.active && r.kind.debit && r.dueDate != null && r.dueDate!.compareTo(today) < 0 && d != null && d.overdue.value > 0;
                  return [
                    Text(dayLabel(r.date), style: AppType.small.copyWith(color: dim ?? AppColors.body)),
                    if (isVoid)
                      const StatusBadge.tag('Void', tone: StatusTone.dead)
                    else if (r.pending)
                      const StatusBadge.tag('Awaiting', tone: StatusTone.warning)
                    else
                      Text(r.kind.label, style: AppType.smallStrong),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          [
                            if (isVoid || r.pending) r.kind.label,
                            r.docNo,
                            if (r.chequeStatus != null)
                              r.chequeText
                            else ...[
                              r.reference,
                              if (r.mode != null) r.mode!,
                            ],
                            if (r.pending && r.estimate != null) 'value ${formatInr(r.estimate!)}',
                          ].where((s) => s.isNotEmpty).join(' · '),
                          style: AppType.small.copyWith(color: dim),
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (r.settled)
                          Text(
                            '${r.typeLabel.replaceFirst('Return · ', 'Settled: ')} · ${formatInr(r.amount)}'
                            '${r.estimate != null && shortBy(r.estimate!, r.amount).value > 0 ? ' (${formatInr(shortBy(r.estimate!, r.amount))} less)' : ''}',
                            style: AppType.caption.copyWith(color: StatusTone.success.colors.fg),
                            overflow: TextOverflow.ellipsis,
                          ),
                        if (isVoid && r.voidReason != null)
                          Text('Void: ${r.voidReason}', style: AppType.caption, overflow: TextOverflow.ellipsis)
                        else if (r.note.isNotEmpty)
                          Text(r.note, style: AppType.caption, overflow: TextOverflow.ellipsis),
                      ],
                    ),
                    Text(
                      r.dueDate == null || !r.kind.debit ? '' : dayLabel(r.dueDate!),
                      style: AppType.small.copyWith(color: overdue ? StatusTone.danger.colors.fg : AppColors.body),
                    ),
                    Text(r.debit.value == 0 ? '' : formatInr(r.debit), style: AppType.small.copyWith(fontFeatures: AppType.tabular)),
                    Text(
                      r.credit.value == 0 ? '' : formatInr(r.credit),
                      style: AppType.small.copyWith(fontFeatures: AppType.tabular, color: StatusTone.success.colors.fg),
                    ),
                    Text(
                      formatInr(r.balance),
                      style: AppType.smallStrong.copyWith(fontFeatures: AppType.tabular, color: dim),
                    ),
                    if (reconciling)
                      r.active && r.date.compareTo(recDate) <= 0
                          ? Tooltip(
                              message: r.reconciledOn == null ? 'On their statement' : 'Matched to their statement of ${dayLabel(r.reconciledOn!)}',
                              child: Checkbox(
                                key: ValueKey('rec-${r.id}'),
                                value: r.reconciledOn != null,
                                semanticLabel: 'On their statement: ${r.kind.label} ${formatInr(r.amount)}',
                                onChanged: (v) => _tick(r, v ?? false),
                              ),
                            )
                          : const SizedBox.shrink()
                    else if (r.active && r.kind.voidable && canPay)
                      IconButton(
                        key: ValueKey('void-${r.id}'),
                        tooltip: 'Void this ${r.kind.label.toLowerCase()}',
                        onPressed: () => _void(r),
                        icon: const Icon(Icons.block_rounded, size: 18),
                      )
                    else if (r.kind == LedgerKind.stockReturn)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            key: ValueKey('stmt-dn-${r.id}'),
                            tooltip: 'Print debit note ${r.docNo}',
                            onPressed: () => ref.read(debitNotePrinterProvider).print(r.id),
                            icon: const Icon(Icons.print_outlined, size: 18),
                          ),
                          if (r.pending && canPay && d != null)
                            IconButton(
                              key: ValueKey('stmt-settle-${r.id}'),
                              tooltip: 'Credit received for this return',
                              onPressed: () => showSettleReturnDialog(
                                context,
                                ledgerId: r.id,
                                supplierId: sid,
                                supplierName: d.name,
                                value: r.estimate ?? Paise.zero,
                                returnedOn: r.date,
                              ),
                              icon: const Icon(Icons.task_alt_rounded, size: 18),
                            ),
                        ],
                      )
                    else
                      const SizedBox.shrink(),
                  ];
                },
              ),
              const Divider(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('Page ${cursors.length + 1} · oldest first', style: AppType.small.copyWith(color: AppColors.textSecondary)),
                    ),
                    PagerButton(label: '‹ Earlier', semanticLabel: 'Earlier entries', onTap: cursors.isEmpty ? null : () => setState(cursors.removeLast)),
                    const SizedBox(width: 4),
                    PagerButton(
                      label: 'Later ›',
                      semanticLabel: 'Later entries',
                      onTap: page?.hasMore ?? false ? () => setState(() => cursors.add(StatementCursor(rows.last.date, rows.last.id))) : null,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Align(
          alignment: Alignment.centerRight,
          child: AppButton.secondary(label: 'Close', onPressed: () => Navigator.of(context).pop()),
        ),
      ],
    );
  }
}

class _VoidDialog extends StatefulWidget {
  const _VoidDialog({required this.row});

  final StatementRow row;

  @override
  State<_VoidDialog> createState() => _VoidDialogState();
}

class _VoidDialogState extends State<_VoidDialog> {
  String reason = '';
  String? error;

  @override
  Widget build(BuildContext context) {
    final r = widget.row;
    return AppDialogPanel(
      semanticLabel: 'Void entry',
      children: [
        PurchaseDialogHeader(
          title: 'Void ${r.kind.label.toLowerCase()}?',
          subtitle: '${formatInr(r.amount)} on ${dayLabel(r.date)}. It stays in the statement marked void; bills it paid become due again.',
        ),
        AppTextField(
          fieldKey: const ValueKey('void-reason'),
          label: 'Reason',
          hint: 'e.g. Cheque bounced, entered twice',
          value: reason,
          autofocus: true,
          error: error,
          onChanged: (v) => setState(() => reason = v),
        ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: AppSpace.gap10,
          children: [
            AppButton.secondary(label: 'Keep', onPressed: () => Navigator.of(context).pop()),
            AppButton(
              key: const ValueKey('void-confirm'),
              label: 'Void',
              variant: AppButtonVariant.danger,
              onPressed: () {
                if (reason.trim().isEmpty) {
                  setState(() => error = 'Give a reason');
                  return;
                }
                Navigator.of(context).pop(reason.trim());
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _TermsDialog extends ConsumerStatefulWidget {
  const _TermsDialog({required this.dues});

  final SupplierDues dues;

  @override
  ConsumerState<_TermsDialog> createState() => _TermsDialogState();
}

class _TermsDialogState extends ConsumerState<_TermsDialog> {
  late String days = '${widget.dues.creditDays}';
  late String phone = widget.dues.phone;
  late String gstin = widget.dues.gstin;

  Future<void> _save() async {
    final n = int.tryParse(days);
    if (n == null) {
      ref.read(toastsProvider.notifier).show('Credit days must be a number', warn: true);
      return;
    }
    try {
      await ref.read(guardedActionsProvider).updateSupplier(widget.dues.supplierId, creditDays: n, phone: phone, gstin: gstin);
      ref.read(toastsProvider.notifier).show('${widget.dues.name} updated · new bills due in $n days');
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppDialogPanel(
      semanticLabel: 'Stockist terms',
      children: [
        PurchaseDialogHeader(title: widget.dues.name, subtitle: 'Credit days apply to bills received from now on.'),
        AppTextField(
          fieldKey: const ValueKey('terms-days'),
          label: 'Credit days',
          value: days,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          onChanged: (v) => setState(() => days = v),
        ),
        AppTextField(label: 'Phone', value: phone, keyboardType: TextInputType.phone, onChanged: (v) => setState(() => phone = v)),
        AppTextField(label: 'GSTIN', value: gstin, maxLength: 15, onChanged: (v) => setState(() => gstin = v.toUpperCase())),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: AppSpace.gap10,
          children: [
            AppButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
            AppButton(key: const ValueKey('terms-save'), label: 'Save', onPressed: _save),
          ],
        ),
      ],
    );
  }
}

class _OpeningDialog extends ConsumerStatefulWidget {
  const _OpeningDialog({required this.supplierId});

  final int supplierId;

  @override
  ConsumerState<_OpeningDialog> createState() => _OpeningDialogState();
}

class _OpeningDialogState extends ConsumerState<_OpeningDialog> {
  late String date = _today(ref);
  String amount = '';

  Future<void> _save() async {
    final a = Paise.tryParse(amount);
    if (a == null || a.value <= 0) {
      ref.read(toastsProvider.notifier).show('Enter what you owed them', warn: true);
      return;
    }
    try {
      await ref.read(guardedActionsProvider).setOpeningBalance(supplierId: widget.supplierId, date: date, amount: a);
      ref.read(toastsProvider.notifier).show('Opening balance ${formatInr(a)} set');
      if (mounted) Navigator.of(context).pop();
    } on Object catch (e) {
      toastPurchaseError(ref, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppDialogPanel(
      semanticLabel: 'Opening balance',
      children: [
        const PurchaseDialogHeader(title: 'Opening balance', subtitle: 'What you owed this stockist before using RxDesk. It is due at once.'),
        PurchaseDateField(label: 'As of', value: date, onChanged: (v) => setState(() => date = v)),
        AppTextField(
          fieldKey: const ValueKey('opening-amount'),
          label: 'Amount owed (₹)',
          value: amount,
          autofocus: true,
          keyboardType: _moneyKb,
          inputFormatters: _money,
          onChanged: (v) => setState(() => amount = v),
        ),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: AppSpace.gap10,
          children: [
            AppButton.secondary(label: 'Cancel', onPressed: () => Navigator.of(context).pop()),
            AppButton(key: const ValueKey('opening-save'), label: 'Save', onPressed: _save),
          ],
        ),
      ],
    );
  }
}
