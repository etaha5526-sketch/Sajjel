import 'package:centers_app/core/security/biometrics.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/features/auth/domain/app_role.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:centers_app/features/auth/presentation/auth_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Idle time before the app locks (CLAUDE.md §6, docs/ASSUMPTIONS.md A37).
/// Teachers and students use their own phones and are not locked.
Duration? idleLimitFor(AppRole role) => switch (role) {
  AppRole.platformAdmin => const Duration(minutes: 5),
  AppRole.centerOwner || AppRole.centerStaff => const Duration(minutes: 15),
  AppRole.teacher || AppRole.student => null,
};

final class AppLockState {
  const new({this.locked = false, this.biometric = false});

  final bool locked;
  final bool biometric;
}

final clockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

final appLockProvider = NotifierProvider<AppLock, AppLockState>(AppLock.new);

class AppLock extends Notifier<AppLockState> {
  static const _saveEvery = Duration(seconds: 30);

  String? _userId;
  Duration? _limit;
  late DateTime _last;
  late DateTime _saved;

  DateTime _now() => ref.read(clockProvider)();

  @override
  AppLockState build() {
    ref.listen(authStatusProvider, (_, next) => _onAuth(next));
    _last = _saved = _now();
    final status = ref.read(authStatusProvider);
    if (status is! SignedIn) return const AppLockState();
    // A session restored from storage: closing the app is not a way around
    // the lock.
    _userId = status.userId;
    _limit = idleLimitFor(status.role);
    if (_limit == null) return const AppLockState();
    final record = ref.read(initialLockRecordProvider);
    if (record == null || record.userId != status.userId) {
      return const AppLockState(locked: true);
    }
    _last = record.lastActive;
    return AppLockState(locked: _expired(), biometric: record.biometric);
  }

  bool _expired() {
    final limit = _limit;
    if (limit == null) return false;
    final idle = _now().difference(_last);
    // A clock set back is treated as idle, not as fresh activity.
    return idle >= limit || idle < const Duration(minutes: -1);
  }

  void _onAuth(AuthStatus next) {
    if (next is! SignedIn) {
      _userId = _limit = null;
      state = const AppLockState();
      ref.read(lockStoreProvider).clear().ignore();
      return;
    }
    if (next.userId == _userId) return; // token refresh, MFA
    _userId = next.userId;
    _limit = idleLimitFor(next.role);
    state = const AppLockState();
    _last = _now();
    _save();
  }

  void _save() {
    final userId = _userId;
    if (userId == null || _limit == null) return;
    _saved = _now();
    ref
        .read(lockStoreProvider)
        .write(
          LockRecord(
            userId: userId,
            lastActive: _last,
            biometric: state.biometric,
          ),
        )
        .ignore();
  }

  /// The user touched the screen.
  void activity() {
    if (_limit == null || state.locked) return;
    // The touch that comes after the limit locks; it does not extend.
    if (_expired()) return check();
    _last = _now();
    if (_last.difference(_saved) >= _saveEvery) _save();
  }

  /// Called on a timer and when the app comes back to the front.
  void check() {
    if (state.locked || !_expired()) return;
    state = AppLockState(locked: true, biometric: state.biometric);
  }

  /// Called when the app goes to the background.
  void save() {
    if (!state.locked) _save();
  }

  Future<bool> unlock(String reason) async {
    if (!state.biometric) return false;
    final userId = _userId;
    final ok = await ref.read(biometricsProvider).authenticate(reason);
    if (!ok || userId == null || userId != _userId) return false;
    _last = _now();
    state = const AppLockState(biometric: true);
    _save();
    return true;
  }

  /// Turning it on needs a successful check first. Returns whether it changed.
  Future<bool> setBiometric({
    required bool enabled,
    required String reason,
  }) async {
    if (_limit == null) return false;
    final userId = _userId;
    if (enabled && !await ref.read(biometricsProvider).authenticate(reason)) {
      return false;
    }
    if (userId != _userId || state.locked) return false;
    state = AppLockState(biometric: enabled);
    _last = _now();
    _save();
    return true;
  }
}
