import 'package:flutter/foundation.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../config/app_config.dart';
import '../models/models.dart';
import '../services/app_state.dart';
import '../services/auth_service.dart';
import '../data/damascus_data.dart';
import '../services/error_mapper.dart';
import '../services/phone_utils.dart';
import '../services/support_contact_service.dart';
import 'employee_id_upload_screen.dart';
import 'location_picker_screen.dart';
import 'login_screen.dart';
import 'privacy_policy_screen.dart';
import 'staff_locations_map_screen.dart';
import 'tracking_screen.dart';

/// شاشة الحساب ولوحة الإدارة والعمليات التفاعلية (v4.0):
/// - واجهة عصرية لكل دور: العميل، المتجر، المندوب، المحاسب، المدير.
/// - المدير يتتبع جميع الطلبات مع فلاتر حالة وبحث وفتح خريطة التتبع مباشرة.
/// - المدير يراجع صور هويات الموظفين (قبول / رفض) ويغيّر كلمات سر الموظفين بأمان عبر Edge Function.
/// - الموظف يرفع صورة هويته مباشرةً من حسابه.
class SettingsScreen extends StatefulWidget {
  final AppState appState;
  const SettingsScreen({super.key, required this.appState});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _isBusy = false;
  String _adminOrderFilter = 'all';
  final TextEditingController _searchCtrl = TextEditingController();
  Timer? _staffLocationTimer;
  bool _sendingLocation = false;

  bool get _hasBackend => widget.appState.repository != null;

  @override
  void initState() {
    super.initState();
    // Coming back to this screen while still on duty: resume location pings.
    if (widget.appState.isOnDuty && widget.appState.repository != null) {
      _staffLocationTimer = Timer.periodic(
        const Duration(seconds: 20),
        (_) => _sendCurrentStaffLocation(),
      );
    }
  }

