import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// تخزين آمن لجلسات Supabase (JWT / Refresh Token) داخل Keystore (Android)
/// وKeychain (iOS) بدلاً من SharedPreferences غير المشفّر.
class SecureSessionStorage extends LocalStorage {
  SecureSessionStorage()
      : _storage = const FlutterSecureStorage(
          aOptions: AndroidOptions(encryptedSharedPreferences: true),
          iOptions: IOSOptions(
            accessibility: KeychainAccessibility.first_unlock_this_device,
          ),
        );

  final FlutterSecureStorage _storage;
  static const String _key = 'shamorder_supabase_session_v1';

  @override
  Future<void> initialize() async {}

  @override
  Future<String?> accessToken() async => _storage.read(key: _key);

  @override
  Future<bool> hasAccessToken() async =>
      (await _storage.containsKey(key: _key)) &&
      ((await _storage.read(key: _key))?.isNotEmpty ?? false);

  @override
  Future<void> persistSession(String persistSessionString) async {
    await _storage.write(key: _key, value: persistSessionString);
  }

  @override
  Future<void> removePersistedSession() async {
    await _storage.delete(key: _key);
  }
}
