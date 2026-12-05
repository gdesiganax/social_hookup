import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

const MethodChannel _channel = MethodChannel('hookup/share');

/// Opens a payment checkout (https) in the device browser.
///
/// Android uses the `openUrl` method of the native channel in MainActivity.
/// Returns false where no browser could be opened, so callers can show the
/// link instead.
Future<bool> openPaymentUrl(String url) async {
  if (!url.startsWith('https://') ||
      defaultTargetPlatform != TargetPlatform.android) {
    return false;
  }
  try {
    return await _channel.invokeMethod<bool>(
          'openUrl',
          <String, String>{'url': url},
        ) ??
        false;
  } on PlatformException catch (error) {
    debugPrint('Could not open payment page: $error');
    return false;
  } on MissingPluginException {
    return false;
  }
}

/// Opens any https link (e.g. the app download page) in the device browser.
/// Same behaviour as [openPaymentUrl].
Future<bool> openExternalUrl(String url) => openPaymentUrl(url);
