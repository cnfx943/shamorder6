import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/app_config.dart';

/// خدمة قراءة وتحديث رقم التواصل الخاص بالعمل والشكاوى من جدول app_settings.
class SupportContactService {
  static const String settingKey = 'support_phone';

  static Future<String> fetchSupportPhone() async {
    if (!AppConfig.isBackendConfigured) return '';
    try {
      final row = await Supabase.instance.client
          .from('app_settings')
          .select('value')
          .eq('key', settingKey)
          .maybeSingle();
      if (row == null || row['value'] == null) return '';
      final val = row['value'];
      if (val is Map && val['phone'] != null) {
        return val['phone'].toString().trim();
      }
      return '';
    } catch (_) {
      return '';
    }
  }

  static Future<void> updateSupportPhone(String phone) async {
    if (!AppConfig.isBackendConfigured) {
      throw Exception('الخادم غير متصل حالياً.');
    }
    final cleaned = phone.trim();
    await Supabase.instance.client.from('app_settings').upsert({
      'key': settingKey,
      'value': {'phone': cleaned},
    });
  }
}
