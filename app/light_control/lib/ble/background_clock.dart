import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Lets Android set the lights' clocks while the app is closed.
///
/// A light without a date (after a power cut) or not set for a day asks for
/// the time in its advertisement. On Android a background scan for that flag
/// wakes a native receiver (android/.../TimeSync.kt), which connects to the
/// light, writes the time op and disconnects. This registers that scan; it is
/// safe to call often. iOS has no such scan: there the clock is set when the
/// app connects.
class BackgroundClock {
  static const _ch = MethodChannel('lightcontrol/timesync');

  static Future<bool> start() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _ch.invokeMethod<bool>('start') ?? false;
    } catch (e) {
      debugPrint('BackgroundClock: $e');
      return false;
    }
  }
}
