import 'package:flutter_test/flutter_test.dart';
import 'package:shamorder/models/models.dart';
import 'package:shamorder/services/app_state.dart';
import 'package:shamorder/services/auth_service.dart';
import 'package:shamorder/services/backend_repository.dart';
import 'package:shamorder/services/error_mapper.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// ملاحظة مهمة:
/// تستخدم هذه الاختبارات بدائل وهمية (Fakes) لعزل المنطق عن الشبكة،
/// ولا تُعد دليلاً على نجاح الاتصال الحي بخادم Supabase.
class _FakeRepository implements ShamOrderRepository {
  bool shouldFail = false;
  int placeOrderCalls = 0;

  @override
  Future<List<DeliveryZone>> fetchZones() async {
    if (shouldFail) throw const PostgrestException(message: 'Network error');
    return const [];
  }

  @override
  Future<List<Restaurant>> fetchActiveStores() async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchMyOrders() async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchAvailableOrdersForCourier() async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchDeliveryAddresses() async => [];

  @override
  Future<List<Map<String, dynamic>>> fetchNotifications() async => [];

  @override
  Future<void> markNotificationRead(String notificationId) async {}

  @override
  Future<Map<String, dynamic>?> fetchCart() async => null;

  @override
  Future<void> upsertCartItem({
    required String storeId,
    required String menuItemId,
    required int quantity,
    String customerNote = '',
  }) async {}

  @override
  Future<void> clearServerCart() async {}

