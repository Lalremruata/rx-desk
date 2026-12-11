import '../utils/expiry.dart';

/// Who the report is from: printed at the top of every PDF / Excel report
/// (SPEC §5.5b). Plain data so core doesn't depend on the settings feature.
class StoreIdentity {
  const StoreIdentity({
    required this.name,
    this.addressLines = const [],
    this.phone = '',
    this.dl20b = '',
    this.dl21b = '',
    this.gstin = '',
    this.pharmacistName = '',
    this.pharmacistRegNo = '',
  });

  final String name;
  final List<String> addressLines;
  final String phone;
  final String dl20b;
  final String dl21b;

  /// Empty when the store isn't GST registered.
  final String gstin;
  final String pharmacistName;
  final String pharmacistRegNo;

  /// "D.L. No. 20B: X · 21B: Y", or '' when neither is set.
  String get licenceLine {
    final parts = [
      if (dl20b.trim().isNotEmpty) '20B: ${dl20b.trim()}',
      if (dl21b.trim().isNotEmpty) '21B: ${dl21b.trim()}',
    ];
    return parts.isEmpty ? '' : 'D.L. No. ${parts.join(' · ')}';
  }
}

/// The header block for a report: store, address, phone, licences, GSTIN,
/// title, period, filters and "Generated … by …".
List<String> reportHeaderLines(
  StoreIdentity store, {
  required String title,
  required String period,
  List<String> filters = const [],
  required DateTime generatedAt,
  String generatedBy = '',
}) {
  final address = store.addressLines.where((l) => l.trim().isNotEmpty).join(', ');
  return [
    store.name,
    if (address.isNotEmpty) address,
    if (store.phone.trim().isNotEmpty) 'Phone ${store.phone.trim()}',
    if (store.licenceLine.isNotEmpty) store.licenceLine,
    if (store.gstin.trim().isNotEmpty) 'GSTIN ${store.gstin.trim()}',
    title,
    'Period: $period',
    if (filters.isNotEmpty) 'Filters: ${filters.join(' · ')}',
    'Generated ${formatDate(generatedAt)} ${formatTime(generatedAt)}${generatedBy.trim().isEmpty ? '' : ' by ${generatedBy.trim()}'}',
  ];
}

/// The signature block under a report for the Medical Officer.
List<String> signatureLines(StoreIdentity store) {
  final who = [
    if (store.pharmacistName.trim().isNotEmpty) store.pharmacistName.trim(),
    if (store.pharmacistRegNo.trim().isNotEmpty) 'Reg. No. ${store.pharmacistRegNo.trim()}',
  ].join(' · ');
  return [
    'Pharmacist: ____________________${who.isEmpty ? '' : '  ($who)'}',
    'Medical Officer: ____________________',
    'Date: ____________________',
  ];
}
