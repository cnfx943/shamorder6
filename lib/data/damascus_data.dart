import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart';
import '../models/models.dart';

/// 18 منطقة مغطاة في دمشق وريفها بالكامل بإحداثيات جغرافية فعلية
const List<DeliveryZone> damascusZones = [
  DeliveryZone(id: 'damascus', name: 'مركز دمشق', center: LatLng(33.5130, 36.2920), radiusMeters: 1800, color: Color(0xFFFF5A1F)),
  DeliveryZone(id: 'mezzeh', name: 'المزة', center: LatLng(33.5018, 36.2550), radiusMeters: 1600, color: Color(0xFFF97316)),
  DeliveryZone(id: 'dummar', name: 'ضاحية دمر', center: LatLng(33.53148, 36.2436), radiusMeters: 1500, color: Color(0xFFEA580C)),
  DeliveryZone(id: 'jaramana', name: 'جرمانا', center: LatLng(33.4833, 36.3500), radiusMeters: 1700, color: Color(0xFFEF4444)),
  DeliveryZone(id: 'sahnaya', name: 'صحنايا', center: LatLng(33.42937, 36.2224), radiusMeters: 1800, color: Color(0xFFDB2777)),
  DeliveryZone(id: 'albarida', name: 'الباردة', center: LatLng(33.4200, 36.2350), radiusMeters: 1600, color: Color(0xFF0EA5E9)),
  DeliveryZone(id: 'qudsaya', name: 'قدسيا', center: LatLng(33.5333, 36.2167), radiusMeters: 1500, color: Color(0xFF8B5CF6)),
  DeliveryZone(id: 'douma', name: 'دوما', center: LatLng(33.57175, 36.4027), radiusMeters: 2000, color: Color(0xFF0EA5E9)),
  DeliveryZone(id: 'altall', name: 'التل', center: LatLng(33.6103, 36.3107), radiusMeters: 1800, color: Color(0xFF10B981)),
  DeliveryZone(id: 'darayya', name: 'داريا', center: LatLng(33.4667, 36.2500), radiusMeters: 1700, color: Color(0xFFF59E0B)),
  DeliveryZone(id: 'szaynab', name: 'السيدة زينب', center: LatLng(33.4465, 36.3363), radiusMeters: 1800, color: Color(0xFF06B6D4)),
  DeliveryZone(id: 'kiswah', name: 'الكسوة', center: LatLng(33.3584, 36.2522), radiusMeters: 2000, color: Color(0xFF14B8A6)),
  DeliveryZone(id: 'qatana', name: 'قطنا', center: LatLng(33.4333, 36.0667), radiusMeters: 2200, color: Color(0xFF6366F1)),
  DeliveryZone(id: 'zabadani', name: 'الزبداني', center: LatLng(33.7258, 36.1042), radiusMeters: 2400, color: Color(0xFF0284C7)),
  DeliveryZone(id: 'qutayfah', name: 'القطيفة', center: LatLng(33.7394, 36.5959), radiusMeters: 2500, color: Color(0xFFA855F7)),
  DeliveryZone(id: 'dumayr', name: 'الضمير', center: LatLng(33.6500, 36.7000), radiusMeters: 2500, color: Color(0xFFEC4899)),
  DeliveryZone(id: 'jayrud', name: 'جيرود', center: LatLng(33.8167, 36.7333), radiusMeters: 2500, color: Color(0xFF84CC16)),
  DeliveryZone(id: 'nabk', name: 'النبك', center: LatLng(34.0333, 36.7333), radiusMeters: 2600, color: Color(0xFFE11D48)),
  DeliveryZone(id: 'yabroud', name: 'يبرود', center: LatLng(33.9667, 36.6667), radiusMeters: 2500, color: Color(0xFF0D9488)),
];

List<Restaurant> buildInitialRestaurants() => [
      Restaurant(
        id: 'r1',
        name: 'شاورما الياسمين (تجريبي)',
        type: 'مطعم',
        category: 'شاورما',
        zoneId: 'damascus',
        location: const LatLng(33.5138, 36.2895),
        rating: 4.8,
        prepMinutes: 12,
        badge: 'الأكثر طلباً',
        menu: const [
          MenuItem(id: 'm101', name: 'سندويشة شاورما دجاج عربي', description: 'مع كريم ثوم ومخلل وبطاطا مقلية', priceSyp: 28000),
          MenuItem(id: 'm102', name: 'وجبة شاورما دجاج سوبر', description: 'قطعتين شاورما مقرمشة + بطاطا + صوصات', priceSyp: 48000),
          MenuItem(id: 'm103', name: 'سندويشة شاورما لحم', description: 'لحم متبل مع بقدونس وبصل وطحينة', priceSyp: 36000),
        ],
      ),
      Restaurant(
        id: 'r2',
        name: 'مشاوي قاسيون (تجريبي)',
        type: 'مطعم',
        category: 'مشاوي',
        zoneId: 'mezzeh',
        location: const LatLng(33.5032, 36.2528),
        rating: 4.9,
        prepMinutes: 18,
        badge: 'إعلان ممول',
        menu: const [
          MenuItem(id: 'm201', name: 'صحن كباب حلبي مشوي', description: '4 أسياخ كباب طازج مع بندورة مشوية', priceSyp: 85000),
          MenuItem(id: 'm202', name: 'شيش طاووق على الفحم', description: 'صدور دجاج متبلة مع كريم ثوم', priceSyp: 72000),
          MenuItem(id: 'm203', name: 'ميكس مشاوي عائلي (1 كغ)', description: 'كباب، شقف، شيش طاووق ومقبلات', priceSyp: 290000),
        ],
      ),
      Restaurant(
        id: 'r3',
        name: 'نابولي بيتزا وبرغر (تجريبي)',
        type: 'مطعم',
        category: 'بيتزا وبرغر',
        zoneId: 'jaramana',
        location: const LatLng(33.4852, 36.3485),
        rating: 4.7,
        prepMinutes: 16,
        badge: 'توصيل سريع',
        menu: const [
          MenuItem(id: 'm301', name: 'بيتزا مارغريتا وسط', description: 'موزاريلا طازجة وريحان', priceSyp: 65000),
          MenuItem(id: 'm302', name: 'سماش برغر لحم كلاسيك', description: 'مع جبنة شيدر وصوص خاص', priceSyp: 54000),
          MenuItem(id: 'm303', name: 'بيتزا بيبروني كبيرة', description: 'جبنة مضاعفة وبيبروني مقرمش', priceSyp: 95000),
        ],
      ),
      Restaurant(
        id: 's1',
        name: 'سوبر ماركت الياسمين (تجريبي)',
        type: 'سوبر ماركت',
        category: 'سوبر ماركت',
        zoneId: 'sahnaya',
        location: const LatLng(33.4305, 36.2240),
        rating: 4.8,
        prepMinutes: 10,
        badge: 'سوبر ماركت',
        menu: const [
          MenuItem(id: 'sm101', name: 'كرتونة مياه معدنية (6 عبوات)', description: 'حجم 1.5 ليتر باردة', priceSyp: 24000),
          MenuItem(id: 'sm102', name: 'علبة زيت دوار الشمس (1 ليتر)', description: 'عبوة أصلية', priceSyp: 32000),
          MenuItem(id: 'sm103', name: 'كيس أرز بسمتي (2 كغ)', description: 'حبة طويلة ممتازة', priceSyp: 48000),
        ],
      ),
    ];

String zoneNameById(String id) {
  return damascusZones.firstWhere((z) => z.id == id, orElse: () => damascusZones.first).name;
}