  @override
  void dispose() {
    _staffLocationTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendCurrentStaffLocation() async {
    if (_sendingLocation || !mounted) return;
    _sendingLocation = true;
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 12),
        ),
      );
      await widget.appState.recordStaffLocationRemote(
        lat: pos.latitude,
        lng: pos.longitude,
        accuracyMeters: pos.accuracy,
      );
    } catch (_) {
      // Keep UI responsive; next tick will retry while on duty.
    } finally {
      _sendingLocation = false;
    }
  }

  Future<void> _toggleDutyTracking(bool enable) async {
    if (!enable) {
      _staffLocationTimer?.cancel();
      _staffLocationTimer = null;
      await _runRemoteAction(
        () => widget.appState.setStaffDutyStatusRemote(false),
        successMessage: 'تم إيقاف الدوام ومشاركة الموقع.',
      );
      return;
    }

    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('يرجى تفعيل خدمة الموقع (GPS) أولاً.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }
    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('يجب منح إذن الموقع لبدء الدوام ومشاركة موقعك.'),
          backgroundColor: Colors.red.shade700,
        ),
      );
      return;
    }

    await _runRemoteAction(
      () async {
        await widget.appState.setStaffDutyStatusRemote(true);
        await _sendCurrentStaffLocation();
      },
      successMessage: 'تم بدء الدوام وتفعيل مشاركة الموقع.',
    );
    _staffLocationTimer?.cancel();
    _staffLocationTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _sendCurrentStaffLocation(),
    );
  }

  Future<void> _runRemoteAction(
    Future<void> Function() action, {
    required String successMessage,
  }) async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(successMessage),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ErrorMapper.toArabicMessage(e)),
          backgroundColor: Colors.red.shade700,
        ),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _promptAcceptOrder(ActiveOrder ord) async {
    final prepCtrl = TextEditingController(text: '${ord.restaurant.prepMinutes}');
    try {
      final mins = await showDialog<int>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('قبول الطلب وتحديد وقت التحضير'),
          content: TextField(
            controller: prepCtrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'وقت التحضير (5 إلى 180 دقيقة)',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, int.tryParse(prepCtrl.text.trim())),
              child: const Text('تأكيد القبول'),
            ),
          ],
        ),
      );
      if (mins == null) return;
      if (mins < 5 || mins > 180) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('يجب أن يكون وقت التحضير بين 5 و180 دقيقة.'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
      await _runRemoteAction(
        () => widget.appState.storeRespondOrderRemote(
          orderId: ord.id,
          accept: true,
          prepMinutes: mins,
        ),
        successMessage: 'تم قبول الطلب وبدء التحضير ($mins د).',
      );
    } finally {
      prepCtrl.dispose();
    }
  }

  Future<void> _promptChangeEmployeePassword(Map<String, dynamic> emp) async {
    final passCtrl = TextEditingController();
    final confirmCtrl = TextEditingController();
    final formKey = GlobalKey<FormState>();
    try {
      final newPass = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('تغيير كلمة سر: ${emp['full_name'] ?? ''}'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: passCtrl,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'كلمة السر الجديدة (8 أحرف فأكثر)',
                    prefixIcon: Icon(Icons.lock_reset_rounded),
                  ),
                  validator: (v) => (v == null || v.length < 8)
                      ? 'يجب أن تكون 8 أحرف على الأقل'
                      : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: confirmCtrl,
                  obscureText: true,
                  textDirection: TextDirection.ltr,
                  decoration: const InputDecoration(
                    labelText: 'تأكيد كلمة السر',
                    prefixIcon: Icon(Icons.check_circle_outline),
                  ),
                  validator: (v) => v != passCtrl.text ? 'كلمتا السر غير متطابقتين' : null,
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () {
                if (formKey.currentState!.validate()) {
                  Navigator.pop(ctx, passCtrl.text);
                }
              },
              child: const Text('حفظ كلمة السر'),
            ),
          ],
        ),
      );
      if (newPass == null) return;
      await _runRemoteAction(
        () => widget.appState.adminSetEmployeePasswordRemote(
          userId: emp['id'] as String,
          newPassword: newPass,
        ),
        successMessage: 'تم تحديث كلمة سر الموظف بنجاح.',
      );
    } finally {
      passCtrl.dispose();
      confirmCtrl.dispose();
    }
  }

  Future<void> _promptDeleteEmployee(Map<String, dynamic> emp) async {
    final empId = emp['id'] as String?;
    final empName = (emp['full_name'] as String?) ?? 'هذا الموظف';
    final empPhone = (emp['phone'] as String?) ?? '';
    if (empId == null || empId.isEmpty) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الموظف'),
        content: Text(
          'هل أنت متأكد من حذف «$empName» ($empPhone) من قائمة الموظفين؟\n\nسيتم سحب صلاحياته وإيقاف حسابه فوراً مع الحفاظ على سجل الطلبات السابقة.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('نعم، حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _isBusy = true);
    try {
      await Supabase.instance.client.rpc(
        'admin_delete_employee',
        params: {'p_employee_id': empId},
      );
      await widget.appState.loadAuthenticatedData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم حذف الموظف «$empName» بنجاح.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(ErrorMapper.toArabicMessage(e)),
            backgroundColor: Colors.red.shade700,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _reviewEmployeeId(Map<String, dynamic> emp) async {
    final path = emp['id_card_path'] as String?;
    if (path == null || path.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الموظف لم يرفع صورة الهوية بعد.')),
      );
      return;
    }
    setState(() => _isBusy = true);
    String? signedUrl;
    try {
      signedUrl = await widget.appState.adminGetEmployeeIdSignedUrl(path);
    } catch (e) {
      if (!mounted) return;
      setState(() => _isBusy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ErrorMapper.toArabicMessage(e)),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() => _isBusy = false);

    final reasonCtrl = TextEditingController();
    try {
      final decision = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('هوية: ${emp['full_name'] ?? ''}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Image.network(
                    signedUrl!,
                    height: 220,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(
                      height: 120,
                      child: Center(child: Text('تعذر تحميل الصورة')),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'سبب الرفض (اختياري عند الرفض)',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إغلاق'),
            ),
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx, 'rejected'),
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
              child: const Text('رفض'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, 'approved'),
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF10B981)),
              child: const Text('اعتماد'),
            ),
          ],
        ),
      );
      if (decision == null) return;
      await _runRemoteAction(
        () => widget.appState.adminReviewEmployeeIdRemote(
          userId: emp['id'] as String,
          status: decision,
          reason: decision == 'rejected' ? reasonCtrl.text.trim() : null,
        ),
        successMessage: decision == 'approved'
            ? 'تم اعتماد هوية الموظف بنجاح.'
            : 'تم رفض الهوية وإبلاغ الموظف لإعادة الرفع.',
      );
    } finally {
      reasonCtrl.dispose();
    }
  }

  Future<void> _promptShamCashSettings() async {
    final holderCtrl =
        TextEditingController(text: widget.appState.shamCashHolder);
    final codeCtrl = TextEditingController(text: widget.appState.shamCashCode);
    var currentQrUrl = widget.appState.shamCashQrUrl;
    var uploadingQr = false;
    final formKey = GlobalKey<FormState>();
    try {
      final result = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('إعدادات حساب وQR شام كاش'),
            content: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (currentQrUrl.isNotEmpty)
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.network(
                          currentQrUrl,
                          width: 150,
                          height: 150,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const SizedBox(
                            height: 90,
                            child: Center(child: Text('تعذر تحميل صورة QR')),
                          ),
                        ),
                      )
                    else
                      Container(
                        width: 140,
                        height: 110,
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF1EB),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: const Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.qr_code_2_rounded,
                                size: 42, color: Color(0xFFFF5A1F)),
                            SizedBox(height: 4),
                            Text('لا توجد صورة QR بعد',
                                style: TextStyle(fontSize: 11.5)),
                          ],
                        ),
                      ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: uploadingQr
                          ? null
                          : () async {
                              final picker = ImagePicker();
                              final picked = await picker.pickImage(
                                source: ImageSource.gallery,
                                imageQuality: 85,
                                maxWidth: 1024,
                              );
                              if (picked == null) return;
                              setLocal(() => uploadingQr = true);
                              try {
                                final bytes = await picked.readAsBytes();
                                final lower = picked.name.toLowerCase();
                                final mime = lower.endsWith('.png')
                                    ? 'image/png'
                                    : (lower.endsWith('.webp')
                                        ? 'image/webp'
                                        : 'image/jpeg');
                                final url = await widget.appState
                                    .adminUploadShamCashQrRemote(
                                  fileName: picked.name,
                                  bytes: bytes,
                                  contentType: mime,
                                );
                                setLocal(() => currentQrUrl = url);
                              } catch (e) {
                                if (ctx.mounted) {
                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                          ErrorMapper.toArabicMessage(e)),
                                      backgroundColor: Colors.red.shade700,
                                    ),
                                  );
                                }
                              } finally {
                                if (ctx.mounted) {
                                  setLocal(() => uploadingQr = false);
                                }
                              }
                            },
                      icon: uploadingQr
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.upload_rounded, size: 18),
                      label: Text(
                        currentQrUrl.isEmpty
                            ? 'رفع صورة QR'
                            : 'تغيير صورة QR',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: holderCtrl,
                      decoration: const InputDecoration(
                        labelText: 'اسم صاحب الحساب',
                        prefixIcon: Icon(Icons.person_outline_rounded),
                      ),
                      validator: (v) => (v == null || v.trim().length < 2)
                          ? 'أدخل اسماً صالحاً'
                          : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: codeCtrl,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'كود / رقم حساب شام كاش',
                        prefixIcon: Icon(Icons.qr_code_rounded),
                      ),
                      validator: (v) => (v == null || v.trim().length < 3)
                          ? 'أدخل كود شام كاش'
                          : null,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: uploadingQr
                    ? null
                    : () {
                        if (formKey.currentState!.validate()) {
                          Navigator.pop(ctx, true);
                        }
                      },
                child: const Text('حفظ للجميع'),
              ),
            ],
          ),
        ),
      );
      if (result != true) return;
      await _runRemoteAction(
        () => widget.appState.adminUpdateShamCashSettingsRemote(
          holderName: holderCtrl.text.trim(),
          accountCode: codeCtrl.text.trim(),
          qrUrl: currentQrUrl,
        ),
        successMessage: 'تم حفظ حساب وQR شام كاش وسيظهر لجميع المستخدمين.',
      );
    } finally {
      holderCtrl.dispose();
      codeCtrl.dispose();
    }
  }

  Future<void> _promptDeliveryFeeRule({String? initialZoneId}) async {
    final zones = widget.appState.zones;
    if (zones.isEmpty) return;
    var selectedZoneId = initialZoneId ?? zones.first.id;
    Map<String, dynamic>? findRule(String zid) {
      for (final r in widget.appState.serverFeeRules) {
        if (r['zone_id'] == zid) return r;
      }
      return null;
    }

    final initRule = findRule(selectedZoneId);
    final baseCtrl =
        TextEditingController(text: '${initRule?['base_fee_syp'] ?? 5000}');
    final perKmCtrl =
        TextEditingController(text: '${initRule?['per_km_fee_syp'] ?? 2500}');
    final minCtrl =
        TextEditingController(text: '${initRule?['min_fee_syp'] ?? 5000}');
    final maxCtrl = TextEditingController(
        text: initRule?['max_fee_syp'] != null
            ? '${initRule!['max_fee_syp']}'
            : '');
    final roadCtrl =
        TextEditingController(text: '${initRule?['road_factor'] ?? 1.25}');
    final formKey = GlobalKey<FormState>();

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('تعديل أسعار التوصيل للمنطقة'),
            content: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      value: selectedZoneId,
                      decoration: const InputDecoration(labelText: 'المنطقة'),
                      items: zones
                          .map((z) => DropdownMenuItem(
                                value: z.id,
                                child: Text(z.name),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setLocal(() {
                          selectedZoneId = v;
                          final r = findRule(v);
                          baseCtrl.text = '${r?['base_fee_syp'] ?? 5000}';
                          perKmCtrl.text = '${r?['per_km_fee_syp'] ?? 2500}';
                          minCtrl.text = '${r?['min_fee_syp'] ?? 5000}';
                          maxCtrl.text = r?['max_fee_syp'] != null
                              ? '${r!['max_fee_syp']}'
                              : '';
                          roadCtrl.text = '${r?['road_factor'] ?? 1.25}';
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: baseCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'الأجرة الأساسية (ل.س)'),
                      validator: (v) =>
                          (int.tryParse((v ?? '').trim()) ?? -1) < 0 ? 'رقم غير صالح' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: perKmCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'سعر الكيلومتر (ل.س)'),
                      validator: (v) =>
                          (int.tryParse((v ?? '').trim()) ?? -1) < 0 ? 'رقم غير صالح' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: minCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'الحد الأدنى (ل.س)'),
                      validator: (v) =>
                          (int.tryParse((v ?? '').trim()) ?? -1) < 0 ? 'رقم غير صالح' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: maxCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'الحد الأقصى (اختياري)'),
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: roadCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'معامل الطريق (≥ 1.0)'),
                      validator: (v) =>
                          (double.tryParse((v ?? '').trim()) ?? 0) < 1.0 ? 'يجب أن يكون ≥ 1.0' : null,
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  if (formKey.currentState!.validate()) {
                    Navigator.pop(ctx, true);
                  }
                },
                child: const Text('حفظ الأسعار'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true) return;
      final maxRaw = maxCtrl.text.trim();
      await _runRemoteAction(
        () => widget.appState.adminUpdateFeeRuleRemote(
          zoneId: selectedZoneId,
          baseFeeSyp: int.parse(baseCtrl.text.trim()),
          perKmFeeSyp: int.parse(perKmCtrl.text.trim()),
          minFeeSyp: int.parse(minCtrl.text.trim()),
          maxFeeSyp: maxRaw.isEmpty ? null : int.tryParse(maxRaw),
          roadFactor: double.parse(roadCtrl.text.trim()),
        ),
        successMessage: 'تم تحديث أسعار التوصيل للمنطقة بنجاح.',
      );
    } finally {
      baseCtrl.dispose();
      perKmCtrl.dispose();
      minCtrl.dispose();
      maxCtrl.dispose();
      roadCtrl.dispose();
    }
  }

  Future<void> _promptStoreForm({Map<String, dynamic>? existing}) async {
    final zones = widget.appState.zones;
    if (zones.isEmpty) return;
    final isEdit = existing != null;
    final initZoneId = (existing?['zone_id'] as String?) ?? zones.first.id;
    DeliveryZone findZone(String id) {
      for (final z in zones) {
        if (z.id == id) return z;
      }
      return zones.first;
    }

    final existingRest = isEdit
        ? widget.appState.findRestaurant(existing['id'] as String)
        : null;
    final initZone = findZone(initZoneId);
    final nameCtrl =
        TextEditingController(text: (existing?['name'] as String?) ?? '');
    final prepCtrl = TextEditingController(
        text: '${existing?['prep_minutes'] ?? 20}');
    final badgeCtrl =
        TextEditingController(text: (existing?['badge'] as String?) ?? '');
    final commCtrl = TextEditingController(
        text: '${existing?['commission_rate'] ?? 10}');
    final latCtrl = TextEditingController(
        text: '${existingRest?.location.latitude ?? initZone.center.latitude}');
    final lngCtrl = TextEditingController(
        text: '${existingRest?.location.longitude ?? initZone.center.longitude}');
    var selectedZoneId = initZoneId;
    var storeType = (existing?['type'] as String?) ?? 'restaurant';
    var isOpen = (existing?['is_open'] as bool?) ?? true;
    var isActive = (existing?['is_active'] as bool?) ?? true;
    String? storeImageUrl = (existing?['image_url'] as String?) ?? existingRest?.imageUrl;
    var uploadingStoreImage = false;
    var storeImageChanged = false;
    final formKey = GlobalKey<FormState>();

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: Text(isEdit ? 'تعديل المتجر' : 'إضافة مطعم / متجر جديد'),
            content: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'اسم المطعم أو المتجر'),
                      validator: (v) =>
                          (v == null || v.trim().length < 2) ? 'أدخل اسماً صالحاً' : null,
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: storeType,
                      decoration: const InputDecoration(labelText: 'النوع'),
                      items: const [
                        DropdownMenuItem(value: 'restaurant', child: Text('مطعم')),
                        DropdownMenuItem(value: 'supermarket', child: Text('سوبر ماركت')),
                      ],
                      onChanged: (v) {
                        if (v != null) setLocal(() => storeType = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: selectedZoneId,
                      decoration: const InputDecoration(labelText: 'المنطقة'),
                      items: zones
                          .map((z) => DropdownMenuItem(
                                value: z.id,
                                child: Text(z.name),
                              ))
                          .toList(),
                      onChanged: (v) {
                        if (v == null) return;
                        setLocal(() {
                          selectedZoneId = v;
                          if (!isEdit) {
                            final z = findZone(v);
                            latCtrl.text = '${z.center.latitude}';
                            lngCtrl.text = '${z.center.longitude}';
                          }
                        });
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: prepCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: 'وقت التحضير (5-180 دقيقة)'),
                      validator: (v) {
                        final n = int.tryParse((v ?? '').trim());
                        return (n == null || n < 5 || n > 180) ? 'بين 5 و180 دقيقة' : null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: commCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(labelText: 'نسبة العمولة % (0-100)'),
                      validator: (v) {
                        final n = double.tryParse((v ?? '').trim());
                        return (n == null || n < 0 || n > 100) ? 'بين 0 و100' : null;
                      },
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: badgeCtrl,
                      decoration: const InputDecoration(labelText: 'شارة مميزة (اختياري)'),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFAF6F2),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFEDE4DC)),
                      ),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: (storeImageUrl != null && storeImageUrl!.isNotEmpty)
                                ? Image.network(
                                    storeImageUrl!,
                                    width: 56,
                                    height: 56,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      width: 56,
                                      height: 56,
                                      color: Colors.grey.shade200,
                                      child: const Icon(Icons.broken_image_outlined),
                                    ),
                                  )
                                : Container(
                                    width: 56,
                                    height: 56,
                                    color: Colors.orange.shade50,
                                    child: const Icon(
                                      Icons.storefront_rounded,
                                      color: Color(0xFFFF5A1F),
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: uploadingStoreImage
                                  ? null
                                  : () async {
                                      final picker = ImagePicker();
                                      final picked = await picker.pickImage(
                                        source: ImageSource.gallery,
                                        imageQuality: 82,
                                        maxWidth: 1200,
                                      );
                                      if (picked == null) return;
                                      setLocal(() => uploadingStoreImage = true);
                                      try {
                                        final bytes = await picked.readAsBytes();
                                        final lower = picked.name.toLowerCase();
                                        final mime = lower.endsWith('.png')
                                            ? 'image/png'
                                            : (lower.endsWith('.webp')
                                                ? 'image/webp'
                                                : 'image/jpeg');
                                        final url = await widget.appState
                                            .adminUploadCatalogImageRemote(
                                          folder: 'stores',
                                          fileName: picked.name,
                                          bytes: bytes,
                                          contentType: mime,
                                        );
                                        setLocal(() {
                                          storeImageUrl = url;
                                          storeImageChanged = true;
                                        });
                                      } catch (e) {
                                        if (ctx.mounted) {
                                          ScaffoldMessenger.of(ctx).showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                ErrorMapper.toArabicMessage(e),
                                              ),
                                              backgroundColor: Colors.red.shade700,
                                            ),
                                          );
                                        }
                                      } finally {
                                        if (ctx.mounted) {
                                          setLocal(() => uploadingStoreImage = false);
                                        }
                                      }
                                    },
                              icon: uploadingStoreImage
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                  : const Icon(Icons.add_photo_alternate_outlined, size: 18),
                              label: Text(
                                uploadingStoreImage
                                    ? 'جاري الرفع...'
                                    : (storeImageUrl == null || storeImageUrl!.isEmpty
                                        ? 'اختيار صورة للمطعم'
                                        : 'تغيير صورة المطعم'),
                                style: const TextStyle(fontSize: 12.5),
                              ),
                            ),
                          ),
                          if (storeImageUrl != null && storeImageUrl!.isNotEmpty)
                            IconButton(
                              tooltip: 'إزالة الصورة',
                              onPressed: uploadingStoreImage
                                  ? null
                                  : () => setLocal(() {
                                        storeImageUrl = null;
                                        storeImageChanged = true;
                                      }),
                              icon: Icon(Icons.delete_outline, color: Colors.red.shade600, size: 20),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          final fallbackZone = findZone(selectedZoneId);
                          final initLat = double.tryParse(latCtrl.text.trim()) ??
                              fallbackZone.center.latitude;
                          final initLng = double.tryParse(lngCtrl.text.trim()) ??
                              fallbackZone.center.longitude;
                          final picked = await Navigator.of(ctx).push<LatLng>(
                            MaterialPageRoute(
                              builder: (_) => LocationPickerScreen(
                                initialLocation: LatLng(initLat, initLng),
                              ),
                            ),
                          );
                          if (picked != null) {
                            setLocal(() {
                              latCtrl.text = picked.latitude.toStringAsFixed(6);
                              lngCtrl.text = picked.longitude.toStringAsFixed(6);
                            });
                          }
                        },
                        icon: const Icon(Icons.map_rounded, color: Color(0xFFFF5A1F)),
                        label: const Text('تحديد الموقع على الخريطة'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: latCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            textDirection: TextDirection.ltr,
                            decoration: const InputDecoration(labelText: 'خط العرض (Lat)'),
                            validator: (v) =>
                                double.tryParse((v ?? '').trim()) == null ? 'غير صالح' : null,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextFormField(
                            controller: lngCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            textDirection: TextDirection.ltr,
                            decoration: const InputDecoration(labelText: 'خط الطول (Lng)'),
                            validator: (v) =>
                                double.tryParse((v ?? '').trim()) == null ? 'غير صالح' : null,
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('مفتوح للطلبات الآن'),
                      value: isOpen,
                      onChanged: (v) => setLocal(() => isOpen = v),
                    ),
                    if (isEdit)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('مفعّل في التطبيق'),
                        value: isActive,
                        onChanged: (v) => setLocal(() => isActive = v),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  if (formKey.currentState!.validate()) {
                    Navigator.pop(ctx, true);
                  }
                },
                child: Text(isEdit ? 'حفظ التعديل' : 'إضافة'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true) return;
      final name = nameCtrl.text.trim();
      final prep = int.parse(prepCtrl.text.trim());
      final comm = double.parse(commCtrl.text.trim());
      final lat = double.parse(latCtrl.text.trim());
      final lng = double.parse(lngCtrl.text.trim());
      final badge = badgeCtrl.text.trim();
      if (isEdit) {
        await _runRemoteAction(
          () => widget.appState.adminUpdateStoreRemote(
            storeId: existing['id'] as String,
            name: name,
            zoneId: selectedZoneId,
            type: storeType,
            lat: lat,
            lng: lng,
            prepMinutes: prep,
            badge: badge,
            commissionRate: comm,
            isOpen: isOpen,
            isActive: isActive,
            imageUrl: storeImageChanged ? (storeImageUrl ?? '') : null,
          ),
          successMessage: 'تم تحديث بيانات المتجر بنجاح.',
        );
      } else {
        await _runRemoteAction(
          () => widget.appState.adminCreateStoreRemote(
            name: name,
            zoneId: selectedZoneId,
            type: storeType,
            lat: lat,
            lng: lng,
            prepMinutes: prep,
            badge: badge,
            commissionRate: comm,
            isOpen: isOpen,
            imageUrl: storeImageUrl,
          ),
          successMessage: 'تمت إضافة المتجر بنجاح.',
        );
      }
    } finally {
      nameCtrl.dispose();
      prepCtrl.dispose();
      badgeCtrl.dispose();
      commCtrl.dispose();
      latCtrl.dispose();
      lngCtrl.dispose();
    }
  }

  Future<void> _openStoreMenuManager(Map<String, dynamic> store) async {
    final storeId = store['id'] as String;
    final storeName = (store['name'] as String?) ?? 'متجر';
    List<Map<String, dynamic>> items = [];
    String? loadError;

    try {
      items = await widget.appState.adminListMenuItemsRemote(storeId);
    } catch (e) {
      loadError = ErrorMapper.toArabicMessage(e);
    }
    if (!mounted) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (sheetCtx, setSheetState) {
          Future<void> refreshItems() async {
            try {
              final next =
                  await widget.appState.adminListMenuItemsRemote(storeId);
              setSheetState(() {
                items = next;
                loadError = null;
              });
            } catch (e) {
              setSheetState(() => loadError = ErrorMapper.toArabicMessage(e));
            }
          }

          Future<void> promptMenuItem({Map<String, dynamic>? item}) async {
            final isEdit = item != null;
            final nameCtrl =
                TextEditingController(text: (item?['name'] as String?) ?? '');
            final descCtrl = TextEditingController(
                text: (item?['description'] as String?) ?? '');
            final priceCtrl =
                TextEditingController(text: '${item?['price_syp'] ?? ''}');
            var available = (item?['is_available'] as bool?) ?? true;
            String? itemImageUrl = item?['image_url'] as String?;
            var uploadingItemImage = false;
            var itemImageChanged = false;
            final fKey = GlobalKey<FormState>();
            try {
              final ok = await showDialog<bool>(
                context: sheetCtx,
                builder: (ctx) => StatefulBuilder(
                  builder: (ctx, setLocal) => AlertDialog(
                    title: Text(isEdit ? 'تعديل الصنف والسعر' : 'إضافة صنف جديد'),
                    content: Form(
                      key: fKey,
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextFormField(
                              controller: nameCtrl,
                              decoration: const InputDecoration(labelText: 'اسم الصنف'),
                              validator: (v) =>
                                  (v == null || v.trim().isEmpty) ? 'أدخل اسم الصنف' : null,
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: descCtrl,
                              decoration: const InputDecoration(labelText: 'الوصف (اختياري)'),
                            ),
                            const SizedBox(height: 10),
                            TextFormField(
                              controller: priceCtrl,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'السعر (ل.س)'),
                              validator: (v) =>
                                  (int.tryParse((v ?? '').trim()) ?? 0) <= 0
                                      ? 'أدخل سعراً أكبر من صفر'
                                      : null,
                            ),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFAF6F2),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: const Color(0xFFEDE4DC)),
                              ),
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: (itemImageUrl != null && itemImageUrl!.isNotEmpty)
                                        ? Image.network(
                                            itemImageUrl!,
                                            width: 50,
                                            height: 50,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) => Container(
                                              width: 50,
                                              height: 50,
                                              color: Colors.grey.shade200,
                                              child: const Icon(Icons.broken_image_outlined),
                                            ),
                                          )
                                        : Container(
                                            width: 50,
                                            height: 50,
                                            color: Colors.orange.shade50,
                                            child: const Icon(
                                              Icons.fastfood_rounded,
                                              color: Color(0xFFFF5A1F),
                                            ),
                                          ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: OutlinedButton.icon(
                                      onPressed: uploadingItemImage
                                          ? null
                                          : () async {
                                              final picker = ImagePicker();
                                              final picked = await picker.pickImage(
                                                source: ImageSource.gallery,
                                                imageQuality: 82,
                                                maxWidth: 1024,
                                              );
                                              if (picked == null) return;
                                              setLocal(() => uploadingItemImage = true);
                                              try {
                                                final bytes = await picked.readAsBytes();
                                                final lower = picked.name.toLowerCase();
                                                final mime = lower.endsWith('.png')
                                                    ? 'image/png'
                                                    : (lower.endsWith('.webp')
                                                        ? 'image/webp'
                                                        : 'image/jpeg');
                                                final url = await widget.appState
                                                    .adminUploadCatalogImageRemote(
                                                  folder: 'menu_items',
                                                  fileName: picked.name,
                                                  bytes: bytes,
                                                  contentType: mime,
                                                );
                                                setLocal(() {
                                                  itemImageUrl = url;
                                                  itemImageChanged = true;
                                                });
                                              } catch (e) {
                                                if (ctx.mounted) {
                                                  ScaffoldMessenger.of(ctx).showSnackBar(
                                                    SnackBar(
                                                      content: Text(
                                                        ErrorMapper.toArabicMessage(e),
                                                      ),
                                                      backgroundColor: Colors.red.shade700,
                                                    ),
                                                  );
                                                }
                                              } finally {
                                                if (ctx.mounted) {
                                                  setLocal(() => uploadingItemImage = false);
                                                }
                                              }
                                            },
                                      icon: uploadingItemImage
                                          ? const SizedBox(
                                              width: 16,
                                              height: 16,
                                              child: CircularProgressIndicator(strokeWidth: 2),
                                            )
                                          : const Icon(Icons.add_photo_alternate_outlined, size: 18),
                                      label: Text(
                                        uploadingItemImage
                                            ? 'جاري الرفع...'
                                            : (itemImageUrl == null || itemImageUrl!.isEmpty
                                                ? 'صورة للوجبة (اختياري)'
                                                : 'تغيير صورة الوجبة'),
                                        style: const TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  ),
                                  if (itemImageUrl != null && itemImageUrl!.isNotEmpty)
                                    IconButton(
                                      tooltip: 'إزالة الصورة',
                                      onPressed: uploadingItemImage
                                          ? null
                                          : () => setLocal(() {
                                                itemImageUrl = null;
                                                itemImageChanged = true;
                                              }),
                                      icon: Icon(Icons.delete_outline, color: Colors.red.shade600, size: 20),
                                    ),
                                ],
                              ),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('متاح للطلب'),
                              value: available,
                              onChanged: (v) => setLocal(() => available = v),
                            ),
                          ],
                        ),
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('إلغاء'),
                      ),
                      FilledButton(
                        onPressed: () {
                          if (fKey.currentState!.validate()) {
                            Navigator.pop(ctx, true);
                          }
                        },
                        child: const Text('حفظ'),
                      ),
                    ],
                  ),
                ),
              );
              if (ok != true) return;
              if (isEdit) {
                await _runRemoteAction(
                  () => widget.appState.adminUpdateMenuItemRemote(
                    menuItemId: item['id'] as String,
                    name: nameCtrl.text.trim(),
                    description: descCtrl.text.trim(),
                    priceSyp: int.parse(priceCtrl.text.trim()),
                    isAvailable: available,
                    imageUrl: itemImageChanged ? (itemImageUrl ?? '') : null,
                  ),
                  successMessage: 'تم تحديث الصنف والسعر.',
                );
              } else {
                await _runRemoteAction(
                  () => widget.appState.adminCreateMenuItemRemote(
                    storeId: storeId,
                    name: nameCtrl.text.trim(),
                    description: descCtrl.text.trim(),
                    priceSyp: int.parse(priceCtrl.text.trim()),
                    isAvailable: available,
                    imageUrl: itemImageUrl,
                  ),
                  successMessage: 'تمت إضافة الصنف الجديد.',
                );
              }
              await refreshItems();
            } finally {
              nameCtrl.dispose();
              descCtrl.dispose();
              priceCtrl.dispose();
            }
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: SizedBox(
                height: MediaQuery.of(sheetCtx).size.height * 0.72,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'أصناف وأسعار: $storeName',
                            style: const TextStyle(
                                fontWeight: FontWeight.w900, fontSize: 16),
                          ),
                        ),
                        FilledButton.icon(
                          onPressed: () => promptMenuItem(),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('إضافة صنف'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (loadError != null)
                      Text(
                        loadError!,
                        style: TextStyle(color: Colors.red.shade700),
                      ),
                    Expanded(
                      child: items.isEmpty
                          ? const Center(
                              child: Text('لا توجد أصناف مضافة لهذا المتجر بعد.'),
                            )
                          : ListView.builder(
                              itemCount: items.length,
                              itemBuilder: (_, i) {
                                final it = items[i];
                                final isAvail =
                                    (it['is_available'] as bool?) ?? true;
                                return Card(
                                  child: ListTile(
                                    title: Text(
                                      (it['name'] as String?) ?? '',
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w800),
                                    ),
                                    subtitle: Text(
                                      '${it['price_syp']} ل.س • ${isAvail ? "متاح" : "غير متاح"}',
                                    ),
                                    trailing: IconButton(
                                      icon: const Icon(Icons.edit_outlined),
                                      onPressed: () =>
                                          promptMenuItem(item: it),
                                    ),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _promptCreateEmployee() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    var selectedRole = 'courier';
    final formKey = GlobalKey<FormState>();

    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocal) => AlertDialog(
            title: const Text('إضافة موظف جديد'),
            content: SingleChildScrollView(
              child: Form(
                key: formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextFormField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'الاسم الكامل',
                        prefixIcon: Icon(Icons.person_outline_rounded),
                      ),
                      validator: (v) =>
                          (v == null || v.trim().length < 2) ? 'أدخل الاسم الكامل' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: phoneCtrl,
                      keyboardType: TextInputType.phone,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'رقم الهاتف السوري',
                        hintText: '09XXXXXXXX',
                        prefixText: '+963 ',
                        prefixIcon: Icon(Icons.phone_android_rounded),
                      ),
                      validator: PhoneUtils.validateSyrianPhone,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: emailCtrl,
                      keyboardType: TextInputType.emailAddress,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'البريد الإلكتروني',
                        prefixIcon: Icon(Icons.email_outlined),
                      ),
                      validator: (v) =>
                          (v == null || !v.contains('@')) ? 'أدخل بريداً صالحاً' : null,
                    ),
                    const SizedBox(height: 10),
                    TextFormField(
                      controller: passCtrl,
                      obscureText: true,
                      textDirection: TextDirection.ltr,
                      decoration: const InputDecoration(
                        labelText: 'كلمة السر (8 أحرف فأكثر)',
                        prefixIcon: Icon(Icons.lock_outline_rounded),
                      ),
                      validator: (v) =>
                          (v == null || v.length < 8) ? '8 أحرف على الأقل' : null,
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: selectedRole,
                      decoration: const InputDecoration(labelText: 'دور الموظف'),
                      items: const [
                        DropdownMenuItem(value: 'courier', child: Text('مندوب توصيل')),
                        DropdownMenuItem(value: 'store_owner', child: Text('صاحب متجر')),
                        DropdownMenuItem(value: 'store_employee', child: Text('موظف متجر')),
                        DropdownMenuItem(value: 'accountant', child: Text('محاسب')),
                      ],
                      onChanged: (v) {
                        if (v != null) setLocal(() => selectedRole = v);
                      },
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء'),
              ),
              FilledButton(
                onPressed: () {
                  if (formKey.currentState!.validate()) {
                    Navigator.pop(ctx, true);
                  }
                },
                child: const Text('إنشاء الحساب'),
              ),
            ],
          ),
        ),
      );
      if (confirmed != true) return;
      final normalizedPhone = PhoneUtils.normalizeSyrianPhone(phoneCtrl.text.trim());
      await _runRemoteAction(
        () => widget.appState.adminCreateEmployeeRemote(
          fullName: nameCtrl.text.trim(),
          phone: normalizedPhone,
          email: emailCtrl.text.trim(),
          password: passCtrl.text,
          role: selectedRole,
        ),
        successMessage: 'تم إنشاء حساب الموظف بنجاح.',
      );
    } finally {
      nameCtrl.dispose();
      phoneCtrl.dispose();
      emailCtrl.dispose();
      passCtrl.dispose();
    }
  }

  Future<void> _signOut() async {
    _staffLocationTimer?.cancel();
    _staffLocationTimer = null;
    await widget.appState.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => LoginScreen(appState: widget.appState)),
      (_) => false,
    );
  }

  String _roleLabelAr(UserRole role) {
    switch (role) {
      case UserRole.customer:
        return 'عميل';
      case UserRole.courier:
        return 'مندوب توصيل';
      case UserRole.storeOwner:
        return 'صاحب متجر';
      case UserRole.storeEmployee:
        return 'موظف متجر';
      case UserRole.accountant:
        return 'محاسب';
      case UserRole.admin:
        return 'المدير العام';
    }
  }

  (String, Color) _idStatusBadge(String status) {
    switch (status) {
      case 'approved':
        return ('معتمدة', const Color(0xFF10B981));
      case 'pending':
        return ('قيد المراجعة', const Color(0xFFF59E0B));
      case 'rejected':
        return ('مرفوضة', const Color(0xFFEF4444));
      default:
        return ('مفقودة', Colors.blueGrey);
    }
  }

  List<ActiveOrder> _filteredAdminOrders(List<ActiveOrder> all) {
    final q = _searchCtrl.text.trim().toLowerCase();
    return all.where((o) {
      final matchesFilter = switch (_adminOrderFilter) {
        'pending_payment' => o.status == OrderStatus.pendingPayment,
        'pending_store' => o.status == OrderStatus.pendingStore,
        'preparing' => o.status == OrderStatus.preparing,
        'ready' => o.status == OrderStatus.readyForPickup,
        'on_the_way' => o.status == OrderStatus.onTheWay,
        'delivered' => o.status == OrderStatus.delivered,
        'cancelled' => o.status == OrderStatus.cancelled || o.status == OrderStatus.rejected,
        _ => true,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;
      return o.id.toLowerCase().contains(q) ||
          o.restaurant.name.toLowerCase().contains(q) ||
          o.customerName.toLowerCase().contains(q) ||
          o.customerLabel.toLowerCase().contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.appState,
      builder: (context, _) {
        final profile = widget.appState.currentProfile;
        final hasActiveSession =
            widget.appState.authService?.hasActiveSession ?? false;
        final isAuthenticated = hasActiveSession && profile != null;
        final role = profile?.role;
        final allOrders = widget.appState.orders;

        return Scaffold(
          appBar: AppBar(
            title: const Text('الحساب والإدارة'),
            actions: [
              if (isAuthenticated)
                IconButton(
                  icon: const Icon(Icons.refresh_rounded),
                  tooltip: 'تحديث من الخادم',
                  onPressed: _isBusy ? null : widget.appState.loadAuthenticatedData,
                ),
              IconButton(
                icon: const Icon(Icons.logout_rounded),
                tooltip: 'تسجيل الخروج',
                onPressed: _signOut,
              ),
            ],
          ),
          body: RefreshIndicator(
            onRefresh: () async {
              if (isAuthenticated) {
                await widget.appState.loadAuthenticatedData();
              }
            },
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (!_hasBackend)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.red.shade50,
                      border: Border.all(color: Colors.red.shade200),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      kReleaseMode || !AppConfig.enableLocalDemo
                          ? 'الخادم (Supabase) غير متصل. لا يُسمح باختيار دور المدير أو المندوب محلياً في الإنتاج.'
                          : 'وضع التطوير المحلي غير مربوط بـ Supabase. مرّر SUPABASE_URL وSUPABASE_ANON_KEY.',
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  )
                else if (!hasActiveSession || profile == null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'يرجى تسجيل الدخول عبر Supabase Auth لعرض الصلاحيات والطلبات.',
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: () {
                              Navigator.of(context).pushAndRemoveUntil(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      LoginScreen(appState: widget.appState),
                                ),
                                (_) => false,
                              );
                            },
                            icon: const Icon(Icons.login_rounded),
                            label: const Text('تسجيل الدخول'),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  // Rich Profile Hero Card
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFF1E1B18), Color(0xFF3A2B24)],
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                      ),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.14),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 26,
                          backgroundColor: const Color(0xFFFF5A1F),
                          child: Text(
                            profile.fullName.isNotEmpty ? profile.fullName.characters.first : 'ش',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                profile.fullName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 8,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFF5A1F).withOpacity(0.25),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      _roleLabelAr(profile.role),
                                      style: const TextStyle(
                                        color: Color(0xFFFFB296),
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  if (profile.phone.isNotEmpty)
                                    Text(
                                      profile.phone,
                                      style: const TextStyle(color: Colors.white70, fontSize: 12),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (widget.appState.lastSyncError != null &&
                      widget.appState.lastSyncError!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.red.shade50,
                        border: Border.all(color: Colors.red.shade200),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline_rounded,
                              color: Colors.red.shade700, size: 20),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              widget.appState.lastSyncError!,
                              style: TextStyle(
                                color: Colors.red.shade900,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Employee ID Upload Banner
                  if (profile.isEmployeeRole) ...[
                    const SizedBox(height: 12),
                    Builder(builder: (context) {
                      final badge = _idStatusBadge(profile.idCardStatus);
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: badge.$2.withOpacity(0.14),
                            child: Icon(Icons.badge_outlined, color: badge.$2),
                          ),
                          title: const Text(
                            'توثيق صورة الهوية الشخصية',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Text('الحالة: ${badge.$1}'),
                          trailing: FilledButton.tonal(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => EmployeeIdUploadScreen(
                                    appState: widget.appState,
                                  ),
                                ),
                              );
                            },
                            child: Text(profile.idCardStatus == 'missing' ? 'رفع الآن' : 'إدارة'),
                          ),
                        ),
                      );
                    }),
                  ],
                  if (profile.isEmployeeRole) ...[
                    const SizedBox(height: 8),
                    Card(
                      child: SwitchListTile(
                        secondary: CircleAvatar(
                          backgroundColor: widget.appState.isOnDuty
                              ? const Color(0xFF10B981).withOpacity(0.14)
                              : Colors.blueGrey.withOpacity(0.12),
                          child: Icon(
                            Icons.my_location_rounded,
                            color: widget.appState.isOnDuty
                                ? const Color(0xFF10B981)
                                : Colors.blueGrey,
                          ),
                        ),
                        title: const Text(
                          'بدء الدوام ومشاركة الموقع',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          widget.appState.isOnDuty
                              ? 'مفعّل — يُحدَّث موقعك للإدارة كل 20 ثانية'
                              : 'متوقف — لا يتم إرسال موقعك خارج الدوام',
                        ),
                        value: widget.appState.isOnDuty,
                        onChanged: _isBusy ? null : _toggleDutyTracking,
                      ),
                    ),
                  ],

                  const SizedBox(height: 10),
                  _SupportContactCard(isAdmin: role == UserRole.admin),
                  const SizedBox(height: 8),
                  Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        backgroundColor: Color(0xFFEFF6FF),
                        child: Icon(Icons.privacy_tip_outlined, color: Color(0xFF2563EB)),
                      ),
                      title: const Text(
                        'سياسة الخصوصية وشروط الاستخدام',
                        style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                      ),
                      trailing: const Icon(Icons.chevron_left_rounded),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => const PrivacyPolicyScreen(),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Customer view
                  if (role == UserRole.customer) ...[
                    const Text(
                      'طلباتي الحقيقية:',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                    ),
                    const SizedBox(height: 6),
                    if (allOrders.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('لا توجد طلبات مسجلة لحسابك حتى الآن.'),
                        ),
                      )
                    else
                      ...allOrders.map(
                        (o) => Card(
                          child: ListTile(
                            title: Text(
                              '${o.restaurant.name} • ${o.total} ل.س',
                              style: const TextStyle(fontWeight: FontWeight.w800),
                            ),
                            subtitle: Text('الحالة: ${o.status.labelAr}'),
                            trailing: Wrap(
                              spacing: 4,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.map_outlined, color: Color(0xFFFF5A1F)),
                                  tooltip: 'تتبع الطلب',
                                  onPressed: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => TrackingScreen(
                                        appState: widget.appState,
                                        orderId: o.id,
                                      ),
                                    ),
                                  ),
                                ),
                                if (o.status.canCustomerCancel)
                                  TextButton(
                                    onPressed: _isBusy
                                        ? null
                                        : () => _runRemoteAction(
                                              () => widget.appState.cancelOrderRemote(
                                                orderId: o.id,
                                                reason: 'إلغاء من الزبون',
                                              ),
                                              successMessage: 'تم إلغاء الطلب على الخادم.',
                                            ),
                                    child: const Text('إلغاء', style: TextStyle(color: Colors.red)),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],

                  // Store view
                  if (role == UserRole.storeOwner || role == UserRole.storeEmployee) ...[
                    const Text(
                      'طلبات المتجر:',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                    ),
                    const SizedBox(height: 6),
                    if (allOrders.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('لا توجد طلبات لمتجرك حالياً.'),
                        ),
                      )
                    else
                      ...allOrders.map(
                        (ord) => Card(
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('${ord.itemsSummary} — ${ord.total} ل.س',
                                    style: const TextStyle(fontWeight: FontWeight.w900)),
                                const SizedBox(height: 4),
                                Text('الحالة: ${ord.status.labelAr}'),
                                if (ord.customerNote.isNotEmpty)
                                  Text('ملاحظة: ${ord.customerNote}',
                                      style: const TextStyle(color: Colors.black87, fontWeight: FontWeight.w600)),
                                if (ord.customerPhone.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.phone_rounded, size: 15, color: Color(0xFF059669)),
                                        const SizedBox(width: 6),
                                        SelectableText(
                                          ord.customerPhone,
                                          textDirection: TextDirection.ltr,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        InkWell(
                                          onTap: () {
                                            Clipboard.setData(ClipboardData(text: ord.customerPhone));
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(
                                                content: Text('تم نسخ رقم العميل للاتصال به'),
                                                duration: Duration(seconds: 2),
                                              ),
                                            );
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFECFDF5),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: const Text(
                                              'نسخ الرقم',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF059669),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                const SizedBox(height: 10),
                                if (ord.status == OrderStatus.pendingStore)
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      FilledButton(
                                        onPressed: _isBusy ? null : () => _promptAcceptOrder(ord),
                                        child: const Text('قبول وتحديد الوقت'),
                                      ),
                                      OutlinedButton(
                                        onPressed: _isBusy
                                            ? null
                                            : () => _runRemoteAction(
                                                  () => widget.appState.storeRespondOrderRemote(
                                                    orderId: ord.id,
                                                    accept: false,
                                                    reason: 'رفض من المتجر',
                                                  ),
                                                  successMessage: 'تم رفض الطلب.',
                                                ),
                                        child: const Text('رفض', style: TextStyle(color: Colors.red)),
                                      ),
                                    ],
                                  )
                                else if (ord.status == OrderStatus.preparing)
                                  FilledButton.tonal(
                                    onPressed: _isBusy
                                        ? null
                                        : () => _runRemoteAction(
                                              () => widget.appState.storeMarkReadyRemote(ord.id),
                                              successMessage: 'تم تأكيد جاهزية الطلب.',
                                            ),
                                    child: const Text('تأكيد جاهزية الطلب'),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],

                  // Courier view
                  if (role == UserRole.courier) ...[
                    if (widget.appState.serverDriverBalance != null)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceAround,
                            children: [
                              _KpiMini(
                                label: 'الرصيد',
                                value: '${widget.appState.serverDriverBalance!['wallet_balance_syp'] ?? 0} ل.س',
                                color: const Color(0xFF10B981),
                              ),
                              _KpiMini(
                                label: 'العهدة النقدية',
                                value: '${widget.appState.serverDriverBalance!['cash_due_syp'] ?? 0} ل.س',
                                color: const Color(0xFFFF5A1F),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 10),
                    const Text(
                      'الطلبات المتاحة للاستلام:',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                    ),
                    ...widget.appState.serverAvailableCourierOrders.map(
                      (row) {
                        final cName = (row['customer_name'] as String?) ?? 'عميل';
                        final cPhone = (row['customer_phone'] as String?) ?? '';
                        final cNote = (row['customer_note'] as String?) ?? '';
                        final details = (row['delivery_details'] as String?) ?? '';
                        final itemsText = (row['items_summary'] as String?) ?? '';
                        final totalSyp = row['total_syp'];
                        final isShamCash = (row['payment_method'] as String?) == 'sham_cash';
                        return Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${row['store_name']} • ${row['delivery_label']}',
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            'المسافة: ${row['distance_km']} كم • أجرة التوصيل: ${row['delivery_fee_syp']} ل.س${totalSyp != null ? ' • الإجمالي: $totalSyp ل.س' : ''}',
                                            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            'الزبون: $cName • الدفع: ${isShamCash ? 'شام كاش' : 'عند الاستلام'}',
                                            style: TextStyle(fontSize: 12.5, color: Colors.grey.shade800),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    FilledButton.tonal(
                                      onPressed: _isBusy
                                          ? null
                                          : () => _runRemoteAction(
                                                () => widget.appState.claimOrderRemote(row['order_id'] as String),
                                                successMessage: 'تم استلام الطلب.',
                                              ),
                                      child: const Text('استلام'),
                                    ),
                                  ],
                                ),
                                if (cPhone.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Row(
                                    children: [
                                      const Icon(Icons.phone_rounded, size: 15, color: Color(0xFF0F766E)),
                                      const SizedBox(width: 4),
                                      Expanded(
                                        child: Text(
                                          cPhone,
                                          textDirection: TextDirection.ltr,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: Color(0xFF0F766E),
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'نسخ رقم الزبون',
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.copy_rounded, size: 16),
                                        onPressed: () {
                                          Clipboard.setData(ClipboardData(text: cPhone));
                                          ScaffoldMessenger.of(context).showSnackBar(
                                            const SnackBar(content: Text('تم نسخ رقم الزبون')),
                                          );
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                                if (itemsText.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFAF6F2),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'الطلب: $itemsText',
                                      style: const TextStyle(fontSize: 12.5, height: 1.4),
                                    ),
                                  ),
                                ],
                                if (details.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'تفاصيل العنوان: $details',
                                    style: TextStyle(fontSize: 12.5, color: Colors.grey.shade800),
                                  ),
                                ],
                                if (cNote.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'ملاحظة الزبون: $cNote',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.orange.shade900,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'طلباتي المسندة:',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                    ),
                    ...allOrders.where((o) => o.status == OrderStatus.onTheWay).map(
                          (ord) => Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${ord.restaurant.name} → ${ord.customerLabel}',
                                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14.5),
                                            ),
                                            const SizedBox(height: 3),
                                            Text(
                                              'الزبون: ${ord.customerName} • الإجمالي: ${ord.total} ل.س',
                                              style: TextStyle(fontSize: 12.5, color: Colors.grey.shade800),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      FilledButton(
                                        onPressed: _isBusy
                                            ? null
                                            : () => _runRemoteAction(
                                                  () => widget.appState.completeDeliveryRemote(ord.id),
                                                  successMessage: 'تم تأكيد التسليم.',
                                                ),
                                        child: const Text('تم التسليم'),
                                      ),
                                    ],
                                  ),
                                  if (ord.customerPhone.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Row(
                                      children: [
                                        const Icon(Icons.phone_rounded, size: 15, color: Color(0xFF0F766E)),
                                        const SizedBox(width: 4),
                                        Expanded(
                                          child: Text(
                                            ord.customerPhone,
                                            textDirection: TextDirection.ltr,
                                            style: const TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: Color(0xFF0F766E),
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: 'نسخ رقم الزبون',
                                          visualDensity: VisualDensity.compact,
                                          icon: const Icon(Icons.copy_rounded, size: 16),
                                          onPressed: () {
                                            Clipboard.setData(ClipboardData(text: ord.customerPhone));
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(content: Text('تم نسخ رقم الزبون')),
                                            );
                                          },
                                        ),
                                      ],
                                    ),
                                  ],
                                  if (ord.itemsSummary.isNotEmpty) ...[
                                    const SizedBox(height: 6),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFAF6F2),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'الطلب: ${ord.itemsSummary}',
                                        style: const TextStyle(fontSize: 12.5, height: 1.4),
                                      ),
                                    ),
                                  ],
                                  if (ord.customerNote.isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      'ملاحظة الزبون: ${ord.customerNote}',
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.orange.shade900,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                  ],

                  // Admin & Accountant Dashboard
                  if (role == UserRole.admin || role == UserRole.accountant) ...[
                    // KPI Summary Row
                    Row(
                      children: [
                        Expanded(
                          child: _KpiCard(
                            label: 'الكل',
                            value: '${allOrders.length}',
                            icon: Icons.receipt_long_rounded,
                            color: const Color(0xFF1E1B18),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _KpiCard(
                            label: 'نشطة',
                            value: '${allOrders.where((o) => !o.status.isTerminal).length}',
                            icon: Icons.local_shipping_outlined,
                            color: const Color(0xFFFF5A1F),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _KpiCard(
                            label: 'بانتظار الدفع',
                            value: '${allOrders.where((o) => o.status == OrderStatus.pendingPayment).length}',
                            icon: Icons.payments_outlined,
                            color: const Color(0xFFF59E0B),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _KpiCard(
                            label: 'مكتملة',
                            value: '${allOrders.where((o) => o.status == OrderStatus.delivered).length}',
                            icon: Icons.check_circle_outline,
                            color: const Color(0xFF10B981),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // All Orders Tracking (Admin)
                    const Text(
                      'تتبع جميع الطلبات',
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _searchCtrl,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        hintText: 'ابحث برقم الطلب، المطعم، العميل أو المنطقة...',
                        prefixIcon: Icon(Icons.search_rounded),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final item in const [
                            ('all', 'الكل'),
                            ('pending_payment', 'بانتظار الدفع'),
                            ('pending_store', 'بانتظار المتجر'),
                            ('preparing', 'تحضير'),
                            ('ready', 'جاهز'),
                            ('on_the_way', 'في الطريق'),
                            ('delivered', 'مكتمل'),
                            ('cancelled', 'ملغي/مرفوض'),
                          ])
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: ChoiceChip(
                                label: Text(item.$2),
                                selected: _adminOrderFilter == item.$1,
                                onSelected: (_) => setState(() => _adminOrderFilter = item.$1),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...(() {
                      final filtered = _filteredAdminOrders(allOrders);
                      if (filtered.isEmpty) {
                        return const [
                          Card(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text('لا توجد طلبات مطابقة للفلتر الحالي.'),
                            ),
                          ),
                        ];
                      }
                      return filtered.map(
                        (ord) => Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '${ord.restaurant.name} • ${ord.total} ل.س',
                                        style: const TextStyle(fontWeight: FontWeight.w900),
                                      ),
                                    ),
                                    FilledButton.tonalIcon(
                                      onPressed: () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder: (_) => TrackingScreen(
                                            appState: widget.appState,
                                            orderId: ord.id,
                                          ),
                                        ),
                                      ),
                                      icon: const Icon(Icons.location_on_outlined, size: 16),
                                      label: const Text('تتبع'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'العميل: ${ord.customerName} (${ord.customerLabel})',
                                  style: const TextStyle(fontSize: 12.5, color: Colors.black54),
                                ),
                                if (ord.customerPhone.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Row(
                                      children: [
                                        const Icon(Icons.phone_rounded, size: 15, color: Color(0xFF059669)),
                                        const SizedBox(width: 6),
                                        SelectableText(
                                          ord.customerPhone,
                                          textDirection: TextDirection.ltr,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w800,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        InkWell(
                                          onTap: () {
                                            Clipboard.setData(ClipboardData(text: ord.customerPhone));
                                            ScaffoldMessenger.of(context).showSnackBar(
                                              const SnackBar(
                                                content: Text('تم نسخ رقم العميل للاتصال به'),
                                                duration: Duration(seconds: 2),
                                              ),
                                            );
                                          },
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFECFDF5),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: const Text(
                                              'نسخ الرقم',
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF059669),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                Text(
                                  'الحالة: ${ord.status.labelAr}',
                                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                                ),
                                if (ord.customerNote.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      'ملاحظة العميل: ${ord.customerNote}',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: Color(0xFF9A3412),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                if (ord.claimedByName != null && ord.claimedByName!.isNotEmpty)
                                  Text(
                                    'المندوب: ${ord.claimedByName}',
                                    style: const TextStyle(fontSize: 12, color: Colors.black54),
                                  ),
                                if (ord.status == OrderStatus.pendingPayment) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      FilledButton.icon(
                                        onPressed: _isBusy
                                            ? null
                                            : () => _runRemoteAction(
                                                  () => widget.appState.verifyShamCashRemote(
                                                    orderId: ord.id,
                                                    approved: true,
                                                  ),
                                                  successMessage: 'تم اعتماد حوالة شام كاش.',
                                                ),
                                        icon: const Icon(Icons.check_rounded, size: 18),
                                        label: const Text('اعتماد الحوالة'),
                                        style: FilledButton.styleFrom(
                                          backgroundColor: const Color(0xFF10B981),
                                        ),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: _isBusy
                                            ? null
                                            : () => _runRemoteAction(
                                                  () => widget.appState.verifyShamCashRemote(
                                                    orderId: ord.id,
                                                    approved: false,
                                                    reason: 'لم يتم العثور على الحوالة',
                                                  ),
                                                  successMessage: 'تم رفض الحوالة.',
                                                ),
                                        icon: const Icon(Icons.close_rounded, size: 18),
                                        label: const Text('رفض'),
                                        style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
                                      ),
                                    ],
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      );
                    })(),

                    // Admin Settings, Fees, Stores & Employees
                    if (role == UserRole.admin) ...[
                      const SizedBox(height: 20),
                      Card(
                        child: ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: Color(0xFFEFF6FF),
                            child: Icon(Icons.location_searching_rounded,
                                color: Colors.blueAccent),
                          ),
                          title: const Text(
                            'خريطة مواقع الموظفين والمندوبين',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: const Text(
                            'تتبع حي لمواقع المندوبين والموظفين أثناء الدوام',
                          ),
                          trailing: FilledButton.tonal(
                            onPressed: () {
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) => StaffLocationsMapScreen(
                                    appState: widget.appState,
                                  ),
                                ),
                              );
                            },
                            child: const Text('فتح الخريطة'),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'إعدادات شام كاش وأسعار التوصيل',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                      ),
                      const SizedBox(height: 8),
                      Card(
                        child: ListTile(
                          leading: widget.appState.shamCashQrUrl.isNotEmpty
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: Image.network(
                                    widget.appState.shamCashQrUrl,
                                    width: 44,
                                    height: 44,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) =>
                                        const CircleAvatar(
                                      backgroundColor: Color(0xFFFFF1EB),
                                      child: Icon(Icons.qr_code_rounded,
                                          color: Color(0xFFFF5A1F)),
                                    ),
                                  ),
                                )
                              : const CircleAvatar(
                                  backgroundColor: Color(0xFFFFF1EB),
                                  child: Icon(Icons.qr_code_rounded,
                                      color: Color(0xFFFF5A1F)),
                                ),
                          title: const Text(
                            'حساب وQR شام كاش',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Text(
                            '${widget.appState.shamCashHolder}\nالكود: ${widget.appState.shamCashCode.isEmpty ? "غير مضبوط" : widget.appState.shamCashCode} • QR: ${widget.appState.shamCashQrUrl.isEmpty ? "غير مرفوع" : "جاهز للجميع"}',
                          ),
                          isThreeLine: true,
                          trailing: FilledButton.tonal(
                            onPressed: _isBusy ? null : _promptShamCashSettings,
                            child: const Text('تعديل'),
                          ),
                        ),
                      ),
                      Card(
                        child: ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: Color(0xFFECFDF5),
                            child: Icon(Icons.payments_outlined,
                                color: Color(0xFF10B981)),
                          ),
                          title: Text(
                            'أسعار التوصيل للمناطق (${widget.appState.zones.length} منطقة)',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Text(
                            'قواعد الأسعار الفعّالة: ${widget.appState.serverFeeRules.length}',
                          ),
                          trailing: FilledButton.tonal(
                            onPressed: _isBusy ? null : _promptDeliveryFeeRule,
                            child: const Text('تعديل'),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'إدارة المطاعم والمتاجر',
                              style: TextStyle(
                                  fontWeight: FontWeight.w900, fontSize: 16),
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: _isBusy ? null : () => _promptStoreForm(),
                            icon: const Icon(Icons.add_business_rounded, size: 18),
                            label: const Text('إضافة مطعم'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (widget.appState.serverAdminStores.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('لا توجد متاجر مسجلة حالياً.'),
                          ),
                        )
                      else
                        ...widget.appState.serverAdminStores.map((st) {
                          final isAct = (st['is_active'] as bool?) ?? true;
                          final isOpen = (st['is_open'] as bool?) ?? true;
                          final typeAr = st['type'] == 'supermarket'
                              ? 'سوبر ماركت'
                              : 'مطعم';
                          final zName = zoneNameById(
                              (st['zone_id'] as String?) ?? '');
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          (st['name'] as String?) ?? '',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w900),
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: isAct
                                              ? const Color(0xFF10B981)
                                                  .withOpacity(0.14)
                                              : Colors.red.withOpacity(0.12),
                                          borderRadius:
                                              BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          isAct ? 'مفعّل' : 'موقوف',
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: isAct
                                                ? const Color(0xFF10B981)
                                                : Colors.red.shade700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '$typeAr • $zName • التحضير: ${st['prep_minutes']} د • عمولة: ${st['commission_rate']}% • ${isOpen ? "مفتوح" : "مغلق"}',
                                    style: const TextStyle(
                                        fontSize: 12, color: Colors.black54),
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: _isBusy
                                            ? null
                                            : () => _promptStoreForm(existing: st),
                                        icon: const Icon(Icons.edit_outlined,
                                            size: 16),
                                        label: const Text('تعديل'),
                                      ),
                                      FilledButton.tonalIcon(
                                        onPressed: _isBusy
                                            ? null
                                            : () => _openStoreMenuManager(st),
                                        icon: const Icon(
                                            Icons.restaurant_menu_rounded,
                                            size: 16),
                                        label: const Text('الأصناف والأسعار'),
                                      ),
                                      OutlinedButton(
                                        onPressed: _isBusy
                                            ? null
                                            : () => _runRemoteAction(
                                                  () => widget.appState
                                                      .adminSetStoreActiveRemote(
                                                    storeId: st['id'] as String,
                                                    isActive: !isAct,
                                                  ),
                                                  successMessage: isAct
                                                      ? 'تم إيقاف المتجر.'
                                                      : 'تم تفعيل المتجر.',
                                                ),
                                        child: Text(isAct ? 'إيقاف' : 'تفعيل'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'إدارة الموظفين (الهويات وكلمات السر)',
                              style: TextStyle(
                                  fontWeight: FontWeight.w900, fontSize: 16),
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: _isBusy ? null : _promptCreateEmployee,
                            icon: const Icon(Icons.person_add_alt_1_rounded,
                                size: 18),
                            label: const Text('إضافة موظف'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (widget.appState.serverEmployees.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(16),
                            child: Text('لا يوجد موظفون مسجلون أو لم يتم تطبيق ترحيل 0017 بعد.'),
                          ),
                        )
                      else
                        ...widget.appState.serverEmployees.map((emp) {
                          final status = (emp['id_card_status'] as String?) ?? 'missing';
                          final badge = _idStatusBadge(status);
                          return Card(
                            child: Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      CircleAvatar(
                                        backgroundColor: badge.$2.withOpacity(0.14),
                                        child: Icon(Icons.person_outline_rounded, color: badge.$2),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              (emp['full_name'] as String?) ?? 'موظف',
                                              style: const TextStyle(fontWeight: FontWeight.w900),
                                            ),
                                            Text(
                                              '${emp['role'] ?? ''} • ${emp['phone'] ?? ''}',
                                              style: const TextStyle(
                                                  fontSize: 12, color: Colors.black54),
                                            ),
                                          ],
                                        ),
                                      ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: badge.$2.withOpacity(0.14),
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: Text(
                                          'الهوية: ${badge.$1}',
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w800,
                                            color: badge.$2,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      OutlinedButton.icon(
                                        onPressed: _isBusy ? null : () => _reviewEmployeeId(emp),
                                        icon: const Icon(Icons.badge_outlined, size: 17),
                                        label: const Text('مراجعة الهوية'),
                                      ),
                                      FilledButton.tonalIcon(
                                        onPressed: _isBusy
                                            ? null
                                            : () => _promptChangeEmployeePassword(emp),
                                        icon: const Icon(Icons.lock_reset_rounded, size: 17),
                                        label: const Text('تغيير كلمة السر'),
                                      ),
                                      OutlinedButton.icon(
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.red.shade700,
                                          side: BorderSide(color: Colors.red.shade200),
                                        ),
                                        onPressed: _isBusy
                                            ? null
                                            : () => _promptDeleteEmployee(emp),
                                        icon: const Icon(Icons.delete_outline_rounded, size: 17),
                                        label: const Text('حذف'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        }),
                    ],
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _KpiCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color color;

  const _KpiCard({
    required this.label,
    required this.value,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFEDE4DC)),
      ),
      child: Column(
        children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: color),
          ),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 10.5, color: Colors.black54),
          ),
        ],
      ),
    );
  }
}

class _KpiMini extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _KpiMini({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(label, style: const TextStyle(fontSize: 12, color: Colors.black54)),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: color),
        ),
      ],
    );
  }
}


