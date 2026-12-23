import 'package:centers_app/core/result/result.dart';
import 'package:centers_app/features/auth/domain/auth_repository.dart';
import 'package:centers_app/features/auth/domain/auth_status.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Overridden in bootstrap with the Supabase implementation, and in tests
/// with a fake.
final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => throw UnimplementedError('Overridden in bootstrap'),
);

/// Current sign-in state; follows token refreshes, sign-outs and MFA.
final authStatusProvider = NotifierProvider<AuthStatusNotifier, AuthStatus>(
  AuthStatusNotifier.new,
);

class AuthStatusNotifier extends Notifier<AuthStatus> {
  @override
  AuthStatus build() {
    final repo = ref.watch(authRepositoryProvider);
    final sub = repo.watch().listen(
      (s) => state = s,
      // A refresh that failed for lack of internet; the session stays.
      onError: (_) {},
    );
    ref.onDispose(sub.cancel);
    return repo.current;
  }
}

final FutureProvider<Result<DateTime?>> deletionRequestProvider =
    FutureProvider.autoDispose(
      (ref) => ref.watch(authRepositoryProvider).deletionRequest(),
    );

/// Mirrors [authStatusProvider] into a [ValueNotifier] so the router re-runs
/// its redirect on every sign-in state change.
ValueNotifier<AuthStatus> authRefreshListenable(Ref ref) {
  final notifier = ValueNotifier<AuthStatus>(ref.read(authStatusProvider));
  ref
    ..listen(authStatusProvider, (_, next) => notifier.value = next)
    ..onDispose(notifier.dispose);
  return notifier;
}
