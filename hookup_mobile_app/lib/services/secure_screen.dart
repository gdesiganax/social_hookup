import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Blocks screenshots and screen recording (Android FLAG_SECURE) while paid
/// content is on screen. Calls nest, so two viewers open at once keep the
/// protection until both close. A no-op where the platform has no support.
class SecureScreen {
  SecureScreen._();

  static const MethodChannel _channel = MethodChannel('hookup/secure_screen');
  static int _holders = 0;

  static bool get _supported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> enable() async {
    _holders++;
    if (_holders == 1) {
      await _set(true);
    }
  }

  static Future<void> disable() async {
    if (_holders == 0) {
      return;
    }
    _holders--;
    if (_holders == 0) {
      await _set(false);
    }
  }

  static Future<void> _set(bool secure) async {
    if (!_supported) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setSecure', <String, bool>{'secure': secure});
    } on PlatformException catch (error) {
      debugPrint('Secure screen unavailable: $error');
    } on MissingPluginException {
      // Tests and older builds without the channel.
    }
  }
}
