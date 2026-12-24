import 'package:flutter/services.dart';

/// Window settings for present mode (Android): full screen brightness and
/// keep-screen-on. Both end with the activity, and calls are no-ops where
/// the native side is missing (tests, other platforms).
class DisplayControl {
  static const MethodChannel _channel = MethodChannel('com.h4636oh.vauleto/display');

  /// Screen brightness to maximum and keep the screen on.
  static Future<void> enterPresent() => _call('enterPresent');

  /// Back to the system brightness; the screen may sleep again.
  static Future<void> exitPresent() => _call('exitPresent');

  static Future<void> _call(String method) async {
    try {
      await _channel.invokeMethod<bool>(method);
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }
}
