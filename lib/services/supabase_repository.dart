import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/models.dart';
import 'backend_repository.dart';

/// تنفيذ فعلي لـ ShamOrderRepository باستخدام Supabase / PostgreSQL RPCs (v3.9 Verified).
class SupabaseShamOrderRepository implements ShamOrderRepository {
  final SupabaseClient _client;

  SupabaseShamOrderRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  static String _paymentMethodToDb(PaymentMethod method) =>
      method == PaymentMethod.shamCash ? 'sham_cash' : 'cash_on_delivery';

  @override
  Future<List<DeliveryZone>> fetchZones() async {
    final res = await _client.rpc('get_zones_with_coords');
    return (res as List<dynamic>)
        .map((raw) => DeliveryZone.fromJson(Map<String, dynamic>.from(raw as Map)))
        .toList();
  }

  @override
  Future<List<Restaurant>> fetchActiveStores() async {
    final res = await _client.rpc('get_active_stores_with_coords');
    return (res as List<dynamic>).map((raw) {
      final map = Map<String, dynamic>.from(raw as Map);
      return Restaurant.fromJson({
        ...map,
        'category': (map['category'] as String?) ?? 'عام',
      });
    }).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> fetchMyOrders() async {
    final rows = await _client
        .from('orders')
        .select(
          '*, order_items(*), order_history(*), '
          'customer:profiles!orders_customer_id_fkey(full_name, phone), '
          'payments(status, method, sham_cash_references(transfer_ref, is_verified))',
        )
        .order('created_at', ascending: false);

    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> fetchAvailableOrdersForCourier() async {
    final res = await _client.rpc('get_available_orders_for_courier');
    return (res as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> fetchDeliveryAddresses() async {
    final rows = await _client
        .from('delivery_addresses')
        .select('id, zone_id, label, address_details, is_default, created_at')
        .order('is_default', ascending: false);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> fetchNotifications() async {
    final rows = await _client
        .from('notifications')
        .select('id, type, title, body, data, is_read, created_at')
        .order('created_at', ascending: false)
        .limit(50);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<void> markNotificationRead(String notificationId) async {
    await _client.rpc(
      'mark_notification_read',
      params: {'p_notification_id': notificationId},
    );
  }

  @override
  Future<void> unregisterDeviceToken(String fcmToken) async {
    await _client.rpc(
      'unregister_device_token',
      params: {'p_fcm_token': fcmToken},
    );
  }

  @override
  Future<Map<String, dynamic>?> fetchCart() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return null;
    final row = await _client
        .from('shopping_carts')
        .select('id, store_id, customer_note, shopping_cart_items(id, menu_item_id, quantity)')
        .eq('customer_id', uid)
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  @override
  Future<void> upsertCartItem({
    required String storeId,
    required String menuItemId,
    required int quantity,
    String customerNote = '',
  }) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) {
      throw const AuthException('يجب تسجيل الدخول لحفظ السلة على الخادم.');
    }

    final existing = await _client
        .from('shopping_carts')
        .select('id, store_id')
        .eq('customer_id', uid)
        .maybeSingle();

    String cartId;
    if (existing == null) {
      final inserted = await _client
          .from('shopping_carts')
          .insert({
            'customer_id': uid,
            'store_id': storeId,
            'customer_note': customerNote,
          })
          .select('id')
          .single();
      cartId = inserted['id'] as String;
    } else if (existing['store_id'] != storeId) {
      await _client.from('shopping_cart_items').delete().eq('cart_id', existing['id'] as String);
      await _client
          .from('shopping_carts')
          .update({'store_id': storeId, 'customer_note': customerNote})
          .eq('id', existing['id'] as String);
      cartId = existing['id'] as String;
    } else {
      cartId = existing['id'] as String;
    }

    if (quantity <= 0) {
      await _client
          .from('shopping_cart_items')
          .delete()
          .eq('cart_id', cartId)
          .eq('menu_item_id', menuItemId);
    } else {
      await _client.from('shopping_cart_items').upsert(
        {
          'cart_id': cartId,
          'menu_item_id': menuItemId,
          'quantity': quantity,
        },
        onConflict: 'cart_id,menu_item_id',
      );
    }
  }

  @override
  Future<void> clearServerCart() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) return;
    await _client.from('shopping_carts').delete().eq('customer_id', uid);
  }

  @override
  Future<Map<String, dynamic>?> fetchDriverBalance(String driverId) async {
    final row = await _client
        .from('driver_balances')
        .select('driver_id, wallet_balance_syp, cash_due_syp, updated_at')
        .eq('driver_id', driverId)
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  @override
  Future<Map<String, dynamic>?> fetchStoreBalance(String storeId) async {
    final row = await _client
        .from('store_balances')
        .select('store_id, payable_balance_syp, total_earned_syp, total_commission_syp, updated_at')
        .eq('store_id', storeId)
        .maybeSingle();
    return row == null ? null : Map<String, dynamic>.from(row);
  }

  @override
  Future<Map<String, dynamic>> placeOrder({
    required String clientRequestId,
    required String storeId,
    required double deliveryLat,
    required double deliveryLng,
    required String deliveryLabel,
    required String customerNote,
    required PaymentMethod paymentMethod,
    required String paymentRef,
    String? receiptPath,
    String? deliveryAddressId,
    String deliveryDetails = '',
    required List<OrderLineItem> items,
  }) async {
    final res = await _client.rpc(
      'place_order',
      params: {
        'p_client_request_id': clientRequestId,
        'p_store_id': storeId,
        'p_delivery_lat': deliveryLat,
        'p_delivery_lng': deliveryLng,
        'p_delivery_label': deliveryLabel,
        'p_customer_note': customerNote,
        'p_payment_method': _paymentMethodToDb(paymentMethod),
        'p_payment_ref': paymentRef,
        'p_receipt_path': receiptPath,
        'p_delivery_address_id': deliveryAddressId,
        'p_delivery_details': deliveryDetails,
        'p_items': items
            .map((e) => {
                  'menu_item_id': e.menuItemId,
                  'quantity': e.quantity,
                })
            .toList(),
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> verifyShamCashPayment({
    required String orderId,
    required bool approved,
    String reason = '',
  }) async {
    final res = await _client.rpc(
      'verify_shamcash_payment',
      params: {
        'p_order_id': orderId,
        'p_approved': approved,
        'p_reason': reason,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> storeRespondOrder({
    required String orderId,
    required bool accept,
    int? prepMinutes,
    String reason = '',
  }) async {
    final res = await _client.rpc(
      'store_respond_order',
      params: {
        'p_order_id': orderId,
        'p_accept': accept,
        'p_prep_minutes': prepMinutes,
        'p_reason': reason,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> storeMarkReady(String orderId) async {
    final res = await _client.rpc(
      'store_mark_ready',
      params: {'p_order_id': orderId},
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> claimOrder(String orderId) async {
    final res = await _client.rpc(
      'claim_order',
      params: {'p_order_id': orderId},
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> completeDelivery(String orderId) async {
    final res = await _client.rpc(
      'complete_delivery',
      params: {'p_order_id': orderId},
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> cancelOrder({
    required String orderId,
    String reason = '',
  }) async {
    final res = await _client.rpc(
      'cancel_order',
      params: {
        'p_order_id': orderId,
        'p_reason': reason,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> setDriverOnlineStatus(bool isOnline) async {
    final res = await _client.rpc(
      'set_driver_online_status',
      params: {'p_is_online': isOnline},
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> adminAssignDriver({
    required String orderId,
    required String driverId,
    String reason = 'Manual dispatch',
  }) async {
    final res = await _client.rpc(
      'admin_assign_driver',
      params: {
        'p_order_id': orderId,
        'p_driver_id': driverId,
        'p_reason': reason,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> releaseOrderAssignment({
    required String orderId,
    String reason = 'Released by admin',
  }) async {
    final res = await _client.rpc(
      'release_order_assignment',
      params: {
        'p_order_id': orderId,
        'p_reason': reason,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> recordDriverLocation({
    required String orderId,
    required double lat,
    required double lng,
    double? accuracyMeters,
  }) async {
    final res = await _client.rpc(
      'record_driver_location',
      params: {
        'p_order_id': orderId,
        'p_lat': lat,
        'p_lng': lng,
        'p_accuracy': accuracyMeters,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>?> getOrderLatestLocation(String orderId) async {
    final res = await _client.rpc(
      'get_order_latest_location',
      params: {'p_order_id': orderId},
    );
    final rows = res as List<dynamic>;
    if (rows.isEmpty) return null;
    return Map<String, dynamic>.from(rows.first as Map);
  }

  @override
  Future<int> settleCourierCash({
    required String courierId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async {
    final res = await _client.rpc(
      'settle_driver_cash',
      params: {
        'p_driver_id': courierId,
        'p_amount_syp': amountSyp,
        'p_receipt_ref': receiptRef,
        'p_idempotency_key': idempotencyKey,
      },
    );
    return (res as num).round();
  }

  @override
  Future<int> topUpCourierBalance({
    required String courierId,
    required int amountSyp,
    String note = '',
    required String idempotencyKey,
  }) async {
    final res = await _client.rpc(
      'topup_driver_balance',
      params: {
        'p_driver_id': courierId,
        'p_amount_syp': amountSyp,
        'p_note': note,
        'p_idempotency_key': idempotencyKey,
      },
    );
    return (res as num).round();
  }

  @override
  Future<int> settleStoreBalance({
    required String storeId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async {
    final res = await _client.rpc(
      'settle_store_balance',
      params: {
        'p_store_id': storeId,
        'p_amount_syp': amountSyp,
        'p_receipt_ref': receiptRef,
        'p_idempotency_key': idempotencyKey,
      },
    );
    return (res as num).round();
  }

  @override
  Future<List<Map<String, dynamic>>> reconcileDriverBalances() async {
    final res = await _client.rpc('reconcile_driver_balances');
    return (res as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> reconcileStoreBalances() async {
    final res = await _client.rpc('reconcile_store_balances');
    return (res as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> adminSetStoreActive({
    required String storeId,
    required bool isActive,
  }) async {
    final res = await _client.rpc(
      'admin_set_store_active',
      params: {
        'p_store_id': storeId,
        'p_is_active': isActive,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<String> adminUpdateFeeRule({
    required String zoneId,
    required int baseFeeSyp,
    required int perKmFeeSyp,
    required int minFeeSyp,
    int? maxFeeSyp,
    double roadFactor = 1.25,
  }) async {
    final res = await _client.rpc(
      'admin_update_fee_rule',
      params: {
        'p_zone_id': zoneId,
        'p_base_fee_syp': baseFeeSyp,
        'p_per_km_fee_syp': perKmFeeSyp,
        'p_min_fee_syp': minFeeSyp,
        'p_max_fee_syp': maxFeeSyp,
        'p_road_factor': roadFactor,
      },
    );
    return res as String;
  }

  @override
  Future<void> adminUpdateShamCashSettings(Map<String, dynamic> settings) async {
    await _client.rpc(
      'admin_update_shamcash_settings',
      params: {'p_settings': settings},
    );
  }

  @override
  Future<void> adminUpdateDriverSettings({
    required String driverId,
    required bool allowTopup,
    required int maxCashLimitSyp,
    int maxActiveOrders = 3,
  }) async {
    await _client.rpc(
      'admin_update_driver_settings',
      params: {
        'p_driver_id': driverId,
        'p_allow_topup': allowTopup,
        'p_max_cash_limit_syp': maxCashLimitSyp,
        'p_max_active_orders': maxActiveOrders,
      },
    );
  }

  @override
  Future<void> adminSetUserActive({
    required String userId,
    required bool isActive,
  }) async {
    await _client.rpc(
      'admin_set_user_active',
      params: {
        'p_user_id': userId,
        'p_is_active': isActive,
      },
    );
  }

  @override
  Future<Map<String, dynamic>> uploadEmployeeIdImage({
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) {
      throw const AuthException('يجب تسجيل الدخول لرفع صورة الهوية.');
    }
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final storagePath = '$uid/${DateTime.now().millisecondsSinceEpoch}_$safeName';
    await _client.storage.from('employee-ids').uploadBinary(
          storagePath,
          Uint8List.fromList(bytes),
          fileOptions: FileOptions(contentType: contentType, upsert: false),
        );
    final res = await _client.rpc(
      'record_employee_id_upload',
      params: {'p_path': storagePath},
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<List<Map<String, dynamic>>> adminListEmployees() async {
    final res = await _client.rpc('admin_list_employees');
    return (res as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<String> adminCreateIdSignedUrl(String path) async {
    return _client.storage.from('employee-ids').createSignedUrl(path, 300);
  }

  @override
  Future<Map<String, dynamic>> adminReviewEmployeeId({
    required String userId,
    required String status,
    String? reason,
  }) async {
    final res = await _client.rpc(
      'admin_review_employee_id',
      params: {
        'p_user_id': userId,
        'p_status': status,
        'p_rejection_reason': reason,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<void> adminSetEmployeePassword({
    required String userId,
    required String newPassword,
  }) async {
    final res = await _client.functions.invoke(
      'admin_set_employee_password',
      body: {
        'user_id': userId,
        'new_password': newPassword,
      },
    );
    if (res.status < 200 || res.status >= 300) {
      final errData = res.data;
      final msg = errData is Map ? (errData['error']?.toString() ?? 'فشل تغيير كلمة السر') : 'فشل تغيير كلمة السر';
      throw Exception(msg);
    }
  }

  @override
  Future<Map<String, dynamic>?> fetchShamCashSettings() async {
    final row = await _client
        .from('app_settings')
        .select('value')
        .eq('key', 'sham_cash')
        .maybeSingle();
    if (row == null || row['value'] == null) return null;
    return Map<String, dynamic>.from(row['value'] as Map);
  }

  @override
  Future<List<Map<String, dynamic>>> fetchActiveFeeRules() async {
    final rows = await _client
        .from('delivery_fee_rules')
        .select('zone_id, base_fee_syp, per_km_fee_syp, min_fee_syp, max_fee_syp, road_factor')
        .eq('is_active', true)
        .order('zone_id');
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> adminListAllStores() async {
    final rows = await _client
        .from('stores')
        .select('id, name, zone_id, type, prep_minutes, badge, commission_rate, is_open, is_active, image_url, created_at')
        .order('created_at', ascending: false);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> adminCreateStore({
    required String name,
    required String zoneId,
    required String type,
    required double lat,
    required double lng,
    int prepMinutes = 15,
    String badge = '',
    double commissionRate = 10.0,
    bool isOpen = true,
    String? imageUrl,
  }) async {
    final row = await _client
        .from('stores')
        .insert({
          'name': name.trim(),
          'zone_id': zoneId,
          'type': type,
          'location': 'SRID=4326;POINT($lng $lat)',
          'prep_minutes': prepMinutes,
          'badge': badge.trim(),
          'commission_rate': commissionRate,
          'is_open': isOpen,
          'is_active': true,
          if (imageUrl != null) 'image_url': imageUrl.trim().isEmpty ? null : imageUrl.trim(),
        })
        .select('id, name, zone_id, type, prep_minutes, badge, commission_rate, is_open, is_active, image_url')
        .single();
    return Map<String, dynamic>.from(row);
  }

  @override
  Future<Map<String, dynamic>> adminUpdateStore({
    required String storeId,
    required String name,
    required String zoneId,
    required String type,
    required double lat,
    required double lng,
    required int prepMinutes,
    required String badge,
    required double commissionRate,
    required bool isOpen,
    required bool isActive,
    String? imageUrl,
  }) async {
    final payload = <String, dynamic>{
      'name': name.trim(),
      'zone_id': zoneId,
      'type': type,
      'location': 'SRID=4326;POINT($lng $lat)',
      'prep_minutes': prepMinutes,
      'badge': badge.trim(),
      'commission_rate': commissionRate,
      'is_open': isOpen,
      'is_active': isActive,
    };
    if (imageUrl != null) {
      payload['image_url'] = imageUrl.trim().isEmpty ? null : imageUrl.trim();
    }
    final row = await _client
        .from('stores')
        .update(payload)
        .eq('id', storeId)
        .select('id, name, zone_id, type, prep_minutes, badge, commission_rate, is_open, is_active, image_url')
        .single();
    return Map<String, dynamic>.from(row);
  }

  @override
  Future<List<Map<String, dynamic>>> adminListMenuItems(String storeId) async {
    final rows = await _client
        .from('menu_items')
        .select('id, store_id, name, description, price_syp, is_available, is_archived, image_url')
        .eq('store_id', storeId)
        .eq('is_archived', false)
        .order('created_at', ascending: true);
    return (rows as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<Map<String, dynamic>> adminCreateMenuItem({
    required String storeId,
    required String name,
    required String description,
    required int priceSyp,
    bool isAvailable = true,
    String? imageUrl,
  }) async {
    final row = await _client
        .from('menu_items')
        .insert({
          'store_id': storeId,
          'name': name.trim(),
          'description': description.trim(),
          'price_syp': priceSyp,
          'is_available': isAvailable,
          'is_archived': false,
          if (imageUrl != null) 'image_url': imageUrl.trim().isEmpty ? null : imageUrl.trim(),
        })
        .select('id, store_id, name, description, price_syp, is_available, is_archived, image_url')
        .single();
    return Map<String, dynamic>.from(row);
  }

  @override
  Future<Map<String, dynamic>> adminUpdateMenuItem({
    required String menuItemId,
    required String name,
    required String description,
    required int priceSyp,
    required bool isAvailable,
    String? imageUrl,
  }) async {
    final payload = <String, dynamic>{
      'name': name.trim(),
      'description': description.trim(),
      'price_syp': priceSyp,
      'is_available': isAvailable,
    };
    if (imageUrl != null) {
      payload['image_url'] = imageUrl.trim().isEmpty ? null : imageUrl.trim();
    }
    final row = await _client
        .from('menu_items')
        .update(payload)
        .eq('id', menuItemId)
        .select('id, store_id, name, description, price_syp, is_available, is_archived, image_url')
        .single();
    return Map<String, dynamic>.from(row);
  }

  @override
  Future<Map<String, dynamic>> adminCreateEmployee({
    required String fullName,
    required String phone,
    required String email,
    required String password,
    required String role,
  }) async {
    final res = await _client.functions.invoke(
      'admin_create_employee',
      body: {
        'full_name': fullName.trim(),
        'phone': phone.trim(),
        'email': email.trim(),
        'password': password,
        'role': role,
      },
    );
    if (res.status < 200 || res.status >= 300) {
      final errData = res.data;
      final msg = errData is Map
          ? (errData['error']?.toString() ?? 'فشل إنشاء حساب الموظف')
          : 'فشل إنشاء حساب الموظف';
      throw Exception(msg);
    }
    return Map<String, dynamic>.from(res.data as Map);
  }

  @override
  Future<Map<String, dynamic>> setStaffDutyStatus(bool isOnDuty) async {
    final res = await _client.rpc(
      'set_staff_duty_status',
      params: {'p_on_duty': isOnDuty},
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<Map<String, dynamic>> recordStaffLocation({
    required double lat,
    required double lng,
    double? accuracyMeters,
  }) async {
    final res = await _client.rpc(
      'record_staff_location',
      params: {
        'p_lat': lat,
        'p_lng': lng,
        'p_accuracy': accuracyMeters,
      },
    );
    return Map<String, dynamic>.from(res as Map);
  }

  @override
  Future<List<Map<String, dynamic>>> adminGetStaffLocations() async {
    final res = await _client.rpc('admin_get_staff_locations');
    return (res as List<dynamic>)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  @override
  Future<String> adminUploadShamCashQr({
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async {
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final storagePath =
        'shamcash_qr/${DateTime.now().millisecondsSinceEpoch}_$safeName';
    await _client.storage.from('public-assets').uploadBinary(
          storagePath,
          Uint8List.fromList(bytes),
          fileOptions: FileOptions(contentType: contentType, upsert: true),
        );
    return _client.storage.from('public-assets').getPublicUrl(storagePath);
  }

  @override
  Future<String> adminUploadCatalogImage({
    required String folder,
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async {
    final safeFolder = folder.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final safeName = fileName.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final storagePath =
        '$safeFolder/${DateTime.now().millisecondsSinceEpoch}_$safeName';
    await _client.storage.from('menu-images').uploadBinary(
          storagePath,
          Uint8List.fromList(bytes),
          fileOptions: FileOptions(contentType: contentType, upsert: true),
        );
    return _client.storage.from('menu-images').getPublicUrl(storagePath);
  }
}
