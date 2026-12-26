/// أنماط الخريطة المجانية (OpenStreetMap / Esri / OpenTopoMap) بدون أي مفتاح API أو فوترة.
enum AppMapType {
  normal,
  satellite,
  terrain,
}

/// إعدادات خرائط OpenStreetMap المجانية للتطبيق.
class MapsConfig {
  static const String userAgentPackageName = 'com.shamorder.app';
  static const double defaultZoom = 11.4;
  static const double minZoom = 5.0;
  static const double maxZoom = 19.0;

  static const String osmStreetUrl =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const String esriSatelliteUrl =
      'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
  static const String openTopoUrl =
      'https://tile.opentopomap.org/{z}/{x}/{y}.png';

  static String tileUrlFor(AppMapType type) {
    switch (type) {
      case AppMapType.satellite:
        return esriSatelliteUrl;
      case AppMapType.terrain:
        return openTopoUrl;
      case AppMapType.normal:
        return osmStreetUrl;
    }
  }

  static double maxZoomFor(AppMapType type) {
    switch (type) {
      case AppMapType.terrain:
        return 17.0;
      case AppMapType.satellite:
        return 19.0;
      case AppMapType.normal:
        return 19.0;
    }
  }

  static String attributionFor(AppMapType type) {
    switch (type) {
      case AppMapType.satellite:
        return '© Esri World Imagery';
      case AppMapType.terrain:
        return '© OpenTopoMap';
      case AppMapType.normal:
        return '© OpenStreetMap';
    }
  }
}
