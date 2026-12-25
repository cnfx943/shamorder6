import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/app_state.dart';
import '../services/auth_service.dart';
import '../services/error_mapper.dart';
import 'home_map_screen.dart';
import 'login_screen.dart';

/// شاشة رفع صورة الهوية للموظفين (إلزامية قبل متابعة العمل للموظفين الجدد أو المرفوضة هويتهم).
class EmployeeIdUploadScreen extends StatefulWidget {
  final AppState appState;
  final bool isMandatory;

  const EmployeeIdUploadScreen({
    super.key,
    required this.appState,
    this.isMandatory = false,
  });

  @override
  State<EmployeeIdUploadScreen> createState() => _EmployeeIdUploadScreenState();
}

class _EmployeeIdUploadScreenState extends State<EmployeeIdUploadScreen> {
  final ImagePicker _picker = ImagePicker();
  Uint8List? _selectedBytes;
  String? _selectedName;
  String _contentType = 'image/jpeg';
  bool _isUploading = false;
  String? _errorMsg;

  Future<void> _pickImage(ImageSource source) async {
    try {
      final file = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        imageQuality: 85,
      );
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (bytes.length > 5 * 1024 * 1024) {
        if (!mounted) return;
        setState(() => _errorMsg = 'حجم الصورة يتجاوز 5 ميغابايت. اختر صورة أصغر.');
        return;
      }
      final lower = file.name.toLowerCase();
      final mime = lower.endsWith('.png')
          ? 'image/png'
          : lower.endsWith('.webp')
              ? 'image/webp'
              : 'image/jpeg';
      if (!mounted) return;
      setState(() {
        _selectedBytes = bytes;
        _selectedName = file.name;
        _contentType = mime;
        _errorMsg = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = ErrorMapper.toArabicMessage(e));
    }
  }

  Future<void> _upload() async {
    if (_selectedBytes == null || _selectedName == null) {
      setState(() => _errorMsg = 'يرجى اختيار صورة الهوية أولاً.');
      return;
    }
    setState(() {
      _isUploading = true;
      _errorMsg = null;
    });
    try {
      await widget.appState.uploadEmployeeIdRemote(
        fileName: _selectedName!,
        bytes: _selectedBytes!,
        contentType: _contentType,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('تم رفع صورة الهوية بنجاح وهي الآن قيد مراجعة الإدارة.'),
          backgroundColor: Color(0xFF10B981),
        ),
      );
      if (widget.isMandatory) {
        final profile = widget.appState.currentProfile;
        if (profile != null) {
          await widget.appState.loadAuthenticatedData();
          if (!mounted) return;
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) => HomeMapScreen(
                appState: widget.appState,
                userName: profile.fullName,
                userPhone: profile.phone,
              ),
            ),
          );
        }
      } else {
        Navigator.of(context).pop(true);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = ErrorMapper.toArabicMessage(e));
    } finally {
      if (mounted) setState(() => _isUploading = false);
    }
  }

  Future<void> _signOut() async {
    await widget.appState.signOut();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => LoginScreen(appState: widget.appState)),
      (_) => false,
    );
  }

  (String, Color, IconData) _statusMeta(UserProfile profile) {
    switch (profile.idCardStatus) {
      case 'approved':
        return ('هويتك موثّقة ومعتمدة', const Color(0xFF10B981), Icons.verified_rounded);
      case 'pending':
        return ('قيد المراجعة من قِبل الإدارة', const Color(0xFFF59E0B), Icons.hourglass_top_rounded);
      case 'rejected':
        return ('مرفوضة — يرجى إعادة الرفع', const Color(0xFFEF4444), Icons.error_outline_rounded);
      default:
        return ('مطلوب رفع صورة الهوية الشخصية', const Color(0xFFFF5A1F), Icons.badge_outlined);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = widget.appState.currentProfile;
    final status = profile != null ? _statusMeta(profile) : ('حالة الهوية', Colors.grey, Icons.badge_outlined);

    return Scaffold(
      appBar: AppBar(
        title: const Text('توثيق هوية الموظف'),
        automaticallyImplyLeading: !widget.isMandatory,
        actions: [
          if (widget.isMandatory)
            IconButton(
              icon: const Icon(Icons.logout_rounded),
              tooltip: 'تسجيل الخروج',
              onPressed: _isUploading ? null : _signOut,
            ),
        ],
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Status Hero Banner
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [status.$2.withOpacity(0.14), status.$2.withOpacity(0.04)],
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: status.$2.withOpacity(0.35)),
                ),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: status.$2.withOpacity(0.15),
                      child: Icon(status.$3, size: 30, color: status.$2),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      status.$1,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: status.$2,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      'تُحفظ صورة الهوية في مخزن خاص ومشفّر لا يطّلع عليه إلا المدير لتوثيق حسابك الوظيفي.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12.5, color: Colors.black54, height: 1.4),
                    ),
                    if (profile?.idCardRejectionReason != null &&
                        profile!.idCardRejectionReason!.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          'سبب الرفض: ${profile.idCardRejectionReason}',
                          style: TextStyle(
                            color: Colors.red.shade900,
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Image Preview Card
              AnimatedContainer(
                duration: const Duration(milliseconds: 280),
                height: 230,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: _selectedBytes != null
                        ? const Color(0xFFFF5A1F)
                        : const Color(0xFFE2D7CE),
                    width: _selectedBytes != null ? 2 : 1.4,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.04),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: _selectedBytes != null
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(_selectedBytes!, fit: BoxFit.cover),
                          Positioned(
                            top: 10,
                            left: 10,
                            child: IconButton.filledTonal(
                              onPressed: _isUploading
                                  ? null
                                  : () => setState(() {
                                        _selectedBytes = null;
                                        _selectedName = null;
                                      }),
                              icon: const Icon(Icons.close_rounded),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.add_a_photo_outlined,
                              size: 46, color: Colors.orange.shade300),
                          const SizedBox(height: 10),
                          const Text(
                            'اختر صورة واضحة لوجه الهوية الأمامي',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'JPG / PNG / WEBP — بحد أقصى 5 ميغابايت',
                            style: TextStyle(fontSize: 11.5, color: Colors.black38),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 14),

              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isUploading ? null : () => _pickImage(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt_outlined),
                      label: const Text('تصوير بالكاميرا'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isUploading ? null : () => _pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('من المعرض'),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),

              if (_errorMsg != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.red.shade200),
                  ),
                  child: Text(
                    _errorMsg!,
                    style: TextStyle(color: Colors.red.shade900, fontSize: 12.5),
                  ),
                ),
              ],

              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: _isUploading || _selectedBytes == null ? null : _upload,
                icon: _isUploading
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.cloud_upload_outlined),
                label: Text(_isUploading ? 'جارٍ الرفع الآمن...' : 'رفع صورة الهوية للمراجعة'),
              ),
              if (widget.isMandatory && profile?.idCardStatus == 'pending') ...[
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () {
                    Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                        builder: (_) => HomeMapScreen(
                          appState: widget.appState,
                          userName: profile!.fullName,
                          userPhone: profile.phone,
                        ),
                      ),
                    );
                  },
                  child: const Text('متابعة إلى التطبيق بانتظار المراجعة'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
