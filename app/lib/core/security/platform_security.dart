import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Device protections that need native code (MainActivity.kt).
abstract interface class PlatformSecurity {
  /// Blocks screenshots, screen recording and the app-switcher preview.
  Future<void> setSecure({required bool secure});

  /// Signs of a rooted device or a modified app; empty means none found.
  /// Heuristics: a determined attacker can hide them, so the server never
  /// relies on this.
  Future<List<String>> integritySignals();
}

/// Android only for now. iOS answers "nothing found" until its native side is
/// written (docs/PROGRESS.md, P0-1).
class ChannelPlatformSecurity implements PlatformSecurity {
  const new();

  static const _channel = MethodChannel('centers_app/security');

  @override
  Future<void> setSecure({required bool secure}) async {
    try {
      await _channel.invokeMethod<void>('setSecure', secure);
    } on MissingPluginException {
      // Not supported on this platform.
    }
  }

  @override
  Future<List<String>> integritySignals() async {
    try {
      return await _channel.invokeListMethod<String>('integritySignals') ??
          const [];
    } on MissingPluginException {
      return const [];
    }
  }
}

final platformSecurityProvider = Provider<PlatformSecurity>(
  (ref) => const ChannelPlatformSecurity(),
);

final integritySignalsProvider = FutureProvider<List<String>>(
  (ref) => ref.watch(platformSecurityProvider).integritySignals(),
);

final _secureScreensProvider = Provider<_SecureScreens>(
  (ref) => _SecureScreens(ref.watch(platformSecurityProvider)),
);

/// Counts the sensitive widgets on screen: overlapping pages during a
/// transition must not switch the protection off early.
class _SecureScreens {
  new(this._platform);

  final PlatformSecurity _platform;
  int _count = 0;

  void enter() {
    if (_count++ == 0) _platform.setSecure(secure: true).ignore();
  }

  void leave() {
    if (--_count == 0) _platform.setSecure(secure: false).ignore();
  }
}

/// Wrap anything sensitive (passwords, finance, student data) in this:
/// screenshots stay blocked while it is in the tree (CLAUDE.md §7).
class SecureScreen extends ConsumerStatefulWidget {
  const new({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SecureScreen> createState() => _SecureScreenState();
}

class _SecureScreenState extends ConsumerState<SecureScreen> {
  late final _SecureScreens _screens;

  @override
  void initState() {
    super.initState();
    _screens = ref.read(_secureScreensProvider)..enter();
  }

  @override
  void dispose() {
    _screens.leave();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
