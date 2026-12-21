import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Persists the Supabase session (access + refresh tokens) only in the
/// platform keystore: Android Keystore / iOS Keychain (CLAUDE.md §7).
/// Never in shared preferences or plain files.
class SecureSessionStorage extends LocalStorage {
  const new({this._storage = const FlutterSecureStorage()});

  final FlutterSecureStorage _storage;

  static const _key = 'auth.session';

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() => _storage.containsKey(key: _key);

  @override
  Future<String?> accessToken() => _storage.read(key: _key);

  @override
  Future<void> removePersistedSession() => _storage.delete(key: _key);

  @override
  Future<void> persistSession(String persistSessionString) =>
      _storage.write(key: _key, value: persistSessionString);
}