  @override
  Future<Map<String, dynamic>?> fetchDriverBalance(String driverId) async => null;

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
  }) async {
    placeOrderCalls++;
    if (shouldFail) {
      throw const PostgrestException(message: 'sham_cash duplicate', code: '23505');
    }
    return {'order_id': 'ord-1', 'status': 'pending_store'};
  }

  @override
  Future<Map<String, dynamic>> verifyShamCashPayment({
    required String orderId,
    required bool approved,
    String reason = '',
  }) async {
    if (shouldFail) {
      throw const PostgrestException(message: 'Forbidden', code: '42501');
    }
    return {'order_id': orderId, 'status': approved ? 'pending_store' : 'rejected'};
  }

  @override
  Future<Map<String, dynamic>> storeRespondOrder({
    required String orderId,
    required bool accept,
    int? prepMinutes,
    String reason = '',
  }) async =>
      {'order_id': orderId, 'status': accept ? 'preparing' : 'rejected'};

  @override
  Future<Map<String, dynamic>> storeMarkReady(String orderId) async =>
      {'order_id': orderId, 'status': 'ready_for_pickup'};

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
  Future<void> unregisterDeviceToken(String fcmToken) async {}

  @override
  Future<Map<String, dynamic>> setDriverOnlineStatus(bool isOnline) async => {'ok': true};

  @override
  Future<Map<String, dynamic>> adminAssignDriver({required String orderId, required String driverId, String reason = 'Manual dispatch'}) async => {'ok': true};

  @override
  Future<Map<String, dynamic>> releaseOrderAssignment({required String orderId, String reason = 'Released by admin'}) async => {'ok': true};

  @override
  Future<Map<String, dynamic>> recordDriverLocation({required String orderId, required double lat, required double lng, double? accuracyMeters}) async => {'ok': true};

  @override
  Future<Map<String, dynamic>?> getOrderLatestLocation(String orderId) async => null;

  @override
  Future<List<Map<String, dynamic>>> reconcileDriverBalances() async => [];

  @override
  Future<List<Map<String, dynamic>>> reconcileStoreBalances() async => [];

  @override
  Future<Map<String, dynamic>> adminSetStoreActive({required String storeId, required bool isActive}) async => {'ok': true};

  @override
  Future<String> adminUpdateFeeRule({required String zoneId, required int baseFeeSyp, required int perKmFeeSyp, required int minFeeSyp, int? maxFeeSyp, double roadFactor = 1.25}) async => zoneId;

  @override
  Future<void> adminUpdateShamCashSettings(Map<String, dynamic> settings) async {}

  @override
  Future<void> adminUpdateDriverSettings({required String driverId, required bool allowTopup, required int maxCashLimitSyp, int maxActiveOrders = 3}) async {}

  @override
  Future<void> adminSetUserActive({required String userId, required bool isActive}) async {}

  @override
  Future<Map<String, dynamic>> uploadEmployeeIdImage({required String fileName, required List<int> bytes, required String contentType}) async => {'ok': true, 'id_card_status': 'pending'};

  @override
  Future<List<Map<String, dynamic>>> adminListEmployees() async => [];

  @override
  Future<String> adminCreateIdSignedUrl(String path) async => 'https://example.invalid/signed';

  @override
  Future<Map<String, dynamic>> adminReviewEmployeeId({required String userId, required String status, String? reason}) async => {'ok': true, 'id_card_status': status};

  @override
  Future<void> adminSetEmployeePassword({required String userId, required String newPassword}) async {}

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
  group('Auth Role Parsing', () {
    test('maps every PostgreSQL user_role enum value accurately', () {
      expect(parseUserRole('customer'), UserRole.customer);
      expect(parseUserRole('courier'), UserRole.courier);
      expect(parseUserRole('store_owner'), UserRole.storeOwner);
      expect(parseUserRole('store_employee'), UserRole.storeEmployee);
      expect(parseUserRole('accountant'), UserRole.accountant);
      expect(parseUserRole('admin'), UserRole.admin);
      expect(() => parseUserRole('superhacker'), throwsStateError);
    });
  });

  group('ErrorMapper', () {
    test('translates server, RLS, duplicate, and session errors to Arabic', () {
      expect(
        ErrorMapper.toArabicMessage(const PostgrestException(message: 'Forbidden', code: '42501')),
        contains('صلاحية'),
      );
      expect(
        ErrorMapper.toArabicMessage(const PostgrestException(message: 'sham_cash ref', code: '23505')),
        contains('شام كاش'),
      );
      expect(
        ErrorMapper.toArabicMessage(const AuthException('JWT expired')),
        contains('الجلسة'),
      );
    });
  });

  group('Remote Operations (no fake optimistic success)', () {
    test('fails loudly and records error when server rejects placeOrder', () async {
      final repo = _FakeRepository()..shouldFail = true;
      final state = AppState(repository: repo, useLocalDemo: false);

      expect(
        () => state.placeOrderRemote(
          clientRequestId: 'uuid-1',
          storeId: 'store-1',
          deliveryLat: 33.513,
          deliveryLng: 36.292,
          deliveryLabel: 'مركز دمشق',
          customerNote: '',
          paymentMethod: PaymentMethod.shamCash,
          paymentRef: '704182365',
          items: const [
            OrderLineItem(
              menuItemId: 'item-1',
              nameSnapshot: 'وجبة',
              unitPriceSnapshot: 50000,
              quantity: 1,
            ),
          ],
        ),
        throwsA(isA<PostgrestException>()),
      );
      expect(repo.placeOrderCalls, 1);
      expect(state.serverOrders, isEmpty);
    });

    test('rejects unauthorized verifyShamCashPayment cleanly', () async {
      final repo = _FakeRepository()..shouldFail = true;
      final state = AppState(repository: repo, useLocalDemo: false);

      await expectLater(
        state.verifyShamCashRemote(orderId: 'ord-1', approved: true),
        throwsA(isA<PostgrestException>()),
      );
      expect(state.lastSyncError, contains('صلاحية'));
    });

    test('syncFromBackend returns false and sets isBackendReachable=false on error', () async {
      final repo = _FakeRepository()..shouldFail = true;
      final state = AppState(repository: repo, useLocalDemo: false);

      final ok = await state.syncFromBackend();
      expect(ok, isFalse);
      expect(state.isBackendReachable, isFalse);
      expect(state.lastSyncError, isNotNull);
    });
  });
}
