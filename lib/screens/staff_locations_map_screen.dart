import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../services/app_state.dart';
import '../services/error_mapper.dart';

/// شاشة خريطة تتبع مواقع الموظفين والمندوبين الحية للمدير العام فقط (v4.2).
/// - تعتمد على صلاحيات الخادم (admin_get_staff_locations).
/// - تتحدث تلقائياً كل 20 ثانية مع زر تحديث يدوي.
class StaffLocationsMapScreen extends StatefulWidget {
  final AppState appState;
  const StaffLocationsMapScreen({super.key, required this.appState});

  @override
  State<StaffLocationsMapScreen> createState() =>
      _StaffLocationsMapScreenState();
}

class _StaffLocationsMapScreenState extends State<StaffLocationsMapScreen> {
  static const LatLng _damascusCenter = LatLng(33.5130, 36.2920);
  GoogleMapController? _mapController;
  Timer? _pollTimer;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
    _pollTimer = Timer.periodic(const Duration(seconds: 20), (_) => _refresh());
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _mapController?.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await widget.appState.adminRefreshStaffLocationsRemote();
    } catch (e) {
      if (mounted) {
        setState(() => _error = ErrorMapper.toArabicMessage(e));
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _roleAr(String? role) {
    switch (role) {
      case 'courier':
        return 'مندوب توصيل';
      case 'store_owner':
        return 'صاحب متجر';
      case 'store_employee':
        return 'موظف متجر';
      case 'accountant':
        return 'محاسب';
      default:
        return 'موظف';
    }
  }

  String _timeAgoAr(String? iso) {
    if (iso == null || iso.isEmpty) return 'لم يرسل موقعاً بعد';
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return 'غير معروف';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return 'منذ ${diff.inSeconds} ث';
    if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} د';
    if (diff.inHours < 24) return 'منذ ${diff.inHours} س';
    return 'منذ ${diff.inDays} يوم';
  }

  double _markerHue(Map<String, dynamic> row) {
    final onDuty = (row['is_on_duty'] as bool?) ?? false;
    final activeOrders = (row['active_orders_count'] as num?)?.toInt() ?? 0;
    if (activeOrders > 0) return BitmapDescriptor.hueOrange;
    if (onDuty && row['role'] == 'courier') return BitmapDescriptor.hueGreen;
    if (onDuty) return BitmapDescriptor.hueAzure;
    return BitmapDescriptor.hueViolet;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final staff = widget.appState.serverStaffLocations;
        final markers = <Marker>{};
        for (final row in staff) {
          final lat = (row['lat'] as num?)?.toDouble();
          final lng = (row['lng'] as num?)?.toDouble();
          if (lat == null || lng == null) continue;
          final id = row['id'] as String;
          final name = (row['full_name'] as String?) ?? 'موظف';
          final roleText = _roleAr(row['role'] as String?);
          final activeOrders =
              (row['active_orders_count'] as num?)?.toInt() ?? 0;
          final ago = _timeAgoAr(row['last_location_at'] as String?);
          markers.add(
            Marker(
              markerId: MarkerId(id),
              position: LatLng(lat, lng),
              icon: BitmapDescriptor.defaultMarkerWithHue(_markerHue(row)),
              infoWindow: InfoWindow(
                title: '$name ($roleText)',
                snippet: activeOrders > 0
                    ? 'يوصّل $activeOrders طلب • $ago'
                    : ago,
              ),
            ),
          );
        }

        return Scaffold(
          appBar: AppBar(
            title: const Text('تتبع مواقع الموظفين'),
            actions: [
              IconButton(
                icon: _loading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded),
                tooltip: 'تحديث المواقع',
                onPressed: _loading ? null : _refresh,
              ),
            ],
          ),
          body: Column(
            children: [
              if (_error != null)
                Container(
                  width: double.infinity,
                  color: Colors.red.shade50,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(
                      color: Colors.red.shade900,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              SizedBox(
                height: 300,
                child: GoogleMap(
                  initialCameraPosition: const CameraPosition(
                    target: _damascusCenter,
                    zoom: 12.2,
                  ),
                  markers: markers,
                  zoomControlsEnabled: true,
                  onMapCreated: (c) => _mapController = c,
                ),
              ),
              Expanded(
                child: staff.isEmpty
                    ? const Center(
                        child: Text(
                          'لا يوجد موظفون أو لم يتم تطبيق ترحيل 0018 بعد.',
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(12),
                        itemCount: staff.length,
                        itemBuilder: (_, i) {
                          final row = staff[i];
                          final lat = (row['lat'] as num?)?.toDouble();
                          final lng = (row['lng'] as num?)?.toDouble();
                          final onDuty = (row['is_on_duty'] as bool?) ?? false;
                          final activeOrders =
                              (row['active_orders_count'] as num?)?.toInt() ??
                                  0;
                          final hasLoc = lat != null && lng != null;
                          return Card(
                            child: ListTile(
                              leading: CircleAvatar(
                                backgroundColor: onDuty
                                    ? const Color(0xFF10B981)
                                        .withOpacity(0.14)
                                    : Colors.blueGrey.withOpacity(0.14),
                                child: Icon(
                                  row['role'] == 'courier'
                                      ? Icons.delivery_dining_rounded
                                      : Icons.person_pin_circle_rounded,
                                  color: onDuty
                                      ? const Color(0xFF10B981)
                                      : Colors.blueGrey,
                                ),
                              ),
                              title: Text(
                                (row['full_name'] as String?) ?? 'موظف',
                                style: const TextStyle(
                                    fontWeight: FontWeight.w800),
                              ),
                              subtitle: Text(
                                '${_roleAr(row['role'] as String?)} • ${onDuty ? "على رأس العمل" : "خارج الدوام"}'
                                '${activeOrders > 0 ? " • $activeOrders طلب نشط" : ""}\n'
                                '${_timeAgoAr(row['last_location_at'] as String?)}',
                              ),
                              isThreeLine: true,
                              trailing: hasLoc
                                  ? const Icon(
                                      Icons.my_location_rounded,
                                      color: Color(0xFFFF5A1F),
                                    )
                                  : null,
                              onTap: hasLoc
                                  ? () => _mapController?.animateCamera(
                                        CameraUpdate.newLatLngZoom(
                                          LatLng(lat, lng),
                                          15.0,
                                        ),
                                      )
                                  : null,
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
