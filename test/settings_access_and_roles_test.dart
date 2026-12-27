import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shamorder/config/app_config.dart';
import 'package:shamorder/models/models.dart';
import 'package:shamorder/screens/login_screen.dart';
import 'package:shamorder/screens/settings_screen.dart';
import 'package:shamorder/services/app_state.dart';
import 'package:shamorder/services/auth_service.dart';
import 'package:shamorder/services/backend_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuthService implements AuthService {
  bool activeSession;
  String? userId;
  UserProfile? profile;
  bool signOutCalled = false;
  final StreamController<AuthState> _authController =
      StreamController<AuthState>.broadcast();

  _FakeAuthService({
    required this.activeSession,
    this.userId,
    this.profile,
  });

  @override
  bool get hasActiveSession => activeSession;

  @override
  String? get currentUserId => activeSession ? (userId ?? profile?.id) : null;

  @override
  Stream<AuthState> get onAuthStateChange => _authController.stream;

  @override
  Future<void> sendPhoneOtp(String phone) async {}

  @override
  Future<UserProfile> verifyPhoneOtp({
    required String phone,
    required String token,
    String? fullName,
  }) async {
    if (profile == null) {
      throw const AuthException('No profile');
    }
    activeSession = true;
    return profile!;
  }

  @override
  Future<UserProfile> signInWithPassword({
    required String email,
    required String password,
  }) async {
    if (profile == null) {
      throw const AuthException('No profile');
    }
    activeSession = true;
    return profile!;
  }

  @override
  Future<UserProfile> signUpWithEmailPassword({
    required String email,
    required String password,
    required String fullName,
    required String phone,
  }) async {
    if (profile == null) {
      throw const AuthException('No profile');
    }
    activeSession = true;
    return profile!;
  }

  @override
  Future<UserProfile?> restoreSessionProfile() async =>
      activeSession ? profile : null;

  @override
  Future<UserProfile> loadCurrentProfile() async {
    if (!activeSession || profile == null) {
      throw const AuthException('No active session');
    }
    return profile!;
  }

  @override
  Future<void> signOut() async {
    signOutCalled = true;
    activeSession = false;
    userId = null;
    profile = null;
  }
}

