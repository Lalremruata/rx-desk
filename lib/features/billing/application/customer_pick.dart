import '../../../core/db/daos/customers_dao.dart';
import 'bill_state.dart';

/// The bill after picking an existing customer from the suggestion list
/// (SPEC §5.2): name and phone are taken; the patient no. and buyer GSTIN are
/// filled only when still blank, so nothing typed for this bill is lost. The
/// GSTIN is only used by GST-registered stores.
BillState applyPickedCustomer(BillState s, CustomerSuggestion c, {required bool gstRegistered}) => s.copyWith(
      customer: c.name,
      phone: c.phone,
      patientNo: s.patientNo.trim().isEmpty && c.patientNo.isNotEmpty ? c.patientNo : s.patientNo,
      buyerGstin: gstRegistered && s.buyerGstin.isEmpty && c.gstin.isNotEmpty ? c.gstin.toUpperCase().trim() : s.buyerGstin,
    );
