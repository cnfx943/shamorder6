import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../services/app_state.dart';
import '../services/auth_service.dart';
import '../services/error_mapper.dart';
import '../services/phone_utils.dart';
import 'employee_id_upload_screen.dart';
import 'home_map_screen.dart';

/// شاشة تسجيل الدخول وإنشاء الحساب (v4.0 — بدون OTP):
/// - دخول العملاء والموظفين والإدارة عبر البريد الإلكتروني وكلمة السر مباشرةً عبر Supabase Auth.
/// - إنشاء حساب عميل جديد مع حفظ الاسم ورقم الهاتف السوري في profiles.
/// - توجيه الموظف تلقائياً لرفع صورة الهوية إذا كانت مفقودة أو مرفوضة.
class LoginScreen extends StatefulWidget {
  final AppState appState;
  const LoginScreen({super.key, required this.appState});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  bool _isSignUpMode = false;
  bool _obscurePassword = true;
  bool _isLoading = false;
  String? _errorMsg;

  @override
  void initState() {
    super.initState();
    _tryRestoreSession();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _tryRestoreSession() async {
    final auth = widget.appState.authService;
    if (auth == null || !auth.hasActiveSession) return;
    setState(() => _isLoading = true);
    try {
      final profile = await auth.restoreSessionProfile();
      if (profile != null && mounted) {
        widget.appState.setAuthenticatedProfile(profile);
        await widget.appState.loadAuthenticatedData();
        if (!mounted) return;
        _navigateAfterAuth(profile);
      }
    } catch (e) {
      if (mounted) setState(() => _errorMsg = ErrorMapper.toArabicMessage(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _navigateAfterAuth(UserProfile profile) {
    if (profile.needsIdUpload) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => EmployeeIdUploadScreen(
            appState: widget.appState,
            isMandatory: true,
          ),
        ),
      );
      return;
    }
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

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final auth = widget.appState.authService;
    if (auth == null) {
      setState(() => _errorMsg = 'الخادم (Supabase) غير مُعدّ في هذا البناء.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMsg = null;
    });
    try {
      final UserProfile profile;
      if (_isSignUpMode) {
        profile = await auth.signUpWithEmailPassword(
          email: _emailCtrl.text.trim(),
          password: _passwordCtrl.text,
          fullName: _nameCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
        );
      } else {
        profile = await auth.signInWithPassword(
          email: _emailCtrl.text.trim(),
          password: _passwordCtrl.text,
        );
      }
      widget.appState.setAuthenticatedProfile(profile);
      await widget.appState.loadAuthenticatedData();
      if (!mounted) return;
      _navigateAfterAuth(profile);
    } catch (e) {
      if (mounted) setState(() => _errorMsg = ErrorMapper.toArabicMessage(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _enterLocalDemoIfAllowed() {
    if (kReleaseMode || !AppConfig.enableLocalDemo) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => HomeMapScreen(
          appState: widget.appState,
          userName: 'مستخدم تجريبي (تطوير فقط)',
          userPhone: '+963900000000',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final backendMissing = widget.appState.authService == null;

    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFFFFF4EC), Color(0xFFFAF6F2), Color(0xFFF3ECE5)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ),
        ),
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Artistic Hero Header
                    Center(
                      child: Container(
                        width: 84,
                        height: 84,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [Color(0xFFFF7A3D), Color(0xFFE94310)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(26),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFFF5A1F).withOpacity(0.32),
                              blurRadius: 24,
                              offset: const Offset(0, 10),
                            ),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Image.asset(
                          'assets/icon/app_icon.png',
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.restaurant_menu_rounded,
                            size: 42,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'شام أوردر',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF1E1B18),
                        letterSpacing: -0.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'نكهات دمشق وريفها بين يديك — بدون رمز OTP',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13.5, color: Color(0xFF6B5E54)),
                    ),
                    const SizedBox(height: 22),

                    // Glassy Main Card
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0xFFEDE4DC)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.05),
                            blurRadius: 24,
                            offset: const Offset(0, 10),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Interactive Pill Segmented Toggle
                          Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF6EFE9),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: _SegmentButton(
                                    label: 'تسجيل الدخول',
                                    active: !_isSignUpMode,
                                    onTap: _isLoading
                                        ? null
                                        : () => setState(() {
                                              _isSignUpMode = false;
                                              _errorMsg = null;
                                            }),
                                  ),
                                ),
                                Expanded(
                                  child: _SegmentButton(
                                    label: 'حساب جديد',
                                    active: _isSignUpMode,
                                    onTap: _isLoading
                                        ? null
                                        : () => setState(() {
                                              _isSignUpMode = true;
                                              _errorMsg = null;
                                            }),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),

                          if (backendMissing)
                            Container(
                              padding: const EdgeInsets.all(10),
                              margin: const EdgeInsets.only(bottom: 12),
                              decoration: BoxDecoration(
                                color: Colors.amber.shade50,
                                border: Border.all(color: Colors.amber.shade300),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Text(
                                'تحذير: الخادم (Supabase) غير مُعدّ في هذا البناء. مرّر SUPABASE_URL وSUPABASE_ANON_KEY.',
                                style: TextStyle(fontSize: 12, color: Colors.brown),
                              ),
                            ),

                          AnimatedSize(
                            duration: const Duration(milliseconds: 240),
                            curve: Curves.easeOutCubic,
                            child: _errorMsg == null
                                ? const SizedBox.shrink()
                                : Container(
                                    padding: const EdgeInsets.all(11),
                                    margin: const EdgeInsets.only(bottom: 12),
                                    decoration: BoxDecoration(
                                      color: Colors.red.shade50,
                                      border: Border.all(color: Colors.red.shade200),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(Icons.error_outline_rounded,
                                            size: 18, color: Colors.red.shade700),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            _errorMsg!,
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: Colors.red.shade900,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                          ),

                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            child: _isSignUpMode
                                ? Column(
                                    key: const ValueKey('signup_fields'),
                                    children: [
                                      TextFormField(
                                        controller: _nameCtrl,
                                        enabled: !_isLoading,
                                        decoration: const InputDecoration(
                                          labelText: 'الاسم الكامل',
                                          prefixIcon: Icon(Icons.person_outline_rounded),
                                        ),
                                        validator: (v) => (v == null || v.trim().length < 2)
                                            ? 'يرجى إدخال اسمك الكامل'
                                            : null,
                                      ),
                                      const SizedBox(height: 12),
                                      TextFormField(
                                        controller: _phoneCtrl,
                                        enabled: !_isLoading,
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
                                      const SizedBox(height: 12),
                                    ],
                                  )
                                : const SizedBox.shrink(key: ValueKey('login_fields')),
                          ),

                          TextFormField(
                            controller: _emailCtrl,
                            enabled: !_isLoading,
                            keyboardType: TextInputType.emailAddress,
                            textDirection: TextDirection.ltr,
                            decoration: const InputDecoration(
                              labelText: 'البريد الإلكتروني',
                              hintText: 'name@example.com',
                              prefixIcon: Icon(Icons.email_outlined),
                            ),
                            validator: (v) => (v == null || !v.contains('@'))
                                ? 'يرجى إدخال بريد إلكتروني صالح'
                                : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _passwordCtrl,
                            enabled: !_isLoading,
                            obscureText: _obscurePassword,
                            textDirection: TextDirection.ltr,
                            decoration: InputDecoration(
                              labelText: 'كلمة السر',
                              prefixIcon: const Icon(Icons.lock_outline_rounded),
                              suffixIcon: IconButton(
                                icon: Icon(
                                  _obscurePassword
                                      ? Icons.visibility_outlined
                                      : Icons.visibility_off_outlined,
                                ),
                                onPressed: () =>
                                    setState(() => _obscurePassword = !_obscurePassword),
                              ),
                            ),
                            validator: (v) => (v == null || v.length < 6)
                                ? 'كلمة السر يجب أن تكون 6 أحرف على الأقل'
                                : null,
                          ),
                          const SizedBox(height: 18),
                          FilledButton(
                            onPressed: _isLoading ? null : _submit,
                            child: _isLoading
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(_isSignUpMode ? 'إنشاء الحساب والدخول' : 'دخول إلى شام أوردر'),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _isSignUpMode
                                ? 'بإنشاء الحساب تنضم كعميل. حسابات الموظفين والإدارة تُنشأ عبر المدير.'
                                : 'العملاء والموظفون والإدارة يسجلون الدخول بنفس الشاشة.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 11.5, color: Colors.black45),
                          ),
                        ],
                      ),
                    ),

                    if (!kReleaseMode && AppConfig.enableLocalDemo) ...[
                      const SizedBox(height: 14),
                      OutlinedButton.icon(
                        onPressed: _enterLocalDemoIfAllowed,
                        icon: const Icon(Icons.science_outlined),
                        label: const Text('متابعة بالوضع التجريبي المحلي (تطوير فقط)'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback? onTap;

  const _SegmentButton({
    required this.label,
    required this.active,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 11),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
          boxShadow: active
              ? [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.06),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: active ? FontWeight.w900 : FontWeight.w600,
            color: active ? const Color(0xFFFF5A1F) : const Color(0xFF6B5E54),
            fontSize: 13.5,
          ),
        ),
      ),
    );
  }
}
