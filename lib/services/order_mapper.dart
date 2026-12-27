import 'package:latlong2/latlong.dart';
import '../models/models.dart';

OrderStatus parseOrderStatus(String? raw) {
  switch (raw) {
    case 'pending_payment':
      return OrderStatus.pendingPayment;
    case 'pending_store':
      return OrderStatus.pendingStore;
    case 'preparing':
      return OrderStatus.preparing;
    case 'ready_for_pickup':
      return OrderStatus.readyForPickup;
    case 'on_the_way':
      return OrderStatus.onTheWay;
    case 'delivered':
      return OrderStatus.delivered;
    case 'rejected':
      return OrderStatus.rejected;
    case 'cancelled':
      return OrderStatus.cancelled;
    default:
      return OrderStatus.pendingStore;
  }
}

PaymentMethod parsePaymentMethod(String? raw) =>
    raw == 'sham_cash' ? PaymentMethod.shamCash : PaymentMethod.cashOnDelivery;

PaymentStatus parsePaymentStatus(String? raw) {
  switch (raw) {
    case 'pending_verification':
      return PaymentStatus.pendingVerification;
    case 'verified':
      return PaymentStatus.verified;
    case 'rejected':
      return PaymentStatus.rejected;
    case 'cash_collected':
      return PaymentStatus.cashCollected;
    case 'cash_pending':
    default:
      return PaymentStatus.cashPending;
  }
}

/// تحويل صف الطلب القادم من Supabase (مع order_items وpayments وsham_cash_references)
/// إلى نموذج ActiveOrder المتوافق مع واجهات التطبيق.
ActiveOrder mapServerOrderToActiveOrder(
  Map<String, dynamic> row,
  List<Restaurant> stores,
) {
  final storeId = (row['store_id'] as String?) ?? '';
  Restaurant? store;
  for (final s in stores) {
    if (s.id == storeId) {
      store = s;
      break;
    }
  }
  store ??= Restaurant(
    id: storeId,
    name: (row['store_name'] as String?) ?? 'متجر غير معروف',
    type: 'مطعم',
    category: 'عام',
    zoneId: (row['zone_id'] as String?) ?? 'damascus',
    location: const LatLng(33.5130, 36.2920),
    rating: 5.0,
    prepMinutes: (row['prep_minutes'] as num?)?.round() ?? 15,
    badge: '',
    menu: const [],
  );

  final rawItems = (row['order_items'] as List?) ?? const [];
  final items = rawItems.map((e) {
    final m = Map<String, dynamic>.from(e as Map);
    return OrderLineItem(
      menuItemId: (m['menu_item_id'] as String?) ?? '',
      nameSnapshot: (m['name_snapshot'] as String?) ?? 'صنف',
      unitPriceSnapshot: (m['unit_price_snapshot'] as num?)?.round() ?? 0,
      quantity: (m['quantity'] as num?)?.round() ?? 1,
    );
  }).toList();

  final itemsSummary = items.isEmpty
      ? 'طلب رقم ${row['order_no'] ?? ''}'
      : items.map((i) => '${i.quantity}× ${i.nameSnapshot}').join('، ');

  final paymentsRaw = row['payments'];
  Map<String, dynamic>? paymentMap;
  if (paymentsRaw is Map) {
    paymentMap = Map<String, dynamic>.from(paymentsRaw);
  } else if (paymentsRaw is List && paymentsRaw.isNotEmpty && paymentsRaw.first is Map) {
    paymentMap = Map<String, dynamic>.from(paymentsRaw.first as Map);
  }

  String paymentRef = '';
  final refRaw = paymentMap?['sham_cash_references'];
  if (refRaw is Map) {
    paymentRef = (refRaw['transfer_ref'] as String?) ?? '';
  } else if (refRaw is List && refRaw.isNotEmpty && refRaw.first is Map) {
    paymentRef = ((refRaw.first as Map)['transfer_ref'] as String?) ?? '';
  }

  final prepMins = (row['prep_minutes'] as num?)?.round() ?? store.prepMinutes;

  return ActiveOrder(
    id: row['id'] as String,
    clientRequestId: (row['client_request_id'] as String?) ?? '',
    customerName: (row['customer_name'] as String?) ??
        ((row['customer'] is Map) ? (row['customer']['full_name'] as String?) : null) ??
        'عميل',
    customerPhone: (row['customer_phone'] as String?) ??
        ((row['customer'] is Map) ? (row['customer']['phone'] as String?) : null) ??
        '',
    restaurant: store,
    customerLocation: LatLng(
      (row['delivery_lat'] as num?)?.toDouble() ?? store.location.latitude,
      (row['delivery_lng'] as num?)?.toDouble() ?? store.location.longitude,
    ),
    customerLabel: (row['delivery_label'] as String?) ?? '',
    items: items,
    itemsSummary: itemsSummary,
    customerNote: (row['customer_note'] as String?) ?? '',
    subtotal: (row['subtotal_syp'] as num?)?.round() ?? 0,
    deliveryFee: (row['delivery_fee_syp'] as num?)?.round() ?? 0,
    total: (row['total_syp'] as num?)?.round() ?? 0,
    commissionSyp: (row['commission_syp'] as num?)?.round() ?? 0,
    storeNetSyp: (row['store_net_syp'] as num?)?.round() ?? 0,
    distanceKm: (row['distance_km'] as num?)?.toDouble() ?? 0.0,
    paymentMethod: parsePaymentMethod(row['payment_method'] as String?),
    paymentStatus: parsePaymentStatus(paymentMap?['status'] as String?),
    paymentRef: paymentRef,
    rejectionReason: row['rejection_reason'] as String?,
    remainingSeconds: prepMins * 60,
    status: parseOrderStatus(row['status'] as String?),
    claimedById: row['assigned_driver_id'] as String?,
    claimedByName: row['driver_name'] as String?,
    createdAt: DateTime.tryParse((row['created_at'] as String?) ?? '') ?? DateTime.now(),
    updatedAt: DateTime.tryParse((row['updated_at'] as String?) ?? '') ?? DateTime.now(),
  );
}
