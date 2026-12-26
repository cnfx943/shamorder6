import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/app_config.dart';
import '../config/maps_config.dart';
import '../models/models.dart';
import '../services/app_state.dart';
import '../services/error_mapper.dart';

class TrackingScreen extends StatefulWidget {
  final AppState appState;
  final String orderId;
  final AppMapType mapType;

  const TrackingScreen({
    super.key,
    required this.appState,
    required this.orderId,
    this.mapType = AppMapType.normal,
  });

  @override
  State<TrackingScreen> createState() => _TrackingScreenState();
}

class _TrackingScreenState extends State<TrackingScreen> {
  final MapController _mapController = MapController();
  Timer? _timer;
  Timer? _locationTimer;
  int _displaySeconds = 0;
  bool _isCancelling = false;
  LatLng? _courierLocation;
  String? _courierName;
  DateTime? _courierUpdatedAt;

  @override
  void initState() {
    super.initState();
    final ord = widget.appState.findOrder(widget.orderId);
    _displaySeconds = ord?.remainingSeconds ?? 0;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final current = widget.appState.findOrder(widget.orderId);
      if (mounted &&
          current != null &&
          !current.status.isTerminal &&
          _displaySeconds > 0) {
        setState(() => _displaySeconds -= 1);
      }
    });
    _pollCourierLocation();
    _locationTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _pollCourierLocation(),
    );
  }

  Future<void> _pollCourierLocation() async {
    if (!AppConfig.isBackendConfigured) return;
    final current = widget.appState.findOrder(widget.orderId);
    if (current != null && current.status.isTerminal) return;
    try {
      final res = await Supabase.instance.client.rpc(
        'get_order_courier_location',
        params: {'p_order_id': widget.orderId},
      );
      if (!mounted) return;
      if (res is List && res.isNotEmpty) {
        final row = Map<String, dynamic>.from(res.first as Map);
        final lat = (row['lat'] as num?)?.toDouble();
        final lng = (row['lng'] as num?)?.toDouble();
        if (lat != null && lng != null) {
          final updated = row['last_location_at'] != null
              ? DateTime.tryParse(row['last_location_at'].toString())?.toLocal()
              : null;
          setState(() {
            _courierLocation = LatLng(lat, lng);
            _courierName = row['driver_name'] as String?;
            _courierUpdatedAt = updated;
          });
        }
      }
    } catch (_) {
      // نتجاهل أخطاء التحديث الدوري بهدوء حتى لا تنقطع تجربة المستخدم
    }
  }

  String _timeAgoAr(DateTime? dt) {
    if (dt == null) return 'الآن';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 10) return 'الآن';
    if (diff.inSeconds < 60) return 'منذ ${diff.inSeconds} ث';
    if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} د';
    return 'منذ ${diff.inHours} س';
  }

  @override
  void dispose() {
    _timer?.cancel();
    _locationTimer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  String _formatClock(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final o = widget.appState.findOrder(widget.orderId);
        if (o == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('تتبع الطلب')),
            body: const Center(child: Text('الطلب غير موجود')),
          );
        }

        final midpoint = _courierLocation ??
            LatLng(
              (o.restaurant.location.latitude + o.customerLocation.latitude) / 2,
              (o.restaurant.location.longitude + o.customerLocation.longitude) /
                  2,
            );
        final hasLiveCourier = _courierLocation != null;

        return Scaffold(
          appBar: AppBar(
            title: Text('حالة الطلب ${o.id}'),
            actions: [
              IconButton(
                tooltip: 'تحديث موقع المندوب',
                icon: const Icon(Icons.refresh_rounded),
                onPressed: _pollCourierLocation,
              ),
            ],
          ),
          body: Column(
            children: [
              Container(
                width: double.infinity,
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: (hasLiveCourier
                                ? Colors.green.shade900
                                : Colors.amber.shade900)
                            .withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: hasLiveCourier
                              ? Colors.greenAccent
                              : Colors.amberAccent,
                        ),
                      ),
                      child: Text(
                        hasLiveCourier
                            ? 'تتبع حي عبر GPS • آخر تحديث: ${_timeAgoAr(_courierUpdatedAt)}'
                            : 'بانتظار مشاركة المندوب لموقعه عبر GPS أثناء التوصيل',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: hasLiveCourier
                              ? Colors.greenAccent
                              : Colors.amberAccent,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      o.status.labelAr,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      o.status.isTerminal
                          ? '00:00'
                          : _formatClock(_displaySeconds),
                      style: const TextStyle(
                        color: Color(0xFFFF5A1F),
                        fontSize: 38,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      'المسافة: ${o.distanceKm} كم • الإجمالي: ${o.total} ل.س',
                      style:
                          const TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                    if (_courierName != null || o.claimedByName != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'المندوب: ${_courierName ?? o.claimedByName}',
                          style: const TextStyle(
                            color: Colors.greenAccent,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    if (o.rejectionReason != null &&
                        o.rejectionReason!.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'السبب: ${o.rejectionReason}',
                          style: const TextStyle(
                              color: Colors.redAccent, fontSize: 12),
                        ),
                      ),
                  ],
                ),
              ),
              Expanded(
                child: Stack(
                  children: [
                    FlutterMap(
                      mapController: _mapController,
                      options: MapOptions(
                        initialCenter: midpoint,
                        initialZoom: 12.6,
                        minZoom: MapsConfig.minZoom,
                        maxZoom: MapsConfig.maxZoomFor(widget.mapType),
                      ),
                      children: [
                        TileLayer(
                          urlTemplate: MapsConfig.tileUrlFor(widget.mapType),
                          userAgentPackageName: MapsConfig.userAgentPackageName,
                          maxZoom: MapsConfig.maxZoomFor(widget.mapType),
                        ),
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: [
                                o.restaurant.location,
                                o.customerLocation
                              ],
                              color: Colors.blueGrey.withValues(alpha: 0.7),
                              strokeWidth: 3,
                            ),
                            if (_courierLocation != null)
                              Polyline(
                                points: [
                                  _courierLocation!,
                                  o.customerLocation
                                ],
                                color: const Color(0xFF10B981),
                                strokeWidth: 4,
                              ),
                          ],
                        ),
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: o.restaurant.location,
                              width: 44,
                              height: 44,
                              alignment: Alignment.topCenter,
                              child: Tooltip(
                                message: o.restaurant.name,
                                child: const Icon(
                                  Icons.location_pin,
                                  color: Color(0xFFFF5A1F),
                                  size: 42,
                                ),
                              ),
                            ),
                            Marker(
                              point: o.customerLocation,
                              width: 44,
                              height: 44,
                              alignment: Alignment.topCenter,
                              child: const Tooltip(
                                message: 'موقع التوصيل',
                                child: Icon(
                                  Icons.location_pin,
                                  color: Colors.blueAccent,
                                  size: 42,
                                ),
                              ),
                            ),
                            if (_courierLocation != null)
                              Marker(
                                point: _courierLocation!,
                                width: 46,
                                height: 46,
                                alignment: Alignment.center,
                                child: Tooltip(
                                  message:
                                      'المندوب: ${_courierName ?? o.claimedByName ?? ""}',
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF10B981),
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 3,
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black
                                              .withValues(alpha: 0.25),
                                          blurRadius: 8,
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.delivery_dining_rounded,
                                      color: Colors.white,
                                      size: 24,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    if (_courierLocation != null)
                      Positioned(
                        bottom: 12,
                        left: 12,
                        child: FloatingActionButton.small(
                          heroTag: 'center_courier_btn',
                          backgroundColor: const Color(0xFF10B981),
                          onPressed: () =>
                              _mapController.move(_courierLocation!, 15.0),
                          child: const Icon(
                            Icons.delivery_dining_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: o.status.canCustomerCancel
                    ? SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          icon: const Icon(Icons.cancel_outlined,
                              color: Colors.red),
                          label: Text(
                            _isCancelling
                                ? 'جارٍ إلغاء الطلب...'
                                : 'إلغاء الطلب (متاح قبل بدء التحضير)',
                            style: const TextStyle(color: Colors.red),
                          ),
                          onPressed: _isCancelling
                              ? null
                              : () async {
                                  if (widget.appState.repository != null) {
                                    setState(() => _isCancelling = true);
                                    try {
                                      await widget.appState.cancelOrderRemote(
                                        orderId: o.id,
                                        reason: 'إلغاء من الزبون',
                                      );
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                              'تم إلغاء الطلب على الخادم.'),
                                        ),
                                      );
                                    } catch (e) {
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                              ErrorMapper.toArabicMessage(e)),
                                          backgroundColor: Colors.red,
                                        ),
                                      );
                                    } finally {
                                      if (mounted) {
                                        setState(() => _isCancelling = false);
                                      }
                                    }
                                    return;
                                  }
                                  if (kReleaseMode ||
                                      !AppConfig.enableLocalDemo) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                          'الخادم غير متصل. لا يمكن إلغاء الطلب محلياً في الإنتاج.',
                                        ),
                                        backgroundColor: Colors.red,
                                      ),
                                    );
                                    return;
                                  }
                                  widget.appState.cancelOrderByCustomer(o.id);
                                },
                        ),
                      )
                    : Text(
                        o.status.isTerminal
                            ? 'انتهت حالة هذا الطلب'
                            : 'يتحدث موقع المندوب تلقائياً كل 10 ثوانٍ عند تفعيل مشاركة الموقع.',
                        style: const TextStyle(
                            color: Colors.black54, fontSize: 12.5),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
