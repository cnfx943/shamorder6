/// إعدادات Google Maps API تُمرَّر عبر --dart-define عند البناء (بدون مفاتيح ثابتة في الكود).
class MapsConfig {
  static const String googleMapsApiKey = String.fromEnvironment(
    'GOOGLE_MAPS_API_KEY',
    defaultValue: '',
  );
  static const double defaultZoom = 11.4;

  static bool get isConfigured => googleMapsApiKey.isNotEmpty;
}
