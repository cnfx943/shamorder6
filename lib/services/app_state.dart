import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import '../config/app_config.dart';
import '../data/damascus_data.dart';
import '../models/models.dart';
import 'auth_service.dart';
import 'backend_repository.dart';
import 'delivery_calculator.dart';
import 'error_mapper.dart';
import 'order_mapper.dart';

/// حالة التطبيق المركزية (v3.4).
/// تفصل بين العمليات المؤكدة من الخادم (async `*Remote`) والوضع التجريبي المحلي
/// الذي يُعطّل افتراضياً ويُمنع برمجياً في نسخة الإنتاج (kReleaseMode).
class AppState extends ChangeNotifier {
  final ShamOrderRepository? repository;
  final AuthService? authService;
  final DeliveryCalculator calculator = DeliveryCalculator();

  // الهوية الموثوقة المحمّلة حصرياً من الخادم بعد المصادقة
  UserProfile? currentProfile;

  // حالة الاتصال الفعلي بالخادم (لا تعتمد على connectivity_plus وحده)
  bool isSyncing = false;
  bool isBackendReachable = false;
  String? lastSyncError;

  // البيانات المحمّلة من Supabase (مقيّدة بـ RLS حسب دور المستخدم)
  final List<Map<String, dynamic>> serverOrders = [];
  final List<Map<String, dynamic>> serverAvailableCourierOrders = [];
  final List<Map<String, dynamic>> serverAddresses = [];
  final List<Map<String, dynamic>> serverNotifications = [];
  final List<Map<String, dynamic>> serverEmployees = [];
  final List<Map<String, dynamic>> serverAdminStores = [];
  final List<Map<String, dynamic>> serverFeeRules = [];
  final List<Map<String, dynamic>> serverStaffLocations = [];
  bool isOnDuty = false;
  Map<String, dynamic>? serverCart;
  Map<String, dynamic>? serverDriverBalance;

  // إعدادات حساب شام كاش — تُحمَّل في الإنتاج من جدول app_settings على الخادم
  String shamCashHolder;
  String shamCashCode;
  String shamCashQrUrl = '';

  final List<DeliveryZone> zones;
  final List<Restaurant> restaurants;
  final List<EmployeeAccount> employees;
  final List<ActiveOrder> orders;
  final List<CartItem> cart = [];
  final List<WalletLedgerEntry> ledger = [];
  final List<AuditLogEntry> auditLogs = [];

  final Set<String> _processedIdempotencyKeys = <String>{};

  int _nextOrderSeq = 2043;
  int _nextLedgerSeq = 1;
  int _nextAuditSeq = 1;

  AppState({
    this.repository,
    this.authService,
    bool? useLocalDemo,
  })  : zones = List.of(damascusZones),
        shamCashHolder = (!kReleaseMode && (useLocalDemo ?? AppConfig.enableLocalDemo))
            ? 'شام أوردر (بيانات تجريبية محلية)'
            : 'لم يُضبط بعد من لوحة الإدارة',
        shamCashCode = (!kReleaseMode && (useLocalDemo ?? AppConfig.enableLocalDemo))
            ? 'DEMO-LOCAL-ONLY'
            : '',
        restaurants = (!kReleaseMode && (useLocalDemo ?? AppConfig.enableLocalDemo))
            ? buildInitialRestaurants()
            : <Restaurant>[],
        employees = (!kReleaseMode && (useLocalDemo ?? AppConfig.enableLocalDemo))
            ? [
                EmployeeAccount(
                  id: 'e1',
                  name: 'سامر العلي',
                  phone: '+963944112233',
                  role: 'مندوب دمشق',
                  balanceSyp: 150000,
                  cashDueSyp: 0,
                  allowTopUp: true,
                ),
                EmployeeAccount(
                  id: 'e2',
                  name: 'رامي حسن',
                  phone: '+963933556677',
                  role: 'مندوب ريف دمشق',
                  balanceSyp: 45000,
                  cashDueSyp: 107000,
                  allowTopUp: false,
                ),
              ]
            : <EmployeeAccount>[],
        orders = <ActiveOrder>[] {
    final allowDemo = !kReleaseMode && (useLocalDemo ?? AppConfig.enableLocalDemo);
    if (allowDemo && restaurants.length >= 3) {
      orders.addAll([
        ActiveOrder(
          id: '#SH-2041',
          clientRequestId: 'demo-req-2041',
          customerName: 'محمد الشامي (طلب تجريبي)',
          customerPhone: '+963944001122',
          restaurant: restaurants[0],
          customerLocation: const LatLng(33.5018, 36.2550),
          customerLabel: 'المزة',
          itemsSummary: '2× وجبة شاورما دجاج سوبر',
          customerNote: 'ثوم زيادة وبدون مخلل',
          subtotal: 96000,
          deliveryFee: 10000,
          total: 106000,
          distanceKm: 3.4,
          paymentMethod: PaymentMethod.shamCash,
          paymentStatus: PaymentStatus.pendingVerification,
          paymentRef: '704182365',
          remainingSeconds: 22 * 60,
          status: OrderStatus.pendingPayment,
        ),
        ActiveOrder(
          id: '#SH-2042',
          clientRequestId: 'demo-req-2042',
          customerName: 'ليلى حسن (طلب تجريبي)',
          customerPhone: '+963933887766',
          restaurant: restaurants[2],
          customerLocation: const LatLng(33.4833, 36.3500),
          customerLabel: 'جرمانا',
          itemsSummary: '1× بيتزا بيبروني كبيرة',
          subtotal: 95000,
          deliveryFee: 12000,
          total: 107000,
          distanceKm: 4.1,
          paymentMethod: PaymentMethod.cashOnDelivery,
          paymentStatus: PaymentStatus.cashPending,
          paymentRef: '',
          remainingSeconds: 24 * 60,
          status: OrderStatus.readyForPickup,
        ),
      ]);
    }
  }

