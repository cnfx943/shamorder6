import 'dart:math' as math;
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../models/models.dart';

class DeliveryCalculator {
  int baseFeeSyp;
  int perKmFeeSyp;
  double roadFactor;

  DeliveryCalculator({
    this.baseFeeSyp = 5000,
    this.perKmFeeSyp = 2500,
    this.roadFactor = 1.32,
  });

  double haversineKm(LatLng a, LatLng b) {
    const r = 6371.0;
    final dLat = _toRad(b.latitude - a.latitude);
    final dLng = _toRad(b.longitude - a.longitude);
    final sinLat = math.sin(dLat / 2);
    final sinLng = math.sin(dLng / 2);
    final h = sinLat * sinLat +
        math.cos(_toRad(a.latitude)) * math.cos(_toRad(b.latitude)) * sinLng * sinLng;
    return r * 2 * math.atan2(math.sqrt(h), math.sqrt(1 - h));
  }

  double _toRad(double deg) => deg * math.pi / 180.0;

  /// يعيد المنطقة التي يقع ضمنها الموقع الجغرافي (أو null إذا كان خارج التغطية)
  DeliveryZone? findZone(LatLng point, List<DeliveryZone> zones) {
    DeliveryZone? closest;
    double? bestMeters;
    for (final zone in zones) {
      final meters = haversineKm(zone.center, point) * 1000.0;
      if (meters <= zone.radiusMeters) {
        if (bestMeters == null || meters < bestMeters) {
          bestMeters = meters;
          closest = zone;
        }
      }
    }
    return closest;
  }

  bool isWithinCoverage(LatLng point, List<DeliveryZone> zones) =>
      findZone(point, zones) != null;

  DeliveryMetrics calculate(Restaurant rest, LatLng customer) {
    final straightKm = haversineKm(rest.location, customer);
    final distKm = math.max(0.4, straightKm * roadFactor);
    final rawFee = baseFeeSyp + (distKm * perKmFeeSyp);
    final roundedFee = (rawFee / 500).round() * 500;
    final travelMin = math.max(6, (distKm * 3.1).round());
    final eta = rest.prepMinutes + travelMin;

    return DeliveryMetrics(
      distanceKm: double.parse(distKm.toStringAsFixed(1)),
      feeSyp: roundedFee,
      etaMin: math.max(12, eta - 3),
      etaMax: eta + 3,
      etaMid: eta,
    );
  }
}
