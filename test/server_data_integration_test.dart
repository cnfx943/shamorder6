import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:shamorder/models/models.dart';
import 'package:shamorder/services/app_state.dart';
import 'package:shamorder/services/auth_service.dart';
import 'package:shamorder/services/backend_repository.dart';
import 'package:shamorder/services/order_mapper.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _InMemoryServerRepo implements ShamOrderRepository {
  bool rejectNext = false;
  List<Map<String, dynamic>> orders = [];
  Map<String, dynamic>? cart;

  final Restaurant _store = Restaurant(
    id: 'store-1',
    name: 'مطعم الشام',
    type: 'مطعم',
    category: 'مشاوي',
    zoneId: 'damascus',
    location: const LatLng(33.5130, 36.2920),
    rating: 4.8,
    prepMinutes: 20,
    badge: '',
    menu: const [
      MenuItem(id: 'm1', name: 'شاورما دجاج', description: '', priceSyp: 48000),
    ],
  );

  @override
  Future<List<DeliveryZone>> fetchZones() async => const [];

  @override
  Future<List<Restaurant>> fetchActiveStores() async => [_store];

  @override
  Future<List<Map<String, dynamic>>> fetchMyOrders() async => List.of(orders);

  @override
  Future<List<Map<String, dynamic>>> fetchAvailableOrdersForCourier() async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchDeliveryAddresses() async => [
        {'id': 'addr-1', 'label': 'المنزل', 'zone_id': 'mezzeh'},
      ];

  @override
  Future<List<Map<String, dynamic>>> fetchNotifications() async => [
        {'id': 'n1', 'title': 'تحديث', 'is_read': false},
      ];

  @override
  Future<void> markNotificationRead(String notificationId) async {}

  @override
  Future<Map<String, dynamic>?> fetchCart() async => cart;

  @override
  Future<void> upsertCartItem({
    required String storeId,
    required String menuItemId,
    required int quantity,
    String customerNote = '',
  }) async {
    if (rejectNext) throw const PostgrestException(message: 'Forbidden', code: '42501');
    if (quantity <= 0) {
      cart = null;
    } else {
      cart = {
        'id': 'cart-1',
        'store_id': storeId,
        'shopping_cart_items': [
          {'id': 'ci-1', 'menu_item_id': menuItemId, 'quantity': quantity},
        ],
      };
    }
  }

  @override
  Future<void> clearServerCart() async {
    cart = null;
  }

  @override
  Future<Map<String, dynamic>?> fetchDriverBalance(String driverId) async =>
      {'driver_id': driverId, 'wallet_balance_syp': 50000, 'cash_due_syp': 0};

  @override
  Future<Map<String, dynamic>?> fetchStoreBalance(String storeId) async => null;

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
  }) async =>
      {'order_id': 'ord-10', 'status': 'pending_store'};

  @override
  Future<Map<String, dynamic>> verifyShamCashPayment({
    required String orderId,
    required bool approved,
    String reason = '',
  }) async {
    if (rejectNext) throw const PostgrestException(message: 'Forbidden', code: '42501');
    orders[0]['status'] = approved ? 'pending_store' : 'rejected';
    return {'order_id': orderId, 'status': orders[0]['status']};
  }

  @override
  Future<Map<String, dynamic>> storeRespondOrder({
    required String orderId,
    required bool accept,
    int? prepMinutes,
    String reason = '',
  }) async {
    if (rejectNext) throw const PostgrestException(message: 'Forbidden', code: '42501');
    orders[0]['status'] = accept ? 'preparing' : 'rejected';
    return {'order_id': orderId, 'status': orders[0]['status']};
  }

  @override
  Future<Map<String, dynamic>> storeMarkReady(String orderId) async {
    if (rejectNext) throw const PostgrestException(message: 'Forbidden', code: '42501');
    orders[0]['status'] = 'ready_for_pickup';
    return {'order_id': orderId, 'status': 'ready_for_pickup'};
  }

  @override
  Future<Map<String, dynamic>> claimOrder(String orderId) async =>
      {'order_id': orderId, 'status': 'on_the_way'};

  @override
  Future<Map<String, dynamic>> completeDelivery(String orderId) async =>
      {'order_id': orderId, 'status': 'delivered'};

  @override
  Future<Map<String, dynamic>> cancelOrder({
    required String orderId,
    String reason = '',
  }) async =>
      {'order_id': orderId, 'status': 'cancelled'};

  @override
  Future<int> settleCourierCash({
    required String courierId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async =>
      0;

  @override
  Future<int> topUpCourierBalance({
    required String courierId,
    required int amountSyp,
    String note = '',
    required String idempotencyKey,
  }) async =>
      amountSyp;

  @override
  Future<int> settleStoreBalance({
    required String storeId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async =>
      0;

  @override
  Future<Map<String, dynamic>?> fetchShamCashSettings() async => null;

  @override
  Future<List<Map<String, dynamic>>> fetchActiveFeeRules() async => const [];

  @override
  Future<List<Map<String, dynamic>>> adminListAllStores() async => const [];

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
  }) async =>
      const {};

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
  }) async =>
      const {};

  @override
  Future<List<Map<String, dynamic>>> adminListMenuItems(String storeId) async =>
      const [];

  @override
  Future<Map<String, dynamic>> adminCreateMenuItem({
    required String storeId,
    required String name,
    required String description,
    required int priceSyp,
    bool isAvailable = true,
    String? imageUrl,
  }) async =>
      const {};

  @override
  Future<Map<String, dynamic>> adminUpdateMenuItem({
    required String menuItemId,
    required String name,
    required String description,
    required int priceSyp,
    required bool isAvailable,
    String? imageUrl,
  }) async =>
      const {};

  @override
  Future<Map<String, dynamic>> adminCreateEmployee({
    required String fullName,
    required String phone,
    required String email,
    required String password,
    required String role,
  }) async =>
      const {};

  @override
  Future<Map<String, dynamic>> setStaffDutyStatus(bool isOnDuty) async =>
      const {};

  @override
  Future<Map<String, dynamic>> recordStaffLocation({
    required double lat,
    required double lng,
    double? accuracyMeters,
  }) async =>
      const {};

  @override
  Future<List<Map<String, dynamic>>> adminGetStaffLocations() async =>
      const [];

  @override
  Future<String> adminUploadShamCashQr({
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async =>
      'https://example.invalid/qr.png';

  @override
  Future<String> adminUploadCatalogImage({
    required String folder,
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async =>
      'https://example.invalid/$folder/$fileName';
}




void main() {
  group('Server Data Integration (v3.6)', () {
    test('maps Supabase order rows into ActiveOrder and hydrates UI list', () async {
      final repo = _InMemoryServerRepo()
        ..orders = [
          {
            'id': 'ord-99',
            'order_no': 99,
            'client_request_id': 'req-99',
            'store_id': 'store-1',
            'zone_id': 'damascus',
            'delivery_label': 'المزة',
            'distance_km': 2.5,
            'subtotal_syp': 48000,
            'delivery_fee_syp': 10000,
            'total_syp': 58000,
            'status': 'pending_store',
            'payment_method': 'sham_cash',
            'payments': {
              'status': 'verified',
              'sham_cash_references': {'transfer_ref': '704199999'},
            },
            'order_items': [
              {
                'menu_item_id': 'm1',
                'name_snapshot': 'شاورما دجاج',
                'unit_price_snapshot': 48000,
                'quantity': 1,
              },
            ],
          },
        ];

      final state = AppState(repository: repo, useLocalDemo: false);
      state.setAuthenticatedProfile(const UserProfile(
        id: 'u1',
        phone: '+963944112233',
        fullName: 'زبون',
        role: UserRole.customer,
        isActive: true,
      ));

      expect(await state.loadAuthenticatedData(), isTrue);
      expect(state.orders.length, 1);
      expect(state.orders.first.id, 'ord-99');
      expect(state.orders.first.paymentRef, '704199999');
      expect(state.orders.first.status, OrderStatus.pendingStore);

      // Update status after store accept RPC
      await state.storeRespondOrderRemote(orderId: 'ord-99', accept: true, prepMinutes: 25);
      expect(state.orders.first.status, OrderStatus.preparing);

      // Mark ready RPC
      await state.storeMarkReadyRemote('ord-99');
      expect(state.orders.first.status, OrderStatus.readyForPickup);
    });

    test('does not mutate local cart when server rejects addToCartRemote', () async {
      final repo = _InMemoryServerRepo()..rejectNext = true;
      final state = AppState(repository: repo, useLocalDemo: false);
      await state.syncFromBackend();

      await expectLater(
        state.addToCartRemote(state.restaurants.first, state.restaurants.first.menu.first),
        throwsA(isA<PostgrestException>()),
      );
      expect(state.cart, isEmpty);
    });

    test('signOut clears all user-scoped data so users never mix', () async {
      final repo = _InMemoryServerRepo()
        ..orders = [
          {
            'id': 'ord-u1',
            'store_id': 'store-1',
            'zone_id': 'damascus',
            'delivery_label': 'دمشق',
            'distance_km': 1.0,
            'subtotal_syp': 48000,
            'delivery_fee_syp': 5000,
            'total_syp': 53000,
            'status': 'pending_store',
            'payment_method': 'cash_on_delivery',
            'order_items': [],
          },
        ];
      final state = AppState(repository: repo, useLocalDemo: false);
      state.setAuthenticatedProfile(const UserProfile(
        id: 'u1',
        phone: '+963944112233',
        fullName: 'مستخدم 1',
        role: UserRole.customer,
        isActive: true,
      ));
      await state.loadAuthenticatedData();
      expect(state.orders, isNotEmpty);
      expect(state.serverAddresses, isNotEmpty);

      await state.signOut();
      expect(state.currentProfile, isNull);
      expect(state.orders, isEmpty);
      expect(state.serverOrders, isEmpty);
      expect(state.serverAddresses, isEmpty);
      expect(state.serverNotifications, isEmpty);
      expect(state.cart, isEmpty);
    });

    test('OrderMapper handles missing nested fields safely', () {
      final mapped = mapServerOrderToActiveOrder(
        {'id': 'ord-min', 'status': 'delivered', 'total_syp': 10000},
        const [],
      );
      expect(mapped.status, OrderStatus.delivered);
      expect(mapped.total, 10000);
    });
  });
}
