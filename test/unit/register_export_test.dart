import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/report_models.dart';
import 'package:rx_desk/core/money/paise.dart';
import 'package:rx_desk/core/reports/report_header.dart';
import 'package:rx_desk/features/sales_register/application/register_export.dart';

void main() {
  test('Schedule H register export has a Patient no. column', () {
    RegisterLine line(String? patientNo) => RegisterLine(
          id: 1,
          invoiceId: 1,
          saleDate: '2026-11-09',
          createdAt: DateTime.utc(2026, 11, 9, 5).millisecondsSinceEpoch,
          billNo: 'INV/26-27/00001',
          customer: 'Esther',
          doctor: 'Dr. K. Lalnunmawii',
          patientNo: patientNo,
          medicine: 'Amoxicillin 500 mg Capsule',
          salt: 'Amoxicillin 500 mg',
          maker: 'Cipla',
          schedule: 'H',
          hsn: '3004',
          batchNo: 'AMX0942',
          qty: 10,
          mrp: const Paise(9850),
          discount: Paise.zero,
          taxable: const Paise(8795),
          gstRate: 12,
          net: const Paise(9850),
          payment: 'Cash',
          sortValue: 0,
        );
    final t = registerExportTable(
      filter: const RegisterFilter(from: '2026-11-01', to: '2026-11-30', schedule: ScheduleFilter.rx),
      totals: const RegisterTotals(lines: 2, bills: 2, units: 20),
      lines: [line('OPD-24518'), line(null)],
      groups: const [],
      store: const StoreIdentity(name: 'Zion Medicos'),
      rangeLabel: 'Nov 2026',
      generatedAt: DateTime(2026, 11, 30),
    );
    expect(t.columns, ['Date', 'Time', 'Bill no', 'Patient', 'Patient no.', 'Doctor', 'Medicine', 'Schedule', 'Batch', 'Qty']);
    expect(t.rows.map((r) => r[4]), ['OPD-24518', '']);
    expect(t.rows.every((r) => r.length == t.columns.length), isTrue);
    expect(t.totals, hasLength(t.columns.length));
  });
}
