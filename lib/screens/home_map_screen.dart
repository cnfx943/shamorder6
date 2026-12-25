import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'login_screen.dart';
import '../config/maps_config.dart';
import '../data/damascus_data.dart';
import '../models/models.dart';
import '../services/app_state.dart';
import '../services/error_mapper.dart';
import 'cart_screen.dart';
import 'settings_screen.dart';
import 'tracking_screen.dart';

class HomeMapScreen extends StatefulWidget {
  final AppState appState;
  final String userName;
  final String userPhone;

  const HomeMapScreen({
    super.key,
    required this.appState,
    required this.userName,
    required this.userPhone,
  });

  @override
  State<HomeMapScreen> createState() => _HomeMapScreenState();
}

class _HomeMapScreenState extends State<HomeMapScreen> {
  GoogleMapController? _mapController;
  LatLng _customerLocation = const LatLng(33.5130, 36.2920);
  String _customerLabel = 'مركز دمشق';
  String _categoryFilter = 'الكل';
  Restaurant? _selectedRestaurant;
  MapType _mapType = MapType.satellite;
  bool _gpsReady = false;
  bool _gpsLoading = false;
  String? _activeOrderId;

  static const _categories = [
    'الكل',
    'مطعم',
    'سوبر ماركت',
    'شاورما',
    'مشاوي',
    'بيتزا وبرغر'
  ];

  @override
  void initState() {
    super.initState();
    _selectedRestaurant = widget.appState.restaurants.isNotEmpty
        ? widget.appState.restaurants.first
        : null;
    _locateCurrentGps(silentIfDenied: true);
  }

  @override
  void dispose() {
    _mapController?.dispose();
    super.dispose();
  }

