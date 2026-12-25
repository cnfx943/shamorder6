import 'package:supabase_flutter/supabase_flutter.dart';
import '../models/models.dart';
import 'phone_utils.dart';

/// نموذج ملف المستخدم المحمّل حصرياً من جدول profiles على الخادم.
class UserProfile {
  final String id;
  final String phone;
  final String fullName;
  final UserRole role;
  final bool isActive;
  final String? idCardPath;
  final String idCardStatus; // 'missing' | 'pending' | 'approved' | 'rejected'
  final String? idCardRejectionReason;

  const UserProfile({
    required this.id,
    required this.phone,
    required this.fullName,
    required this.role,
    required this.isActive,
    this.idCardPath,
    this.idCardStatus = 'missing',
    this.idCardRejectionReason,
  });

  bool get isEmployeeRole =>
      role == UserRole.courier ||
      role == UserRole.storeOwner ||
      role == UserRole.storeEmployee ||
      role == UserRole.accountant;

  bool get needsIdUpload =>
      isEmployeeRole &&
      (idCardStatus == 'missing' || idCardStatus == 'rejected');

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    return UserProfile(
      id: json['id'] as String,
      phone: (json['phone'] as String?) ?? '',
      fullName: (json['full_name'] as String?) ?? '',
      role: parseUserRole(json['role'] as String?),
      isActive: (json['is_active'] as bool?) ?? false,
      idCardPath: json['id_card_path'] as String?,
      idCardStatus: (json['id_card_status'] as String?) ?? 'missing',
      idCardRejectionReason: json['id_card_rejection_reason'] as String?,
    );
  }
}

UserRole parseUserRole(String? raw) {
  switch (raw) {
    case 'customer':
      return UserRole.customer;
    case 'courier':
      return UserRole.courier;
    case 'store_owner':
      return UserRole.storeOwner;
    case 'store_employee':
      return UserRole.storeEmployee;
    case 'accountant':
      return UserRole.accountant;
    case 'admin':
      return UserRole.admin;
    default:
      throw StateError('دور مستخدم غير معروف من الخادم: $raw');
  }
}

/// عقد خدمة المصادقة — يسمح بالاختبار بعزل تام عن Supabase الحي.
abstract class AuthService {
  bool get hasActiveSession;
  String? get currentUserId;
  Stream<AuthState> get onAuthStateChange;

  Future<void> sendPhoneOtp(String phone);
  Future<UserProfile> verifyPhoneOtp({
    required String phone,
    required String token,
    String? fullName,
  });
  Future<UserProfile> signInWithPassword({
    required String email,
    required String password,
  });
  Future<UserProfile> signUpWithEmailPassword({
    required String email,
    required String password,
    required String fullName,
    required String phone,
  });
  Future<UserProfile?> restoreSessionProfile();
  Future<UserProfile> loadCurrentProfile();
  Future<void> signOut();
}

/// تنفيذ فعلي لـ AuthService باستخدام Supabase Auth.
/// ملاحظة: يعتمد إرسال OTP عبر SMS على إعداد مزود رسائل يدعم سوريا داخل لوحة Supabase.
class SupabaseAuthService implements AuthService {
  final SupabaseClient _client;

  SupabaseAuthService({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  @override
  bool get hasActiveSession => _client.auth.currentSession != null;

  @override
  String? get currentUserId => _client.auth.currentUser?.id;

  @override
  Stream<AuthState> get onAuthStateChange => _client.auth.onAuthStateChange;

  @override
  Future<void> sendPhoneOtp(String phone) async {
    final normalized = PhoneUtils.normalizeSyrianPhone(phone);
    await _client.auth.signInWithOtp(phone: normalized);
  }

  @override
  Future<UserProfile> verifyPhoneOtp({
    required String phone,
    required String token,
    String? fullName,
  }) async {
    final normalized = PhoneUtils.normalizeSyrianPhone(phone);
    final response = await _client.auth.verifyOTP(
      phone: normalized,
      token: token.trim(),
      type: OtpType.sms,
    );
    if (response.session == null || response.user == null) {
      throw const AuthException('لم يتم إنشاء جلسة صالحة بعد التحقق من الرمز.');
    }

    // Load authoritative profile & role from server (never trust client role)
    var profile = await loadCurrentProfile();

    // Update display name only if user provided one and current name is empty/placeholder
    if (fullName != null &&
        fullName.trim().length >= 2 &&
        profile.fullName != fullName.trim()) {
      await _client
          .from('profiles')
          .update({'full_name': fullName.trim()})
          .eq('id', profile.id);
      profile = await loadCurrentProfile();
    }
    return profile;
  }

  @override
  Future<UserProfile> signInWithPassword({
    required String email,
    required String password,
  }) async {
    final response = await _client.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    if (response.session == null || response.user == null) {
      throw const AuthException('تعذر تسجيل الدخول بالبريد الإلكتروني.');
    }
    return loadCurrentProfile();
  }

  @override
  Future<UserProfile> signUpWithEmailPassword({
    required String email,
    required String password,
    required String fullName,
    required String phone,
  }) async {
    final normalizedPhone = PhoneUtils.normalizeSyrianPhone(phone);
    final response = await _client.auth.signUp(
      email: email.trim(),
      password: password,
      data: {
        'full_name': fullName.trim(),
        'phone': normalizedPhone,
      },
    );
    if (response.session == null || response.user == null) {
      throw const AuthException(
        'تم إنشاء الحساب، يرجى تعطيل تأكيد البريد في إعدادات Supabase أو تأكيد بريدك الإلكتروني أولاً.',
      );
    }
    return loadCurrentProfile();
  }

  @override
  Future<UserProfile?> restoreSessionProfile() async {
    final session = _client.auth.currentSession;
    if (session == null) return null;
    try {
      if (session.isExpired) {
        await _client.auth.refreshSession();
      }
      return await loadCurrentProfile();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<UserProfile> loadCurrentProfile() async {
    final uid = _client.auth.currentUser?.id;
    if (uid == null) {
      throw const AuthException('انتهت صلاحية الجلسة. يرجى تسجيل الدخول مجدداً.');
    }
    final row = await _client
        .from('profiles')
        .select('id, phone, full_name, role, is_active, id_card_path, id_card_status, id_card_rejection_reason')
        .eq('id', uid)
        .maybeSingle();
    if (row == null) {
      await signOut();
      throw const AuthException(
        'تم التحقق من الدخول لكن ملف الحساب (profiles) غير موجود على الخادم. يرجى تنفيذ الترحيل 0020_security_fixes.sql أو التواصل مع الإدارة.',
      );
    }
    final profile = UserProfile.fromJson(Map<String, dynamic>.from(row));
    if (!profile.isActive) {
      await signOut();
      throw const AuthException('تم تعليق هذا الحساب. يرجى التواصل مع الإدارة.');
    }
    return profile;
  }

  @override
  Future<void> signOut() async {
    await _client.auth.signOut();
  }
}
