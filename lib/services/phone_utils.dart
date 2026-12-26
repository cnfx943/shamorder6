/// أدوات التحقق من رقم الهاتف السوري وتطبيعه إلى صيغة E.164 (+9639XXXXXXXX)
class PhoneUtils {
  static final RegExp _valid09 = RegExp(r'^09[0-9]{8}$');
  static final RegExp _valid9 = RegExp(r'^9[0-9]{8}$');
  static final RegExp _validE164 = RegExp(r'^\+9639[0-9]{8}$');

  static String digitsOnly(String raw) =>
      raw.replaceAll(RegExp(r'[^0-9]'), '');

  static String? validateSyrianPhone(String? value) {
    final trimmed = (value ?? '').trim();
    if (_validE164.hasMatch(trimmed)) return null;
    final digits = digitsOnly(trimmed);
    if (_valid09.hasMatch(digits) || _valid9.hasMatch(digits)) return null;
    return 'أدخل رقماً سورياً صحيحاً يبدأ بـ 09 (10 أرقام)';
  }

  static String normalizeSyrianPhone(String raw) {
    final trimmed = raw.trim();
    if (_validE164.hasMatch(trimmed)) return trimmed;
    final digits = digitsOnly(trimmed);
    if (digits.startsWith('9639') && digits.length == 12) {
      return '+$digits';
    }
    if (digits.startsWith('09')) {
      return '+963${digits.substring(1)}';
    }
    return '+963$digits';
  }

  /// إخفاء منتصف رقم الهاتف لحماية خصوصية العميل (PII Masking)
  static String maskPhone(String phone) {
    if (phone.length < 6) return '***';
    final prefix = phone.substring(0, 6);
    final suffix = phone.substring(phone.length - 2);
    return '$prefix••••$suffix';
  }

  /// توليد بريد داخلي ثابت من الرقم السوري للدخول بدون إيميل مرئي للمستخدم
  static String syntheticEmailForPhone(String raw) {
    final normalized = normalizeSyrianPhone(raw);
    final digits = digitsOnly(normalized);
    return '$digits@phone.shamorder.app';
  }
}
