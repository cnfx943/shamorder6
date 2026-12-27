import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shamorder/models/models.dart';
import 'package:shamorder/services/app_state.dart';
import 'package:shamorder/services/backend_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// ملاحظة شفافية:
/// هذه الاختبارات تتحقق من ربط الشاشات بدوال *Remote ومنع النجاح المحلي الوهمي عند فشل الخادم.
/// لا تُعد بديلاً عن اختبار حي ضد مشروع Supabase فعلي.
class _FailingRepo implements ShamOrderRepository {
  PostgrestException _err(String msg) => PostgrestException(message: msg, code: '42501');

  @override
  Future<List<DeliveryZone>> fetchZones() async => throw _err('offline');
  @override
  Future<List<Restaurant>> fetchActiveStores() async => throw _err('offline');
  @override
  Future<List<Map<String, dynamic>>> fetchMyOrders() async => throw _err('offline');
  @override
  Future<List<Map<String, dynamic>>> fetchAvailableOrdersForCourier() async => throw _err('offline');
  @override
  Future<List<Map<String, dynamic>>> fetchDeliveryAddresses() async => throw _err('offline');
  @override
  Future<List<Map<String, dynamic>>> fetchNotifications() async => throw _err('offline');
  @override
  Future<void> markNotificationRead(String notificationId) async => throw _err('offline');
  @override
  Future<Map<String, dynamic>?> fetchCart() async => throw _err('offline');
  @override
  Future<void> upsertCartItem({
    required String storeId,
    required String menuItemId,
    required int quantity,
    String customerNote = '',
  }) async =>
      throw _err('offline');
  @override
  Future<void> clearServerCart() async => throw _err('offline');
  @override
  Future<Map<String, dynamic>?> fetchDriverBalance(String driverId) async => throw _err('offline');
  @override
  Future<Map<String, dynamic>?> fetchStoreBalance(String storeId) async => throw _err('offline');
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
      throw _err('server rejected placeOrder');
  @override
  Future<Map<String, dynamic>> verifyShamCashPayment({
    required String orderId,
    required bool approved,
    String reason = '',
  }) async =>
      throw _err('forbidden verifyShamCash');
  @override
  Future<Map<String, dynamic>> storeRespondOrder({
    required String orderId,
    required bool accept,
    int? prepMinutes,
    String reason = '',
  }) async =>
      throw _err('forbidden storeRespond');
  @override
  Future<Map<String, dynamic>> storeMarkReady(String orderId) async =>
      throw _err('forbidden markReady');
  @override
  Future<Map<String, dynamic>> claimOrder(String orderId) async =>
      throw _err('claim failed');
  @override
  Future<Map<String, dynamic>> completeDelivery(String orderId) async =>
      throw _err('complete failed');
  @override
  Future<Map<String, dynamic>> cancelOrder({
    required String orderId,
    String reason = '',
  }) async =>
      throw _err('cancel failed');
  @override
  Future<int> settleCourierCash({
    required String courierId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async =>
      throw _err('settle cash failed');
  @override
  Future<int> topUpCourierBalance({
    required String courierId,
    required int amountSyp,
    String note = '',
    required String idempotencyKey,
  }) async =>
      throw _err('topup failed');
  @override
  Future<int> settleStoreBalance({
    required String storeId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async =>
      throw _err('store settle failed');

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
  group('UI Remote Wiring Verification (v3.5)', () {
    test('screens reference *Remote methods for all production order & financial flows', () {
      final cartSrc = File('lib/screens/cart_screen.dart').readAsStringSync();
      final trackSrc = File('lib/screens/tracking_screen.dart').readAsStringSync();
      final settingsSrc = File('lib/screens/settings_screen.dart').readAsStringSync();

      expect(cartSrc, contains('placeOrderRemote'));
      expect(trackSrc, contains('cancelOrderRemote'));
      expect(trackSrc, contains('ليست تتبع GPS حقيقي'));

      expect(settingsSrc, contains('claimOrderRemote'));
      expect(settingsSrc, contains('completeDeliveryRemote'));
      expect(settingsSrc, contains('verifyShamCashRemote'));
      expect(settingsSrc, contains('storeRespondOrderRemote'));
      expect(settingsSrc, contains('storeMarkReadyRemote'));
      expect(settingsSrc, contains('adminReviewEmployeeIdRemote'));
      // ملاحظة: settleDriverCashRemote و topUpDriverBalanceRemote مختبرتان أدناه على مستوى AppState،
      // لكن أزرارهما لم تُربط بعد داخل settings_screen.dart.
    });

    test('server failure never produces fake local success on core remote mutations', () async {
      final state = AppState(repository: _FailingRepo(), useLocalDemo: false);

      await expectLater(state.claimOrderRemote('ord-1'), throwsA(isA<PostgrestException>()));
      await expectLater(state.completeDeliveryRemote('ord-1'), throwsA(isA<PostgrestException>()));
      await expectLater(state.cancelOrderRemote(orderId: 'ord-1'), throwsA(isA<PostgrestException>()));
      await expectLater(
        state.verifyShamCashRemote(orderId: 'ord-1', approved: true),
        throwsA(isA<PostgrestException>()),
      );
      await expectLater(
        state.settleDriverCashRemote(
          courierId: 'd-1',
          amountSyp: 50000,
          receiptRef: 'R1',
          idempotencyKey: '00000000-0000-4000-8000-000000000001',
        ),
        throwsA(isA<PostgrestException>()),
      );
      await expectLater(
        state.topUpDriverBalanceRemote(
          courierId: 'd-1',
          amountSyp: 50000,
          idempotencyKey: '00000000-0000-4000-8000-000000000002',
        ),
        throwsA(isA<PostgrestException>()),
      );

      expect(state.orders, isEmpty);
      expect(state.serverOrders, isEmpty);
      expect(state.ledger, isEmpty);
    });
  });
}
