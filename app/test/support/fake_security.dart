import 'package:centers_app/core/security/biometrics.dart';
import 'package:centers_app/core/security/lock_store.dart';
import 'package:centers_app/core/security/platform_security.dart';

class FakeLockStore implements LockStore {
  LockRecord? record;

  @override
  Future<LockRecord?> read() async => record;

  @override
  Future<void> write(LockRecord record) async => this.record = record;

  @override
  Future<void> clear() async => record = null;
}

class FakePlatformSecurity implements PlatformSecurity {
  new({this.signals = const []});

  final List<String> signals;
  bool secure = false;

  @override
  Future<void> setSecure({required bool secure}) async => this.secure = secure;

  @override
  Future<List<String>> integritySignals() async => signals;
}

class FakeBiometrics implements Biometrics {
  bool enrolled = true;
  bool succeeds = true;
  int prompts = 0;

  @override
  Future<bool> available() async => enrolled;

  @override
  Future<bool> authenticate(String reason) async {
    prompts++;
    return succeeds;
  }
}
