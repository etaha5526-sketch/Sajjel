import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// What the idle lock remembers between runs, for one signed-in user.
final class LockRecord {
  const new({
    required this.userId,
    required this.lastActive,
    required this.biometric,
  });

  final String userId;
  final DateTime lastActive;

  /// The user chose to unlock with a fingerprint or face on this device.
  final bool biometric;
}

abstract interface class LockStore {
  Future<LockRecord?> read();
  Future<void> write(LockRecord record);
  Future<void> clear();
}

class SecureLockStore implements LockStore {
  const new({this._storage = const FlutterSecureStorage()});

  final FlutterSecureStorage _storage;

  static const _key = 'auth.lock';

  /// Null when missing or unreadable; the app then starts locked.
  @override
  Future<LockRecord?> read() async {
    try {
      final parts = (await _storage.read(key: _key))?.split('|');
      if (parts == null || parts.length != 3) return null;
      final ms = int.tryParse(parts[1]);
      if (ms == null) return null;
      return LockRecord(
        userId: parts[0],
        lastActive: DateTime.fromMillisecondsSinceEpoch(ms),
        biometric: parts[2] == '1',
      );
    } on Object {
      return null;
    }
  }

  @override
  Future<void> write(LockRecord r) => _storage.write(
    key: _key,
    value:
        '${r.userId}|${r.lastActive.millisecondsSinceEpoch}|'
        '${r.biometric ? 1 : 0}',
  );

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

final lockStoreProvider = Provider<LockStore>((ref) => const SecureLockStore());

/// Read once in bootstrap, before the first frame.
final initialLockRecordProvider = Provider<LockRecord?>((ref) => null);
