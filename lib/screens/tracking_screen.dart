import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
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
  Timer? _timer;
  int _displaySeconds = 0;
  bool _isCancelling = false;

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
  }

  @override
  void dispose() {
    _timer?.cancel();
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

        final midpoint = LatLng(
          (o.restaurant.location.latitude + o.customerLocation.latitude) / 2,
          (o.restaurant.location.longitude + o.customerLocation.longitude) / 2,
        );

        return Scaffold(
          appBar: AppBar(title: Text('حالة الطلب ${o.id}')),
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
                        color: Colors.amber.shade900.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.amberAccent),
                      ),
                      child: const Text(
                        'التتبع الحي لموقع المندوب عبر GPS غير منفّذ بعد — تُعرض حالة الطلب الفعلية من الخادم فقط',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.amberAccent,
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
                    if (o.claimedByName != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          'المندوب: ${o.claimedByName}',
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
                child: FlutterMap(
                  options: MapOptions(
                    initialCenter: midpoint,
                    initialZoom: 12.2,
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
                          points: [o.restaurant.location, o.customerLocation],
                          color: Colors.blueGrey,
                          strokeWidth: 3,
                        ),
                      ],
                    ),
                    // لا يُعرض مؤشر مندوب محسوب لأن التتبع الحي عبر GPS غير منفّذ بعد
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
                      ],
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
                            : 'تُحدّث حالة الطلب من الخادم عند تغييرها من المتجر أو المندوب.',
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