class _StubRepository implements ShamOrderRepository {
  @override
  Future<List<DeliveryZone>> fetchZones() async => const [];
  @override
  Future<List<Restaurant>> fetchActiveStores() async => const [];
  @override
  Future<List<Map<String, dynamic>>> fetchMyOrders() async => const [];
  @override
  Future<List<Map<String, dynamic>>> fetchAvailableOrdersForCourier() async =>
      const [];
  @override
  Future<List<Map<String, dynamic>>> fetchDeliveryAddresses() async => const [];
  @override
  Future<List<Map<String, dynamic>>> fetchNotifications() async => const [];
  @override
  Future<void> markNotificationRead(String notificationId) async {}
  @override
  Future<void> unregisterDeviceToken(String fcmToken) async {}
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
  Future<Map<String, dynamic>?> fetchDriverBalance(String driverId) async =>
      null;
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
      const {};
  @override
  Future<Map<String, dynamic>> verifyShamCashPayment({
    required String orderId,
    required bool approved,
    String reason = '',
  }) async =>
      const {};
  @override
  Future<Map<String, dynamic>> storeRespondOrder({
    required String orderId,
    required bool accept,
    int? prepMinutes,
    String reason = '',
  }) async =>
      const {};
  @override
  Future<Map<String, dynamic>> storeMarkReady(String orderId) async => const {};
  @override
  Future<Map<String, dynamic>> claimOrder(String orderId) async => const {};
  @override
  Future<Map<String, dynamic>> completeDelivery(String orderId) async =>
      const {};
  @override
  Future<Map<String, dynamic>> cancelOrder({
    required String orderId,
    String reason = '',
  }) async =>
      const {};
  @override
  Future<Map<String, dynamic>> setDriverOnlineStatus(bool isOnline) async =>
      const {};
  @override
  Future<Map<String, dynamic>> adminAssignDriver({
    required String orderId,
    required String driverId,
    String reason = 'Manual dispatch',
  }) async =>
      const {};
  @override
  Future<Map<String, dynamic>> releaseOrderAssignment({
    required String orderId,
    String reason = 'Released by admin',
  }) async =>
      const {};
  @override
  Future<Map<String, dynamic>> recordDriverLocation({
    required String orderId,
    required double lat,
    required double lng,
    double? accuracyMeters,
  }) async =>
      const {};
  @override
  Future<Map<String, dynamic>?> getOrderLatestLocation(String orderId) async =>
      null;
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
      0;
  @override
  Future<int> settleStoreBalance({
    required String storeId,
    required int amountSyp,
    required String receiptRef,
    required String idempotencyKey,
  }) async =>
      0;
  @override
  Future<List<Map<String, dynamic>>> reconcileDriverBalances() async =>
      const [];
  @override
  Future<List<Map<String, dynamic>>> reconcileStoreBalances() async => const [];
  @override
  Future<Map<String, dynamic>> adminSetStoreActive({
    required String storeId,
    required bool isActive,
    String? imageUrl,
  }) async =>
      const {};
  @override
  Future<String> adminUpdateFeeRule({
    required String zoneId,
    required int baseFeeSyp,
    required int perKmFeeSyp,
    required int minFeeSyp,
    int? maxFeeSyp,
    double roadFactor = 1.25,
  }) async =>
      zoneId;
  @override
  Future<void> adminUpdateShamCashSettings(
      Map<String, dynamic> settings) async {}
  @override
  Future<void> adminUpdateDriverSettings({
    required String driverId,
    required bool allowTopup,
    required int maxCashLimitSyp,
    int maxActiveOrders = 3,
  }) async {}
  @override
  Future<void> adminSetUserActive({
    required String userId,
    required bool isActive,
  }) async {}
  @override
  Future<Map<String, dynamic>> uploadEmployeeIdImage({
    required String fileName,
    required List<int> bytes,
    required String contentType,
  }) async =>
      const {};
  @override
  Future<List<Map<String, dynamic>>> adminListEmployees() async => const [];
  @override
  Future<String> adminCreateIdSignedUrl(String path) async =>
      'https://example.invalid/id';
  @override
  Future<Map<String, dynamic>> adminReviewEmployeeId({
    required String userId,
    required String status,
    String? reason,
  }) async =>
      const {};
  @override
  Future<void> adminSetEmployeePassword({
    required String userId,
    required String newPassword,
  }) async {}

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




AppState _buildStateForProfile(UserProfile? profile, {bool hasSession = true}) {
  final auth = _FakeAuthService(
    activeSession: hasSession,
    userId: profile?.id,
    profile: profile,
  );
  final state = AppState(
    repository: _StubRepository(),
    authService: auth,
    useLocalDemo: false,
  );
  if (profile != null) {
    state.setAuthenticatedProfile(profile);
  }
  return state;
}

Widget _wrapScreen(Widget child) {
  return MaterialApp(
    locale: const Locale('ar', 'SY'),
    home: child,
  );
}

void main() {
  group('Release Settings Entry & Config Guards', () {
    test('home_map_screen does not gate settings entry behind ENABLE_STAFF_PORTAL or ENABLE_LOCAL_DEMO', () {
      final homeSrc =
          File('lib/screens/home_map_screen.dart').readAsStringSync();
      expect(homeSrc, isNot(contains('AppConfig.enableStaffPortal')));
      expect(homeSrc, isNot(contains('AppConfig.enableLocalDemo')));
      expect(homeSrc, contains('hasActiveSession'));
      expect(homeSrc, contains('SettingsScreen'));
      expect(homeSrc, contains('LoginScreen'));
    });

    test('AppConfig keeps local demo and staff portal disabled by default and guarded by !kReleaseMode', () {
      final configSrc = File('lib/config/app_config.dart').readAsStringSync();
      expect(configSrc, contains('!kReleaseMode && _rawLocalDemo'));
      expect(configSrc, contains('!kReleaseMode && _rawStaffPortal'));
      expect(AppConfig.enableLocalDemo, isFalse);
      expect(AppConfig.enableStaffPortal, isFalse);
    });
  });

  group('SettingsScreen Role-Based Access', () {
    testWidgets('unauthenticated user sees login prompt and no admin controls',
        (tester) async {
      final state = _buildStateForProfile(null, hasSession: false);
      await tester.pumpWidget(_wrapScreen(SettingsScreen(appState: state)));
      await tester.pumpAndSettle();

      expect(find.text('تسجيل الدخول'), findsOneWidget);
      expect(find.text('تتبع جميع الطلبات'), findsNothing);
      expect(find.text('إدارة الموظفين (الهويات وكلمات السر)'), findsNothing);

      await tester.tap(find.text('تسجيل الدخول'));
      await tester.pumpAndSettle();
      expect(find.byType(LoginScreen), findsOneWidget);
    });

    testWidgets('customer sees own orders only and never sees admin or employee controls',
        (tester) async {
      const customer = UserProfile(
        id: 'u-customer',
        phone: '+963944111222',
        fullName: 'عميل تجريبي',
        role: UserRole.customer,
        isActive: true,
      );
      final state = _buildStateForProfile(customer);
      await tester.pumpWidget(_wrapScreen(SettingsScreen(appState: state)));
      await tester.pumpAndSettle();

      expect(find.text('عميل'), findsOneWidget);
      expect(find.text('طلباتي الحقيقية:'), findsOneWidget);
      expect(find.text('تتبع جميع الطلبات'), findsNothing);
      expect(find.text('إدارة الموظفين (الهويات وكلمات السر)'), findsNothing);
      expect(find.text('طلبات المتجر:'), findsNothing);
      expect(find.text('الطلبات المتاحة للاستلام:'), findsNothing);
      expect(find.text('توثيق صورة الهوية الشخصية'), findsNothing);
    });

    testWidgets('admin sees full dashboard and employee management',
        (tester) async {
      const admin = UserProfile(
        id: 'u-admin',
        phone: '+963944000001',
        fullName: 'المدير العام',
        role: UserRole.admin,
        isActive: true,
      );
      final state = _buildStateForProfile(admin);
      await tester.pumpWidget(_wrapScreen(SettingsScreen(appState: state)));
      await tester.pumpAndSettle();

      expect(find.text('تتبع جميع الطلبات'), findsOneWidget);
      expect(find.text('إدارة الموظفين (الهويات وكلمات السر)'), findsOneWidget);
    });

    testWidgets('accountant sees orders tracking but does not get admin employee management',
        (tester) async {
      const accountant = UserProfile(
        id: 'u-accountant',
        phone: '+963944000002',
        fullName: 'محاسب شام أوردر',
        role: UserRole.accountant,
        isActive: true,
        idCardStatus: 'approved',
      );
      final state = _buildStateForProfile(accountant);
      await tester.pumpWidget(_wrapScreen(SettingsScreen(appState: state)));
      await tester.pumpAndSettle();

      expect(find.text('محاسب'), findsOneWidget);
      expect(find.text('تتبع جميع الطلبات'), findsOneWidget);
      expect(find.text('إدارة الموظفين (الهويات وكلمات السر)'), findsNothing);
      expect(find.text('توثيق صورة الهوية الشخصية'), findsOneWidget);
    });

    testWidgets('courier sees courier view only', (tester) async {
      const courier = UserProfile(
        id: 'u-courier',
        phone: '+963944000003',
        fullName: 'مندوب دمشق',
        role: UserRole.courier,
        isActive: true,
        idCardStatus: 'approved',
      );
      final state = _buildStateForProfile(courier);
      await tester.pumpWidget(_wrapScreen(SettingsScreen(appState: state)));
      await tester.pumpAndSettle();

      expect(find.text('مندوب توصيل'), findsOneWidget);
      expect(find.text('الطلبات المتاحة للاستلام:'), findsOneWidget);
      expect(find.text('طلباتي المسندة:'), findsOneWidget);
      expect(find.text('تتبع جميع الطلبات'), findsNothing);
      expect(find.text('إدارة الموظفين (الهويات وكلمات السر)'), findsNothing);
    });

    testWidgets('storeOwner sees store orders view only', (tester) async {
      const owner = UserProfile(
        id: 'u-owner',
        phone: '+963944000004',
        fullName: 'صاحب المتجر',
        role: UserRole.storeOwner,
        isActive: true,
        idCardStatus: 'approved',
      );
      final state = _buildStateForProfile(owner);
      await tester.pumpWidget(_wrapScreen(SettingsScreen(appState: state)));
      await tester.pumpAndSettle();

      expect(find.text('صاحب متجر'), findsOneWidget);
      expect(find.text('طلبات المتجر:'), findsOneWidget);
      expect(find.text('تتبع جميع الطلبات'), findsNothing);
      expect(find.text('إدارة الموظفين (الهويات وكلمات السر)'), findsNothing);
    });

    testWidgets('storeEmployee sees store orders view only', (tester) async {
      const employee = UserProfile(
        id: 'u-employee',
        phone: '+963944000005',
        fullName: 'موظف المتجر',
        role: UserRole.storeEmployee,
        isActive: true,
        idCardStatus: 'approved',
      );
      final state = _buildStateForProfile(employee);
      await tester.pumpWidget(_wrapScreen(SettingsScreen(appState: state)));
      await tester.pumpAndSettle();

      expect(find.text('موظف متجر'), findsOneWidget);
      expect(find.text('طلبات المتجر:'), findsOneWidget);
      expect(find.text('تتبع جميع الطلبات'), findsNothing);
      expect(find.text('إدارة الموظفين (الهويات وكلمات السر)'), findsNothing);
    });

    testWidgets('sign out clears session and profile and returns to LoginScreen',
        (tester) async {
      const admin = UserProfile(
        id: 'u-admin',
        phone: '+963944000001',
        fullName: 'المدير العام',
        role: UserRole.admin,
        isActive: true,
      );
      final auth = _FakeAuthService(
        activeSession: true,
        userId: admin.id,
        profile: admin,
      );
      final state = AppState(
        repository: _StubRepository(),
        authService: auth,
        useLocalDemo: false,
      )..setAuthenticatedProfile(admin);

      await tester.pumpWidget(_wrapScreen(SettingsScreen(appState: state)));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.logout_rounded));
      await tester.pumpAndSettle();

      expect(auth.signOutCalled, isTrue);
      expect(auth.hasActiveSession, isFalse);
      expect(state.currentProfile, isNull);
      expect(find.byType(LoginScreen), findsOneWidget);
    });
  });
}