class _SupportContactCard extends StatefulWidget {
  final bool isAdmin;
  const _SupportContactCard({required this.isAdmin});

  @override
  State<_SupportContactCard> createState() => _SupportContactCardState();
}

class _SupportContactCardState extends State<_SupportContactCard> {
  String _phone = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SupportContactService.fetchSupportPhone();
    if (mounted) {
      setState(() {
        _phone = p;
        _loading = false;
      });
    }
  }

  Future<void> _editPhone() async {
    final ctrl = TextEditingController(text: _phone);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('رقم التواصل للعمل والشكاوى'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.phone,
          textDirection: TextDirection.ltr,
          decoration: const InputDecoration(
            labelText: 'رقم الهاتف',
            hintText: '+9639XXXXXXXX',
            prefixIcon: Icon(Icons.support_agent_rounded),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (saved == null) return;
    try {
      await SupportContactService.updateSupportPhone(saved);
      if (!mounted) return;
      setState(() => _phone = saved);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ رقم التواصل بنجاح.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ErrorMapper.toArabicMessage(e)),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const SizedBox.shrink();
    if (_phone.isEmpty && !widget.isAdmin) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            const CircleAvatar(
              backgroundColor: Color(0xFFFFF1EB),
              child: Icon(Icons.support_agent_rounded, color: Color(0xFFFF5A1F)),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'للتواصل والشكاوى وطلبات العمل',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    _phone.isNotEmpty ? _phone : 'لم يتم تحديد رقم بعد',
                    textDirection: TextDirection.ltr,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: _phone.isNotEmpty ? const Color(0xFF0F172A) : Colors.black45,
                    ),
                  ),
                ],
              ),
            ),
            if (_phone.isNotEmpty)
              IconButton(
                tooltip: 'فتح واتساب',
                icon: const Icon(Icons.chat_rounded, color: Color(0xFF16A34A)),
                onPressed: () async {
                  var digits = _phone.replaceAll(RegExp(r'[^0-9]'), '');
                  if (digits.startsWith('09') && digits.length == 10) {
                    digits = '963${digits.substring(1)}';
                  }
                  final uri = Uri.parse('https://wa.me/$digits');
                  try {
                    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
                    if (!ok && mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('تعذر فتح واتساب على هذا الهاتف.')),
                      );
                    }
                  } catch (_) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('تعذر فتح واتساب على هذا الهاتف.')),
                      );
                    }
                  }
                },
              ),
            if (_phone.isNotEmpty)
              IconButton(
                tooltip: 'نسخ الرقم',
                icon: const Icon(Icons.copy_rounded, color: Color(0xFF059669)),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: _phone));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('تم نسخ رقم التواصل والشكاوى'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
              ),
            if (widget.isAdmin)
              TextButton.icon(
                onPressed: _editPhone,
                icon: const Icon(Icons.edit_rounded, size: 16),
                label: const Text('تعديل'),
              ),
          ],
        ),
      ),
    );
  }
}
