import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import '../config/maps_config.dart';

/// شاشة اختيار موقع المطعم / المتجر على خريطة OpenStreetMap المجانية.
/// يُرجع الإحداثية المختارة (LatLng) عند الضغط على «اعتماد هذا الموقع».
class LocationPickerScreen extends StatefulWidget {
  final LatLng initialLocation;
  final String title;

  const LocationPickerScreen({
    super.key,
    required this.initialLocation,
    this.title = 'تحديد موقع المطعم على الخريطة',
  });

  @override
  State<LocationPickerScreen> createState() => _LocationPickerScreenState();
}

class _LocationPickerScreenState extends State<LocationPickerScreen> {
  late final MapController _mapController;
  late LatLng _selected;
  AppMapType _mapType = AppMapType.normal;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialLocation;
    _mapController = MapController();
  }

  Future<void> _goToMyLocation() async {
    setState(() => _locating = true);
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('فعّل خدمة الموقع (GPS) على الهاتف أولاً.')),
          );
        }
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('يرجى السماح بصلاحية الموقع للتطبيق.')),
          );
        }
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 10),
        ),
      );
      final target = LatLng(pos.latitude, pos.longitude);
      setState(() => _selected = target);
      _mapController.move(target, 16.5);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تعذر تحديد موقعك الحالي. اضغط على الخريطة يدوياً.')),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, style: const TextStyle(fontSize: 16)),
        actions: [
          IconButton(
            tooltip: 'تبديل نوع الخريطة',
            icon: Icon(
              _mapType == AppMapType.satellite
                  ? Icons.map_outlined
                  : Icons.satellite_alt_rounded,
            ),
            onPressed: () {
              setState(() {
                _mapType = _mapType == AppMapType.normal
                    ? AppMapType.satellite
                    : AppMapType.normal;
              });
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _selected,
              initialZoom: 15.0,
              minZoom: MapsConfig.minZoom,
              maxZoom: MapsConfig.maxZoomFor(_mapType),
              onTap: (_, point) => setState(() => _selected = point),
            ),
            children: [
              TileLayer(
                urlTemplate: MapsConfig.tileUrlFor(_mapType),
                userAgentPackageName: MapsConfig.userAgentPackageName,
                maxZoom: MapsConfig.maxZoomFor(_mapType),
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: _selected,
                    width: 48,
                    height: 48,
                    alignment: Alignment.topCenter,
                    child: const Icon(
                      Icons.location_on_rounded,
                      size: 46,
                      color: Color(0xFFFF5A1F),
                    ),
                  ),
                ],
              ),
            ],
          ),
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: Card(
              elevation: 2,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(
                  'اضغط في أي مكان على الخريطة لوضع دبوس موقع المطعم',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade800),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 110,
            left: 16,
            child: FloatingActionButton.small(
              heroTag: 'picker_gps_btn',
              onPressed: _locating ? null : _goToMyLocation,
              backgroundColor: Colors.white,
              foregroundColor: const Color(0xFFFF5A1F),
              child: _locating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.my_location_rounded),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Card(
              elevation: 4,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Lat: ${_selected.latitude.toStringAsFixed(6)}   |   Lng: ${_selected.longitude.toStringAsFixed(6)}',
                      textAlign: TextAlign.center,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: () => Navigator.of(context).pop(_selected),
                      icon: const Icon(Icons.check_circle_outline_rounded),
                      label: const Text('اعتماد هذا الموقع'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
