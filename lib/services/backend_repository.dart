import '../models/models.dart';

/// عقد المستودع (Repository Contract) للربط الكامل مع Supabase / PostgreSQL (v3.9 Verified).
abstract class ShamOrderRepository {
  Future<List<DeliveryZone>> fetchZones();
  Future<List<Restaurant>> fetchActiveStores();
  Future<List<Map<String, dynamic>>> fetchMyOrders();
  Future<List<Map<String, dynamic>>> fetchAvailableOrdersForCourier();
  Future<List<Map<String, dynamic>>> fetchDeliveryAddresses();
  Future<List<Map<String, dynamic>>> fetchNotifications();
  Future<void> markNotificationRead(String notificationId);
  Future<void> unregisterDeviceToken(String fcmToken);

  // Server-backed cart
  Future<Map<String, dynamic>?> fetchCart();
  Future<void> upsertCartItem({
    required String storeId,
    required String menuItemId,
    required int quantity,
    String customerNote = '',
  });
  Future<void> clearServerCart();

  // Read-only balances (scoped by RLS)
  Future<Map<String, dynamic>?> fetchDriverBalance(String driverId);
  Future<Map<String, dynamic>?> fetchStoreBalance(String storeId);

  // Order lifecycle RPCs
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
  });

  Future<Map<String, dynamic>> verifyShamCashPayment({
    required String orderId,
    required bool approved,
    String reason = '',
  });

  Future<Map<String, dynamic>> storeRespondOrder({
    required String orderId,
    required bool accept,
    int? prepMinutes,
    String reason = '',
  });

  Future<Map<String, dynamic>> storeMarkReady(String orderId);
  Future<Map<String, dynamic>> claimOrder(String orderId);
  Future<Map<String, dynamic>> completeDelivery(String orderId);

  Future<Map<String, dynamic>> cancelOrder({
    required String orderId,
    String reason = '',
  });

  // Driver status, dispatch & live GPS (M6, M8)
  Future<Map<String, dynamic>> setDriverOnlineStatus(bool isOnline);
  Future<Map<String, dynamic>> adminAssignDriver({
    required String orderId,
    required String driverId,
    String reason = 'Manual dispatch',
  });
  Future<Map<String, dynamic>> releaseOrderAssignment({
    required String orderId,
    String reason = 'Released by admin',
  });
  Future<Map<String, dynamic>> recordDriverLocation({
    required String orderId,
    required double lat,
    required double lng,
    double? accuracyMeters,
  });
  Future<Map<String, dynamic>?> getOrderLatestLocation(String orderId);

  // Financial settlements & reconciliation (M7)
  Future<int> settleCourierCash({
    required String courierId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  });

  Future<int> topUpCourierBalance({
    required String courierId,
    required int amountSyp,
    String note = '',
    required String idempotencyKey,
  });

  Future<int> settleStoreBalance({
    required String storeId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  });

  Future<List<Map<String, dynamic>>> reconcileDriverBalances();
  Future<List<Map<String, dynamic>>> reconcileStoreBalances();

  // Admin management RPCs (M10)
  Future<Map<String, dynamic>> adminSetStoreActive({
    required String storeId,
    required bool isActive,
  });
  Future<String> adminUpdateFeeRule({
    required String zoneId,
    required int baseFeeSyp,
    required int perKmFeeSyp,
    required int minFeeSyp,
    int? maxFeeSyp,
    double roadFactor = 1.25,
  });
  Future<void> adminUpdateShamCashSettings(Map<String, dynamic> settings);
  Future<void> adminUpdateDriverSettings({
    required String driverId,
    required bool allowTopup,
    required int maxCashLimitSyp,
    int maxActiveOrders = 3,
  });
  Future<void> adminSetUserActive({
    required String userId,
    required bool isActive,
  });

  // Employee ID verification & admin password management (v4.0)
  Future<Map<String, dynamic>> uploadEmployeeIdImage({
    required String fileName,
    required List<int> bytes,
    required String contentType,
  });
  Future<List<Map<String, dynamic>>> adminListEmployees();
  Future<String> adminCreateIdSignedUrl(String path);
  Future<Map<String, dynamic>> adminReviewEmployeeId({
    required String userId,
    required String status,
    String? reason,
  });
  Future<void> adminSetEmployeePassword({
    required String userId,
    required String newPassword,
  });

  // Settings & admin catalog management (v4.1)
  Future<Map<String, dynamic>?> fetchShamCashSettings();
  Future<List<Map<String, dynamic>>> fetchActiveFeeRules();
  Future<List<Map<String, dynamic>>> adminListAllStores();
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
  });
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
  });
  Future<List<Map<String, dynamic>>> adminListMenuItems(String storeId);
  Future<Map<String, dynamic>> adminCreateMenuItem({
    required String storeId,
    required String name,
    required String description,
    required int priceSyp,
    bool isAvailable = true,
    String? imageUrl,
  });
  Future<Map<String, dynamic>> adminUpdateMenuItem({
    required String menuItemId,
    required String name,
    required String description,
    required int priceSyp,
    required bool isAvailable,
    String? imageUrl,
  });
  Future<Map<String, dynamic>> adminCreateEmployee({
    required String fullName,
    required String phone,
    required String email,
    required String password,
    required String role,
  });

  // Staff live location tracking (v4.2)
  Future<Map<String, dynamic>> setStaffDutyStatus(bool isOnDuty);
  Future<Map<String, dynamic>> recordStaffLocation({
    required double lat,
    required double lng,
    double? accuracyMeters,
  });
  Future<List<Map<String, dynamic>>> adminGetStaffLocations();

  // ShamCash QR image upload (v5.0)
  Future<String> adminUploadShamCashQr({
    required String fileName,
    required List<int> bytes,
    required String contentType,
  });

  // Catalog image upload (stores & menu items, v9.0)
  Future<String> adminUploadCatalogImage({
    required String folder,
    required String fileName,
    required List<int> bytes,
    required String contentType,
  });
}
