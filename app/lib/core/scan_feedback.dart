import 'package:flutter/services.dart';

/// What the hand and ear notice after a scan, without looking at the phone.
/// Never awaited: a slow phone must not hold up the next scan.
abstract final class ScanFeedback {
  static const _channel = MethodChannel('centers_app/feedback');

  static void good() {
    HapticFeedback.mediumImpact().ignore();
    _tone('good');
  }

  static void bad() {
    HapticFeedback.vibrate().ignore();
    _tone('bad');
  }

  // Native tones on Android; iOS stays silent until its side is written.
  static void _tone(String name) =>
      _channel.invokeMethod<void>('tone', name).ignore();
}