  void _showMsg(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: isError ? Colors.red.shade700 : null,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _locateCurrentGps({bool silentIfDenied = false}) async {
    if (_gpsLoading) return;
    setState(() => _gpsLoading = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        if (!silentIfDenied) {
          _showMsg('خدمة الموقع (GPS) متوقفة. فعّلها أو حدد موقعك على الخريطة.',
              isError: true);
        }
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (!silentIfDenied) {
          _showMsg('لم يتم منح إذن الموقع. يمكنك النقر أو السحب على الخريطة.',
              isError: true);
        }
        return;
      }
      if (mounted) setState(() => _gpsReady = true);
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      if (!mounted) return;
      final pt = LatLng(pos.latitude, pos.longitude);
      setState(() {
        _customerLocation = pt;
        _customerLabel = 'موقعي الحالي (GPS)';
      });
      _mapController?.animateCamera(CameraUpdate.newLatLngZoom(pt, 14.2));
    } catch (_) {
      if (!silentIfDenied) {
        _showMsg('تعذّر تحديد موقعك حالياً. حاول مرة أخرى أو اختر من الخريطة.',
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _gpsLoading = false);
    }
  }

  Future<void> _handleAddToCart(Restaurant rest, MenuItem item) async {
    if (widget.appState.needsCartClearForStore(rest)) {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('تغيير المتجر؟'),
          content: Text(
            'السلة تحتوي على أصناف من "${widget.appState.cartRestaurant?.name}". '
            'هل تريد إفراغ السلة الحالية وإضافة "${item.name}" من "${rest.name}"؟',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('إفراغ وإضافة'),
            ),
          ],
        ),
      );
      if (confirm != true) return;
      widget.appState.addToCartRemote(rest, item).catchError((Object e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ErrorMapper.toArabicMessage(e)), backgroundColor: Colors.red),
        );
      });
    } else {
      widget.appState.addToCartRemote(rest, item).catchError((Object e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ErrorMapper.toArabicMessage(e)), backgroundColor: Colors.red),
        );
      });
    }
    _showMsg('تمت إضافة ${item.name} إلى السلة');
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final stores = widget.appState.restaurants.where((r) {
          if (_categoryFilter == 'الكل') return true;
          return r.type == _categoryFilter || r.category == _categoryFilter;
        }).toList();

        final selected = _selectedRestaurant != null &&
                widget.appState.findRestaurant(_selectedRestaurant!.id) != null
            ? widget.appState.findRestaurant(_selectedRestaurant!.id)
            : (widget.appState.restaurants.isNotEmpty
                ? widget.appState.restaurants.first
                : null);

        final metrics = selected != null
            ? widget.appState.calculator.calculate(selected, _customerLocation)
            : null;
        final coveredZone = widget.appState.calculator
            .findZone(_customerLocation, damascusZones);
        final activeOrder = _activeOrderId != null
            ? widget.appState.findOrder(_activeOrderId!)
            : null;
        final profile = widget.appState.currentProfile;
        final hasValidSession =
            (widget.appState.authService?.hasActiveSession ?? false) &&
                profile != null;

        return Scaffold(
          appBar: AppBar(
            title: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('شام أوردر',
                    style:
                        TextStyle(fontWeight: FontWeight.w900, fontSize: 18)),
                Text(
                  '${widget.userName} • ${coveredZone?.name ?? "خارج نطاق التغطية"}',
                  style: TextStyle(
                    fontSize: 11,
                    color: coveredZone == null
                        ? Colors.red.shade700
                        : Colors.black54,
                  ),
                ),
              ],
            ),
            actions: [
              if (hasValidSession)
                IconButton(
                  icon: const Icon(Icons.settings_outlined),
                  tooltip: 'الحساب والإعدادات',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) =>
                            SettingsScreen(appState: widget.appState),
                      ),
                    );
                  },
                )
              else
                IconButton(
                  icon: const Icon(Icons.login_rounded),
                  tooltip: 'تسجيل الدخول',
                  onPressed: () {
                    Navigator.of(context).pushAndRemoveUntil(
                      MaterialPageRoute(
                        builder: (_) =>
                            LoginScreen(appState: widget.appState),
                      ),
                      (_) => false,
                    );
                  },
                ),
              if (activeOrder != null)
                IconButton(
                  icon:
                      const Icon(Icons.delivery_dining, color: Colors.green),
                  tooltip: 'تتبع طلبي النشط',
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => TrackingScreen(
                          appState: widget.appState,
                          orderId: activeOrder.id,
                          mapType: _mapType,
                        ),
                      ),
                    );
                  },
                ),
              IconButton(
                icon: Badge(
                  isLabelVisible: widget.appState.cartItemCount > 0,
                  label: Text('${widget.appState.cartItemCount}'),
                  child: const Icon(Icons.shopping_bag_outlined),
                ),
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => CartScreen(
                        appState: widget.appState,
                        customerName: widget.userName,
                        customerPhone: widget.userPhone,
                        customerLocation: _customerLocation,
                        customerLabel: _customerLabel,
                        onOrderPlaced: (order) {
                          setState(() => _activeOrderId = order.id);
                          Navigator.of(context).pushReplacement(
                            MaterialPageRoute(
                              builder: (_) => TrackingScreen(
                                appState: widget.appState,
                                orderId: order.id,
                                mapType: _mapType,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
          body: Column(
            children: [
              // Zones Bar (18 areas preserved verbatim)
              SizedBox(
                height: 42,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  scrollDirection: Axis.horizontal,
                  itemCount: damascusZones.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final z = damascusZones[i];
                    return ChoiceChip(
                      label: Text(z.name,
                          style: const TextStyle(
                              fontSize: 11.5, fontWeight: FontWeight.bold)),
                      selected: _customerLabel == z.name,
                      onSelected: (_) {
                        setState(() {
                          _customerLocation = z.center;
                          _customerLabel = z.name;
                        });
                        _mapController?.animateCamera(
                            CameraUpdate.newLatLngZoom(z.center, 12.6));
                      },
                    );
                  },
                ),
              ),
              // Google Map
              SizedBox(
                height: 260,
                child: Stack(
                  children: [
                    GoogleMap(
                      initialCameraPosition: CameraPosition(
                        target: _customerLocation,
                        zoom: MapsConfig.defaultZoom,
                      ),
                      mapType: _mapType,
                      myLocationEnabled: _gpsReady,
                      myLocationButtonEnabled: false,
                      zoomControlsEnabled: true,
                      onMapCreated: (c) => _mapController = c,
                      onTap: (p) => setState(() {
                        _customerLocation = p;
                        _customerLabel = 'موقع مخصص على الخريطة';
                      }),
                      circles: damascusZones
                          .map((z) => Circle(
                                circleId: CircleId(z.id),
                                center: z.center,
                                radius: z.radiusMeters,
                                fillColor: z.color.withValues(alpha: 0.08),
                                strokeColor: z.color.withValues(alpha: 0.6),
                                strokeWidth: 2,
                              ))
                          .toSet(),
                      polylines: selected == null
                          ? {}
                          : {
                              Polyline(
                                polylineId: const PolylineId('route'),
                                points: [selected.location, _customerLocation],
                                color: const Color(0xFFFF5A1F),
                                width: 4,
                              ),
                            },
                      markers: {
                        ...widget.appState.restaurants.map(
                          (r) => Marker(
                            markerId: MarkerId(r.id),
                            position: r.location,
                            icon: BitmapDescriptor.defaultMarkerWithHue(
                              r.type == 'سوبر ماركت'
                                  ? BitmapDescriptor.hueViolet
                                  : BitmapDescriptor.hueOrange,
                            ),
                            infoWindow: InfoWindow(
                              title: r.name,
                              snippet:
                                  '${r.type} • ${zoneNameById(r.zoneId)} • ${r.prepMinutes} د',
                            ),
                            onTap: () =>
                                setState(() => _selectedRestaurant = r),
                          ),
                        ),
                        Marker(
                          markerId: const MarkerId('customer'),
                          position: _customerLocation,
                          draggable: true,
                          icon: BitmapDescriptor.defaultMarkerWithHue(
                              BitmapDescriptor.hueAzure),
                          onDragEnd: (p) => setState(() {
                            _customerLocation = p;
                            _customerLabel = 'موقع مخصص على الخريطة';
                          }),
                        ),
                      },
                    ),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(3),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _mapBtn(MapType.satellite, 'قمر صناعي'),
                              _mapBtn(MapType.normal, 'خريطة'),
                              _mapBtn(MapType.terrain, 'تضاريس'),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      bottom: 10,
                      left: 10,
                      child: FloatingActionButton.small(
                        heroTag: 'gps_btn',
                        backgroundColor: Colors.white,
                        onPressed: () =>
                            _locateCurrentGps(silentIfDenied: false),
                        child: _gpsLoading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.my_location,
                                color: Colors.blueAccent),
                      ),
                    ),
                    if (metrics != null)
                      Positioned(
                        bottom: 10,
                        right: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.95),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${metrics.distanceKm} كم • ${metrics.etaMin}-${metrics.etaMax} د • ${metrics.feeSyp} ل.س',
                            style: const TextStyle(
                                fontSize: 11.5, fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (coveredZone == null)
                Container(
                  width: double.infinity,
                  color: Colors.amber.shade100,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  child: const Text(
                    'الموقع المحدد خارج دوائر التغطية الـ 18. يرجى اختيار موقع داخل منطقة مغطاة لإتمام الطلب.',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              // Categories Bar
              SizedBox(
                height: 44,
                child: ListView.separated(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  scrollDirection: Axis.horizontal,
                  itemCount: _categories.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 6),
                  itemBuilder: (_, i) {
                    final cat = _categories[i];
                    return FilterChip(
                      label: Text(cat,
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.bold)),
                      selected: _categoryFilter == cat,
                      onSelected: (_) => setState(() => _categoryFilter = cat),
                    );
                  },
                ),
              ),
              // Stores & Menus
              Expanded(
                child: stores.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.appState.isSyncing)
                                const CircularProgressIndicator()
                              else ...[
                                Icon(
                                  widget.appState.lastSyncError != null
                                      ? Icons.cloud_off_rounded
                                      : Icons.storefront_outlined,
                                  size: 46,
                                  color: const Color(0xFFFF5A1F),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  widget.appState.lastSyncError ??
                                      'لا توجد متاجر متاحة في هذا التصنيف حالياً.',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF4A3F38),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                FilledButton.tonalIcon(
                                  onPressed: () =>
                                      widget.appState.syncFromBackend(),
                                  icon: const Icon(Icons.refresh_rounded,
                                      size: 18),
                                  label: const Text('تحديث القائمة'),
                                ),
                              ],
                            ],
                          ),
                        ),
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.all(10),
                        itemCount: stores.length,
                        itemBuilder: (_, idx) {
                          final r = stores[idx];
                          final m = widget.appState.calculator
                              .calculate(r, _customerLocation);
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: ExpansionTile(
                              leading: CircleAvatar(
                                backgroundColor: r.type == 'سوبر ماركت'
                                    ? const Color(0xFFEDE9FE)
                                    : const Color(0xFFFFF1EB),
                                child: Icon(
                                  r.type == 'سوبر ماركت'
                                      ? Icons.local_grocery_store
                                      : Icons.restaurant,
                                  color: r.type == 'سوبر ماركت'
                                      ? Colors.deepPurple
                                      : const Color(0xFFFF5A1F),
                                ),
                              ),
                              title: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      r.name,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          fontSize: 14),
                                    ),
                                  ),
                                  Container(
                                    margin: const EdgeInsets.only(right: 6),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: r.isOpen
                                          ? const Color(0xFFECFDF5)
                                          : const Color(0xFFFEF2F2),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      r.isOpen ? 'مفتوح' : 'مغلق',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: r.isOpen
                                            ? const Color(0xFF059669)
                                            : const Color(0xFFDC2626),
                                      ),
                                    ),
                                  ),
                                  if (r.badge.isNotEmpty)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFFF1EB),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        r.badge,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFFE04810),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                              subtitle: Text(
                                '${r.type} • ${zoneNameById(r.zoneId)} • ★ ${r.rating} • ${m.distanceKm} كم • ${m.feeSyp} ل.س',
                                style: const TextStyle(fontSize: 11),
                              ),
                              onExpansionChanged: (open) {
                                if (open) {
                                  setState(() => _selectedRestaurant = r);
                                }
                              },
                              children: r.menu
                                  .where((item) => item.isAvailable)
                                  .map(
                                    (item) => ListTile(
                                      title: Text(item.name,
                                          style: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13)),
                                      subtitle: Text(
                                        '${item.description} — ${item.priceSyp} ل.س',
                                        style: const TextStyle(fontSize: 11),
                                      ),
                                      trailing: FilledButton(
                                        onPressed: r.isOpen
                                            ? () => _handleAddToCart(r, item)
                                            : null,
                                        child: const Text('إضافة'),
                                      ),
                                    ),
                                  )
                                  .toList(),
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

  Widget _mapBtn(MapType type, String label) {
    final active = _mapType == type;
    return InkWell(
      onTap: () => setState(() => _mapType = type),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: active ? Colors.blueAccent : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.bold,
            color: active ? Colors.white : Colors.black87,
          ),
        ),
      ),
    );
  }
}
