import 'package:flutter_test/flutter_test.dart';
import 'package:rx_desk/core/db/daos/customers_dao.dart';
import 'package:rx_desk/features/billing/application/bill_state.dart';
import 'package:rx_desk/features/billing/application/customer_pick.dart';

/// Picking an existing customer on the bill (SPEC §5.2).
void main() {
  const mawii = CustomerSuggestion(id: 1, name: 'Mawii Ralte', phone: '9862012345', patientNo: 'OPD/2231', gstin: '15aaacm1234f1z5');

  test('fills name, phone, patient no. and GSTIN on a blank bill', () {
    final s = applyPickedCustomer(const BillState(customer: 'maw'), mawii, gstRegistered: true);
    expect((s.customer, s.phone, s.patientNo, s.buyerGstin), ('Mawii Ralte', '9862012345', 'OPD/2231', '15AAACM1234F1Z5'));
  });

  test('keeps a patient no. and GSTIN already typed for this bill', () {
    final s = applyPickedCustomer(const BillState(patientNo: 'IP/77', buyerGstin: '15ZZZZZ9999Z1Z9'), mawii, gstRegistered: true);
    expect((s.patientNo, s.buyerGstin), ('IP/77', '15ZZZZZ9999Z1Z9'));
  });

  test('no GSTIN for a store not registered for GST', () {
    final s = applyPickedCustomer(const BillState(), mawii, gstRegistered: false);
    expect(s.buyerGstin, '');
    expect(s.patientNo, 'OPD/2231');
  });

  test('a customer with no remembered patient no. leaves the field blank', () {
    final s = applyPickedCustomer(const BillState(), const CustomerSuggestion(id: 2, name: 'Esther', phone: '9800000001'), gstRegistered: true);
    expect((s.customer, s.patientNo), ('Esther', ''));
  });
}
