import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Opens the platform share sheet.
///
/// Android: native chooser via the `hookup/share` channel in MainActivity.
/// Other platforms (web/desktop development builds): copies the text to the
/// clipboard so the action still does something useful.
class ShareService {
  const ShareService();

  static const MethodChannel _channel = MethodChannel('hookup/share');

  /// Returns true when the share sheet opened, false when the text was copied
  /// to the clipboard instead.
  Future<bool> shareText(
    String text, {
    String? subject,
    String chooserTitle = 'Share via',
  }) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      await _channel.invokeMethod<bool>('shareText', <String, String?>{
        'text': text,
        'subject': subject,
        'title': chooserTitle,
      });
      return true;
    }

    await Clipboard.setData(ClipboardData(text: text));
    return false;
  }
}