  // ============== AUTH & SERVER SYNC ==============
  void setAuthenticatedProfile(UserProfile profile) {
    currentProfile = profile;
    notifyListeners();
  }

  Future<void> signOut() async {
    try {
      // Best effort: never leave a stale "on duty" flag / live location
      // behind on the server when a staff member logs out.
      if (isOnDuty && repository != null) {
        try {
          await repository!.setStaffDutyStatus(false);
        } catch (_) {}
      }
      await authService?.signOut();
    } finally {
      currentProfile = null;
      serverOrders.clear();
      serverAvailableCourierOrders.clear();
      serverAddresses.clear();
      serverNotifications.clear();
      serverEmployees.clear();
      serverAdminStores.clear();
      serverFeeRules.clear();
      serverStaffLocations.clear();
      isOnDuty = false;
      serverCart = null;
      serverDriverBalance = null;
      if (repository != null) {
        orders.clear();
      }
      cart.clear();
      _processedIdempotencyKeys.clear();
      notifyListeners();
    }
  }

  Future<bool> syncFromBackend() async {
    final repo = repository;
    if (repo == null) {
      isBackendReachable = false;
      lastSyncError = 'الخادم (Supabase) غير مُعدّ في AppConfig.';
      notifyListeners();
      return false;
    }

    isSyncing = true;
    lastSyncError = null;
    notifyListeners();
    try {
      final fetchedZones = await repo.fetchZones();
      final fetchedStores = await repo.fetchActiveStores();
      if (fetchedZones.isNotEmpty) {
        zones
          ..clear()
          ..addAll(fetchedZones);
      }
      restaurants
        ..clear()
        ..addAll(fetchedStores);
      try {
        final sc = await repo.fetchShamCashSettings();
        if (sc != null) {
          final holder = (sc['holder_name'] as String?) ?? '';
          final code = (sc['account_code'] as String?) ?? '';
          if (holder.isNotEmpty) shamCashHolder = holder;
          shamCashCode = code;
          shamCashQrUrl = (sc['qr_url'] as String?) ?? '';
        }
      } catch (_) {}
      isBackendReachable = true;
      return true;
    } catch (e) {
      isBackendReachable = false;
      lastSyncError = ErrorMapper.toArabicMessage(e);
      return false;
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  Future<bool> loadAuthenticatedData() async {
    final repo = repository;
    final profile = currentProfile;
    if (repo == null || profile == null) {
      lastSyncError = 'يجب تسجيل الدخول وربط الخادم أولاً.';
      notifyListeners();
      return false;
    }

    isSyncing = true;
    lastSyncError = null;
    notifyListeners();
    try {
      final okCatalog = await syncFromBackend();
      if (!okCatalog) return false;

      final fetchedOrders = await repo.fetchMyOrders();
      serverOrders
        ..clear()
        ..addAll(fetchedOrders);
      orders
        ..clear()
        ..addAll(
          fetchedOrders.map((row) => mapServerOrderToActiveOrder(row, restaurants)),
        );

      final fetchedNotifs = await repo.fetchNotifications();
      serverNotifications
        ..clear()
        ..addAll(fetchedNotifs);

      if (profile.role == UserRole.customer) {
        final fetchedAddrs = await repo.fetchDeliveryAddresses();
        serverAddresses
          ..clear()
          ..addAll(fetchedAddrs);
        serverCart = await repo.fetchCart();
        _hydrateCartFromServer();
      } else if (profile.role == UserRole.courier) {
        final avail = await repo.fetchAvailableOrdersForCourier();
        serverAvailableCourierOrders
          ..clear()
          ..addAll(avail);
        serverDriverBalance = await repo.fetchDriverBalance(profile.id);
      } else if (profile.role == UserRole.admin) {
        final emps = await repo.adminListEmployees();
        serverEmployees
          ..clear()
          ..addAll(emps);
        final allStores = await repo.adminListAllStores();
        serverAdminStores
          ..clear()
          ..addAll(allStores);
        final feeRules = await repo.fetchActiveFeeRules();
        serverFeeRules
          ..clear()
          ..addAll(feeRules);
      }
      return true;
    } catch (e) {
      lastSyncError = ErrorMapper.toArabicMessage(e);
      return false;
    } finally {
      isSyncing = false;
      notifyListeners();
    }
  }

  // ============== SERVER-CONFIRMED RPC OPERATIONS ==============
  /// لا تغيّر هذه الدوال الحالة المحلية على أنها نهائية قبل نجاح تأكيد الخادم.
  Future<Map<String, dynamic>> _runRemote(
    Future<Map<String, dynamic>> Function(ShamOrderRepository repo) op, {
    bool reloadOrdersAfter = true,
  }) async {
    final repo = repository;
    if (repo == null) {
      throw StateError('الخادم (Supabase) غير مُعدّ. تعذر تنفيذ العملية.');
    }
    lastSyncError = null;
    try {
      final result = await op(repo);
      if (reloadOrdersAfter && currentProfile != null) {
        await loadAuthenticatedData();
      }
      return result;
    } catch (e) {
      lastSyncError = ErrorMapper.toArabicMessage(e);
      notifyListeners();
      rethrow;
    }
  }

  Future<Map<String, dynamic>> placeOrderRemote({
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
  }) =>
      _runRemote((repo) async {
        final res = await repo.placeOrder(
          clientRequestId: clientRequestId,
          storeId: storeId,
          deliveryLat: deliveryLat,
          deliveryLng: deliveryLng,
          deliveryLabel: deliveryLabel,
          customerNote: customerNote,
          paymentMethod: paymentMethod,
          paymentRef: paymentRef,
          receiptPath: receiptPath,
          deliveryAddressId: deliveryAddressId,
          deliveryDetails: deliveryDetails,
          items: items,
        );
        await repo.clearServerCart();
        cart.clear();
        return res;
      });

  Future<Map<String, dynamic>> verifyShamCashRemote({
    required String orderId,
    required bool approved,
    String reason = '',
  }) =>
      _runRemote((repo) => repo.verifyShamCashPayment(
            orderId: orderId,
            approved: approved,
            reason: reason,
          ));

  Future<Map<String, dynamic>> storeRespondOrderRemote({
    required String orderId,
    required bool accept,
    int? prepMinutes,
    String reason = '',
  }) =>
      _runRemote((repo) => repo.storeRespondOrder(
            orderId: orderId,
            accept: accept,
            prepMinutes: prepMinutes,
            reason: reason,
          ));

  Future<Map<String, dynamic>> storeMarkReadyRemote(String orderId) =>
      _runRemote((repo) => repo.storeMarkReady(orderId));

  Future<Map<String, dynamic>> claimOrderRemote(String orderId) =>
      _runRemote((repo) => repo.claimOrder(orderId));

  Future<Map<String, dynamic>> completeDeliveryRemote(String orderId) =>
      _runRemote((repo) => repo.completeDelivery(orderId));

  Future<Map<String, dynamic>> cancelOrderRemote({
    required String orderId,
    String reason = '',
  }) =>
      _runRemote((repo) => repo.cancelOrder(orderId: orderId, reason: reason));

  Future<int> settleDriverCashRemote({
    required String courierId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    return repo.settleCourierCash(
      courierId: courierId,
      amountSyp: amountSyp,
      receiptRef: receiptRef,
      idempotencyKey: idempotencyKey,
    );
  }

  Future<int> topUpDriverBalanceRemote({
    required String courierId,
    required int amountSyp,
    String note = '',
    required String idempotencyKey,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    return repo.topUpCourierBalance(
      courierId: courierId,
      amountSyp: amountSyp,
      note: note,
      idempotencyKey: idempotencyKey,
    );
  }

  Future<int> settleStoreBalanceRemote({
    required String storeId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    return repo.settleStoreBalance(
      storeId: storeId,
      amountSyp: amountSyp,
      receiptRef: receiptRef,
      idempotencyKey: idempotencyKey,
    );
  }

  void _hydrateCartFromServer() {
    cart.clear();
    final sc = serverCart;
    if (sc == null) return;
    final storeId = sc['store_id'] as String?;
    if (storeId == null) return;
    final rest = findRestaurant(storeId);
    if (rest == null) return;
    final items = (sc['shopping_cart_items'] as List?) ?? const [];
    for (final raw in items) {
      if (raw is! Map) continue;
      final menuItemId = raw['menu_item_id'] as String?;
      final qty = (raw['quantity'] as num?)?.round() ?? 0;
      if (menuItemId == null || qty <= 0) continue;
      MenuItem? found;
      for (final m in rest.menu) {
        if (m.id == menuItemId) {
          found = m;
          break;
        }
      }
      if (found != null) {
        cart.add(CartItem(restaurant: rest, item: found, quantity: qty));
      }
    }
  }

  /// إضافة صنف للسلة على الخادم أولاً — لا تعديل محلي قبل تأكيد الخادم.
  Future<void> addToCartRemote(Restaurant rest, MenuItem item) async {
    final repo = repository;
    if (repo == null) {
      if (!kReleaseMode && AppConfig.enableLocalDemo) {
        addToCart(rest, item, clearIfDifferent: true);
        return;
      }
      throw StateError('الخادم (Supabase) غير مُعدّ. تعذر تحديث السلة.');
    }
    int nextQty = 1;
    if (cart.isNotEmpty && cart.first.restaurant.id == rest.id) {
      for (final c in cart) {
        if (c.item.id == item.id) {
          nextQty = c.quantity + 1;
          break;
        }
      }
    }
    await repo.upsertCartItem(
      storeId: rest.id,
      menuItemId: item.id,
      quantity: nextQty,
    );
    serverCart = await repo.fetchCart();
    _hydrateCartFromServer();
    notifyListeners();
  }

  Future<void> decrementCartItemRemote(Restaurant rest, MenuItem item) async {
    final repo = repository;
    if (repo == null) {
      if (!kReleaseMode && AppConfig.enableLocalDemo) {
        decrementCartItem(item.id);
        return;
      }
      throw StateError('الخادم (Supabase) غير مُعدّ. تعذر تحديث السلة.');
    }
    int currentQty = 0;
    for (final c in cart) {
      if (c.item.id == item.id) {
        currentQty = c.quantity;
        break;
      }
    }
    final nextQty = currentQty - 1;
    await repo.upsertCartItem(
      storeId: rest.id,
      menuItemId: item.id,
      quantity: nextQty < 0 ? 0 : nextQty,
    );
    serverCart = await repo.fetchCart();
    _hydrateCartFromServer();
    notifyListeners();
  }

  Future<void> removeFromCartRemote(Restaurant rest, String menuItemId) async {
    final repo = repository;
    if (repo == null) {
      if (!kReleaseMode && AppConfig.enableLocalDemo) {
        removeFromCart(menuItemId);
        return;
      }
      throw StateError('الخادم (Supabase) غير مُعدّ. تعذر حذف الصنف من السلة.');
    }
    await repo.upsertCartItem(
      storeId: rest.id,
      menuItemId: menuItemId,
      quantity: 0,
    );
    serverCart = await repo.fetchCart();
    _hydrateCartFromServer();
    notifyListeners();
  }

  Future<void> clearCartRemote() async {
    final repo = repository;
    if (repo == null) {
      if (!kReleaseMode && AppConfig.enableLocalDemo) {
        clearCart();
        return;
      }
      throw StateError('الخادم (Supabase) غير مُعدّ. تعذر تفريغ السلة.');
    }
    await repo.clearServerCart();
    serverCart = null;
    cart.clear();
    notifyListeners();
  }

  // ============== EMPLOYEE ID & ADMIN PASSWORD (v4.0) ==============
  Future<Map<String, dynamic>> uploadEmployeeIdRemote({
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    final res = await repo.uploadEmployeeIdImage(
      fileName: fileName,
      bytes: bytes,
      contentType: contentType,
    );
    final refreshed = await authService?.loadCurrentProfile();
    if (refreshed != null) {
      currentProfile = refreshed;
    }
    notifyListeners();
    return res;
  }

  Future<String> adminGetEmployeeIdSignedUrl(String path) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    return repo.adminCreateIdSignedUrl(path);
  }

  Future<Map<String, dynamic>> adminReviewEmployeeIdRemote({
    required String userId,
    required String status,
    String? reason,
  }) =>
      _runRemote(
        (repo) => repo.adminReviewEmployeeId(
          userId: userId,
          status: status,
          reason: reason,
        ),
      );

  Future<void> adminSetEmployeePasswordRemote({
    required String userId,
    required String newPassword,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    await repo.adminSetEmployeePassword(
      userId: userId,
      newPassword: newPassword,
    );
  }

  Future<Map<String, dynamic>> adminCreateEmployeeRemote({
    required String fullName,
    required String phone,
    required String email,
    required String password,
    required String role,
  }) =>
      _runRemote(
        (repo) => repo.adminCreateEmployee(
          fullName: fullName,
          phone: phone,
          email: email,
          password: password,
          role: role,
        ),
      );

  Future<Map<String, dynamic>> adminCreateStoreRemote({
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
  }) =>
      _runRemote(
        (repo) => repo.adminCreateStore(
          name: name,
          zoneId: zoneId,
          type: type,
          lat: lat,
          lng: lng,
          prepMinutes: prepMinutes,
          badge: badge,
          commissionRate: commissionRate,
          isOpen: isOpen,
          imageUrl: imageUrl,
        ),
      );

  Future<Map<String, dynamic>> adminUpdateStoreRemote({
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
  }) =>
      _runRemote(
        (repo) => repo.adminUpdateStore(
          storeId: storeId,
          name: name,
          zoneId: zoneId,
          type: type,
          lat: lat,
          lng: lng,
          prepMinutes: prepMinutes,
          badge: badge,
          commissionRate: commissionRate,
          isOpen: isOpen,
          isActive: isActive,
          imageUrl: imageUrl,
        ),
      );

  Future<Map<String, dynamic>> adminSetStoreActiveRemote({
    required String storeId,
    required bool isActive,
  }) =>
      _runRemote(
        (repo) => repo.adminSetStoreActive(
          storeId: storeId,
          isActive: isActive,
        ),
      );

  Future<List<Map<String, dynamic>>> adminListMenuItemsRemote(
    String storeId,
  ) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    return repo.adminListMenuItems(storeId);
  }

  Future<Map<String, dynamic>> adminCreateMenuItemRemote({
    required String storeId,
    required String name,
    required String description,
    required int priceSyp,
    bool isAvailable = true,
    String? imageUrl,
  }) =>
      _runRemote(
        (repo) => repo.adminCreateMenuItem(
          storeId: storeId,
          name: name,
          description: description,
          priceSyp: priceSyp,
          isAvailable: isAvailable,
          imageUrl: imageUrl,
        ),
      );

  Future<Map<String, dynamic>> adminUpdateMenuItemRemote({
    required String menuItemId,
    required String name,
    required String description,
    required int priceSyp,
    required bool isAvailable,
    String? imageUrl,
  }) =>
      _runRemote(
        (repo) => repo.adminUpdateMenuItem(
          menuItemId: menuItemId,
          name: name,
          description: description,
          priceSyp: priceSyp,
          isAvailable: isAvailable,
          imageUrl: imageUrl,
        ),
      );

  Future<String> adminUploadShamCashQrRemote({
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    return repo.adminUploadShamCashQr(
      fileName: fileName,
      bytes: bytes,
      contentType: contentType,
    );
  }

  Future<String> adminUploadCatalogImageRemote({
    required String folder,
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    return repo.adminUploadCatalogImage(
      folder: folder,
      fileName: fileName,
      bytes: bytes,
      contentType: contentType,
    );
  }

  Future<void> adminUpdateShamCashSettingsRemote({
    required String holderName,
    required String accountCode,
    String? qrUrl,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    final finalQr = (qrUrl ?? shamCashQrUrl).trim();
    await repo.adminUpdateShamCashSettings({
      'holder_name': holderName.trim(),
      'account_code': accountCode.trim(),
      'qr_url': finalQr,
    });
    shamCashHolder = holderName.trim();
    shamCashCode = accountCode.trim();
    shamCashQrUrl = finalQr;
    notifyListeners();
  }

  Future<String> adminUpdateFeeRuleRemote({
    required String zoneId,
    required int baseFeeSyp,
    required int perKmFeeSyp,
    required int minFeeSyp,
    int? maxFeeSyp,
    double roadFactor = 1.25,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    final ruleId = await repo.adminUpdateFeeRule(
      zoneId: zoneId,
      baseFeeSyp: baseFeeSyp,
      perKmFeeSyp: perKmFeeSyp,
      minFeeSyp: minFeeSyp,
      maxFeeSyp: maxFeeSyp,
      roadFactor: roadFactor,
    );
    await loadAuthenticatedData();
    return ruleId;
  }


  Future<void> setStaffDutyStatusRemote(bool onDuty) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    await repo.setStaffDutyStatus(onDuty);
    isOnDuty = onDuty;
    notifyListeners();
  }

  Future<void> recordStaffLocationRemote({
    required double lat,
    required double lng,
    double? accuracyMeters,
  }) async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    await repo.recordStaffLocation(
      lat: lat,
      lng: lng,
      accuracyMeters: accuracyMeters,
    );
  }

  Future<List<Map<String, dynamic>>> adminRefreshStaffLocationsRemote() async {
    final repo = repository;
    if (repo == null) throw StateError('الخادم (Supabase) غير مُعدّ.');
    final rows = await repo.adminGetStaffLocations();
    serverStaffLocations
      ..clear()
      ..addAll(rows);
    notifyListeners();
    return rows;
  }

  // ============== SAFE LOOKUPS ==============
  Restaurant? findRestaurant(String id) {
    for (final r in restaurants) {
      if (r.id == id) return r;
    }
    return null;
  }

  EmployeeAccount? findEmployee(String id) {
    for (final e in employees) {
      if (e.id == id) return e;
    }
    return null;
  }

  ActiveOrder? findOrder(String id) {
    for (final o in orders) {
      if (o.id == id) return o;
    }
    return null;
  }

  // ============== CART MANAGEMENT ==============
  int get cartItemCount => cart.fold<int>(0, (sum, c) => sum + c.quantity);
  int get cartSubtotal => cart.fold<int>(0, (sum, c) => sum + c.lineTotal);
  Restaurant? get cartRestaurant => cart.isEmpty ? null : cart.first.restaurant;

  bool needsCartClearForStore(Restaurant rest) =>
      cart.isNotEmpty && cart.first.restaurant.id != rest.id;

  void addToCart(
    Restaurant rest,
    MenuItem item, {
    bool clearIfDifferent = false,
  }) {
    if (!item.isAvailable || !rest.isOpen) return;
    if (needsCartClearForStore(rest)) {
      if (!clearIfDifferent) return;
      cart.clear();
    }
    final idx = cart.indexWhere((c) => c.item.id == item.id);
    if (idx >= 0) {
      cart[idx].quantity += 1;
    } else {
      cart.add(CartItem(restaurant: rest, item: item));
    }
    notifyListeners();
  }

  void decrementCartItem(String menuItemId) {
    final idx = cart.indexWhere((c) => c.item.id == menuItemId);
    if (idx == -1) return;
    if (cart[idx].quantity > 1) {
      cart[idx].quantity -= 1;
    } else {
      cart.removeAt(idx);
    }
    notifyListeners();
  }

  void removeFromCart(String menuItemId) {
    cart.removeWhere((c) => c.item.id == menuItemId);
    notifyListeners();
  }

  void clearCart() {
    if (cart.isEmpty) return;
    cart.clear();
    notifyListeners();
  }

  // ============== LOCAL DEMO HELPERS (DISABLED IN RELEASE) ==============
  void updateShamCash(
    String holder,
    String code, {
    String actor = 'admin',
    UserRole actorRole = UserRole.admin,
  }) {
    if (actorRole != UserRole.admin) return;
    shamCashHolder = holder;
    shamCashCode = code;
    _logAudit(actor, 'update_sham_cash', 'app_settings', 'Updated ShamCash holder/code');
    notifyListeners();
  }

  void updatePricing({
    int? baseFeeSyp,
    int? perKmFeeSyp,
    double? roadFactor,
    UserRole actorRole = UserRole.admin,
  }) {
    if (actorRole != UserRole.admin) return;
    if (baseFeeSyp != null && baseFeeSyp >= 0) calculator.baseFeeSyp = baseFeeSyp;
    if (perKmFeeSyp != null && perKmFeeSyp >= 0) calculator.perKmFeeSyp = perKmFeeSyp;
    if (roadFactor != null && roadFactor >= 1.0) calculator.roadFactor = roadFactor;
    notifyListeners();
  }

  String nextOrderId() => '#SH-${_nextOrderSeq++}';

  bool isPaymentRefUsed(String ref) {
    final cleaned = ref.trim().replaceAll(' ', '').toLowerCase();
    if (cleaned.isEmpty) return false;
    return orders.any(
      (o) => o.paymentRef.trim().replaceAll(' ', '').toLowerCase() == cleaned,
    );
  }

  bool addOrder(ActiveOrder order) {
    if (orders.any((o) => o.clientRequestId == order.clientRequestId)) return false;
    if (order.paymentMethod == PaymentMethod.shamCash && isPaymentRefUsed(order.paymentRef)) {
      return false;
    }
    orders.insert(0, order);
    notifyListeners();
    return true;
  }

  bool verifyShamCashPayment({
    required String orderId,
    required bool approved,
    String reason = '',
    String actor = 'accountant',
    UserRole actorRole = UserRole.accountant,
  }) {
    if (actorRole != UserRole.accountant && actorRole != UserRole.admin) return false;
    final ord = findOrder(orderId);
    if (ord == null || ord.status != OrderStatus.pendingPayment) return false;
    if (approved) {
      ord.paymentStatus = PaymentStatus.verified;
      ord.status = OrderStatus.pendingStore;
      _logAudit(actor, 'payment_verified', orderId, 'ShamCash payment approved');
    } else {
      ord.paymentStatus = PaymentStatus.rejected;
      ord.status = OrderStatus.rejected;
      ord.rejectionReason = reason;
      _logAudit(actor, 'payment_rejected', orderId, reason);
    }
    ord.updatedAt = DateTime.now();
    notifyListeners();
    return true;
  }

  bool storeRespondOrder({
    required String orderId,
    required bool accept,
    int? prepMinutes,
    String reason = '',
    String actor = 'store_owner',
    UserRole actorRole = UserRole.storeOwner,
  }) {
    if (actorRole != UserRole.storeOwner &&
        actorRole != UserRole.storeEmployee &&
        actorRole != UserRole.admin) {
      return false;
    }
    final ord = findOrder(orderId);
    if (ord == null || ord.status != OrderStatus.pendingStore) return false;
    if (accept) {
      final mins = prepMinutes ?? ord.restaurant.prepMinutes;
      if (mins < 5 || mins > 180) return false;
      ord.status = OrderStatus.preparing;
      ord.remainingSeconds = mins * 60;
      _logAudit(actor, 'store_accept_order', orderId, 'prep=$mins min');
    } else {
      ord.status = OrderStatus.rejected;
      ord.rejectionReason = reason;
      _logAudit(actor, 'store_reject_order', orderId, reason);
    }
    ord.updatedAt = DateTime.now();
    notifyListeners();
    return true;
  }

  bool storeMarkReady(
    String orderId, {
    String actor = 'store_owner',
    UserRole actorRole = UserRole.storeOwner,
  }) {
    if (actorRole != UserRole.storeOwner &&
        actorRole != UserRole.storeEmployee &&
        actorRole != UserRole.admin) {
      return false;
    }
    final ord = findOrder(orderId);
    if (ord == null || ord.status != OrderStatus.preparing) return false;
    ord.status = OrderStatus.readyForPickup;
    ord.updatedAt = DateTime.now();
    _logAudit(actor, 'store_mark_ready', orderId, 'Ready for pickup');
    notifyListeners();
    return true;
  }

  bool transitionOrder(
    String orderId,
    OrderStatus next, {
    String actor = 'system',
    String reason = '',
  }) {
    final ord = findOrder(orderId);
    if (ord == null || !ord.status.canTransitionTo(next)) return false;
    ord.status = next;
    ord.updatedAt = DateTime.now();
    if (reason.isNotEmpty) ord.rejectionReason = reason;
    _logAudit(actor, 'order_status_change', orderId, '-> ${next.name} $reason');
    notifyListeners();
    return true;
  }

  bool cancelOrderByCustomer(String orderId) {
    final ord = findOrder(orderId);
    if (ord == null || !ord.status.canCustomerCancel) return false;
    return transitionOrder(orderId, OrderStatus.cancelled, actor: 'customer', reason: 'Cancelled by customer');
  }

  bool claimOrder(String orderId, EmployeeAccount emp) {
    final ord = findOrder(orderId);
    if (ord == null) return false;
    if (ord.claimedById != null && ord.claimedById != emp.id) return false;
    if (ord.status != OrderStatus.readyForPickup) return false;
    ord.claimedById = emp.id;
    ord.claimedByName = emp.name;
    ord.status = OrderStatus.onTheWay;
    ord.updatedAt = DateTime.now();
    _logAudit(emp.id, 'claim_order', orderId, 'Claimed by ${emp.name}');
    notifyListeners();
    return true;
  }

  bool completeDelivery(String orderId, String empId) {
    final ord = findOrder(orderId);
    if (ord == null || ord.claimedById != empId || ord.status != OrderStatus.onTheWay) {
      return false;
    }
    final emp = findEmployee(empId);
    ord.status = OrderStatus.delivered;
    ord.updatedAt = DateTime.now();

    final commission = (ord.subtotal * ord.restaurant.commissionRate).round();
    final storeNet = ord.subtotal - commission;
    ord.commissionSyp = commission;
    ord.storeNetSyp = storeNet;

    if (ord.paymentMethod == PaymentMethod.cashOnDelivery) {
      ord.paymentStatus = PaymentStatus.cashCollected;
      if (emp != null) {
        emp.cashDueSyp += ord.total;
        _recordLedger(
          accountId: emp.id,
          type: LedgerEntryType.codCollected,
          amountSyp: ord.total,
          orderId: ord.id,
          note: 'تحصيل نقدي عند تسليم الطلب ${ord.id}',
          createdBy: emp.id,
        );
      }
    }

    ord.restaurant.payableBalanceSyp += storeNet;
    _recordLedger(
      storeId: ord.restaurant.id,
      type: LedgerEntryType.storeCredit,
      amountSyp: storeNet,
      orderId: ord.id,
      note: 'صافي مستحق المتجر للطلب ${ord.id}',
      createdBy: empId,
    );
    _recordLedger(
      storeId: ord.restaurant.id,
      type: LedgerEntryType.commission,
      amountSyp: commission,
      orderId: ord.id,
      note: 'عمولة المنصة للطلب ${ord.id}',
      createdBy: empId,
    );
    _logAudit(empId, 'complete_delivery', orderId, 'Delivered (net=$storeNet, comm=$commission)');
    notifyListeners();
    return true;
  }

  void addRestaurant(Restaurant r, {UserRole actorRole = UserRole.admin}) {
    if (actorRole != UserRole.admin) return;
    restaurants.add(r);
    _logAudit('admin', 'add_restaurant', r.id, r.name);
    notifyListeners();
  }

  void deleteRestaurant(String id, {UserRole actorRole = UserRole.admin}) {
    if (actorRole != UserRole.admin) return;
    restaurants.removeWhere((r) => r.id == id);
    cart.removeWhere((c) => c.restaurant.id == id);
    _logAudit('admin', 'delete_restaurant', id, 'Removed store');
    notifyListeners();
  }

  void addMeal(String restId, MenuItem meal) {
    final r = findRestaurant(restId);
    if (r == null) return;
    r.menu.add(meal);
    notifyListeners();
  }

  void deleteMeal(String restId, String mealId) {
    final r = findRestaurant(restId);
    if (r == null) return;
    r.menu.removeWhere((m) => m.id == mealId);
    cart.removeWhere((c) => c.item.id == mealId);
    notifyListeners();
  }

  void addEmployee(EmployeeAccount emp, {UserRole actorRole = UserRole.admin}) {
    if (actorRole != UserRole.admin) return;
    employees.add(emp);
    _logAudit('admin', 'add_employee', emp.id, emp.name);
    notifyListeners();
  }

  void deleteEmployee(String empId, {UserRole actorRole = UserRole.admin}) {
    if (actorRole != UserRole.admin) return;
    for (final ord in orders) {
      if (ord.claimedById == empId && !ord.status.isTerminal) {
        ord.claimedById = null;
        ord.claimedByName = null;
        ord.status = OrderStatus.readyForPickup;
      }
    }
    employees.removeWhere((e) => e.id == empId);
    _logAudit('admin', 'delete_employee', empId, 'Removed employee & released active orders');
    notifyListeners();
  }

  void toggleEmployeeTopUp(String empId, {UserRole actorRole = UserRole.admin}) {
    if (actorRole != UserRole.admin) return;
    final e = findEmployee(empId);
    if (e == null) return;
    e.allowTopUp = !e.allowTopUp;
    _logAudit('admin', 'toggle_topup', empId, 'allowTopUp=${e.allowTopUp}');
    notifyListeners();
  }

  bool settleEmployeeCash(
    String empId, {
    int? amountSyp,
    String receiptRef = '',
    String? idempotencyKey,
    String actor = 'admin',
    UserRole actorRole = UserRole.admin,
  }) {
    if (actorRole != UserRole.admin && actorRole != UserRole.accountant) return false;
    if (idempotencyKey != null &&
        idempotencyKey.isNotEmpty &&
        _processedIdempotencyKeys.contains(idempotencyKey)) {
      return false;
    }
    final e = findEmployee(empId);
    if (e == null || e.cashDueSyp <= 0) return false;
    final settle = amountSyp ?? e.cashDueSyp;
    if (settle <= 0 || settle > e.cashDueSyp) return false;

    e.cashDueSyp -= settle;
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      _processedIdempotencyKeys.add(idempotencyKey);
    }
    _recordLedger(
      accountId: empId,
      type: LedgerEntryType.cashSettlement,
      amountSyp: -settle,
      receiptRef: receiptRef.isEmpty ? null : receiptRef,
      idempotencyKey: idempotencyKey,
      note: 'تسوية عهدة نقدية مع المكتب',
      createdBy: actor,
    );
    _logAudit(actor, 'settle_cash', empId, 'Settled $settle SYP (ref: $receiptRef)');
    notifyListeners();
    return true;
  }

  bool addEmployeeBalance(
    String empId,
    int amount, {
    String note = '',
    String? idempotencyKey,
    String actor = 'admin',
    UserRole actorRole = UserRole.admin,
  }) {
    if (actorRole != UserRole.admin && actorRole != UserRole.accountant) return false;
    if (idempotencyKey != null &&
        idempotencyKey.isNotEmpty &&
        _processedIdempotencyKeys.contains(idempotencyKey)) {
      return false;
    }
    final e = findEmployee(empId);
    if (e == null || !e.allowTopUp || amount <= 0) return false;

    e.balanceSyp += amount;
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      _processedIdempotencyKeys.add(idempotencyKey);
    }
    _recordLedger(
      accountId: empId,
      type: LedgerEntryType.topup,
      amountSyp: amount,
      idempotencyKey: idempotencyKey,
      note: note.isEmpty ? 'شحن رصيد' : note,
      createdBy: actor,
    );
    _logAudit(actor, 'topup_balance', empId, 'Added $amount SYP');
    notifyListeners();
    return true;
  }

  bool settleStoreBalance(
    String storeId,
    int amountSyp, {
    String receiptRef = '',
    String? idempotencyKey,
    String actor = 'admin',
    UserRole actorRole = UserRole.admin,
  }) {
    if (actorRole != UserRole.admin && actorRole != UserRole.accountant) return false;
    if (idempotencyKey != null &&
        idempotencyKey.isNotEmpty &&
        _processedIdempotencyKeys.contains(idempotencyKey)) {
      return false;
    }
    final store = findRestaurant(storeId);
    if (store == null || amountSyp <= 0 || amountSyp > store.payableBalanceSyp) return false;
    store.payableBalanceSyp -= amountSyp;
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      _processedIdempotencyKeys.add(idempotencyKey);
    }
    _recordLedger(
      storeId: storeId,
      type: LedgerEntryType.storeSettlement,
      amountSyp: -amountSyp,
      receiptRef: receiptRef.isEmpty ? null : receiptRef,
      idempotencyKey: idempotencyKey,
      note: 'تسوية مستحقات المتجر',
      createdBy: actor,
    );
    _logAudit(actor, 'settle_store', storeId, 'Settled $amountSyp SYP (ref: $receiptRef)');
    notifyListeners();
    return true;
  }

  void _recordLedger({
    String? accountId,
    String? storeId,
    required LedgerEntryType type,
    required int amountSyp,
    String? orderId,
    String? receiptRef,
    String? idempotencyKey,
    required String note,
    required String createdBy,
  }) {
    ledger.insert(
      0,
      WalletLedgerEntry(
        id: 'led_${_nextLedgerSeq++}',
        accountId: accountId,
        storeId: storeId,
        type: type,
        amountSyp: amountSyp,
        orderId: orderId,
        receiptRef: receiptRef,
        idempotencyKey: idempotencyKey,
        note: note,
        createdBy: createdBy,
        createdAt: DateTime.now(),
      ),
    );
  }

  void _logAudit(String actor, String action, String targetId, String details) {
    auditLogs.insert(
      0,
      AuditLogEntry(
        id: 'aud_${_nextAuditSeq++}',
        actor: actor,
        action: action,
        targetId: targetId,
        details: details,
        createdAt: DateTime.now(),
      ),
    );
  }
}
