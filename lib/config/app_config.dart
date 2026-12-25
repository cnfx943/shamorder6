import 'package:flutter/foundation.dart';

/// إعدادات البيئة والخادم تُمرَّر عبر --dart-define فقط (لا توجد أسرار مدمجة).
class AppConfig {
  static const String supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://kibpbzqshmbbgsuaoqvi.supabase.co',
  );

  static const String supabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'sb_publishable_wOn8cjgMlLJ97fVgHdn3uw_4QY142Jz',
  );

  static const bool _rawLocalDemo = bool.fromEnvironment(
    'ENABLE_LOCAL_DEMO',
    defaultValue: false,
  );

  static const bool _rawStaffPortal = bool.fromEnvironment(
    'ENABLE_STAFF_PORTAL',
    defaultValue: false,
  );

  /// وضع العرض المحلي معطّل افتراضياً وممنوع تماماً في نسخ الإنتاج (kReleaseMode).
  static bool get enableLocalDemo => !kReleaseMode && _rawLocalDemo;

  /// تفعيل معاينة بوابة الإدارة/المندوب معطّل افتراضياً وممنوع في kReleaseMode.
  static bool get enableStaffPortal => !kReleaseMode && _rawStaffPortal;

  static bool get isBackendConfigured =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;
}
