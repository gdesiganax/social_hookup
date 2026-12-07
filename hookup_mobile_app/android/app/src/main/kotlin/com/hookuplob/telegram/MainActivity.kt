package com.hookuplob.telegram

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// The Caps Lock crash ("AssertionError: Unexpected metaState 0 ... during an
// ACTION_down event") came from KeyEmbedderResponder in the Flutter engine
// shipped with Flutter 3.3.0 / 3.3.0-0.x.pre. Later 3.3.x engines replace that
// assertion with a synthesized key-up, so the fix is the SDK requirement in
// pubspec.yaml (flutter >= 3.3.10). The previous dispatchKeyEvent override did
// not cover key events sent by soft keyboards through InputConnection, and it
// dropped real modifier events, so it has been removed.
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Blocks screenshots and screen recording while paid uploads are shown.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hookup/secure_screen")
            .setMethodCallHandler { call, result ->
                if (call.method != "setSecure") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (call.argument<Boolean>("secure") == true) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                }
                result.success(null)
            }

        // Opens the native Android share sheet (WhatsApp, SMS, Facebook, ...)
        // and external links such as the Paystack checkout page.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "hookup/share")
            .setMethodCallHandler { call, result ->
                if (call.method == "appVersion") {
                    // versionName comes from `version:` in pubspec.yaml.
                    val versionName = try {
                        packageManager.getPackageInfo(packageName, 0).versionName
                    } catch (error: Exception) {
                        null
                    }
                    result.success(versionName)
                    return@setMethodCallHandler
                }
                if (call.method == "openUrl") {
                    val url = call.argument<String>("url").orEmpty()
                    if (!url.startsWith("https://")) {
                        result.error("invalid_args", "Only https links can be opened.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                        result.success(true)
                    } catch (error: ActivityNotFoundException) {
                        result.success(false)
                    }
                    return@setMethodCallHandler
                }
                if (call.method != "shareText") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val text = call.argument<String>("text").orEmpty()
                if (text.isBlank()) {
                    result.error("invalid_args", "Nothing to share.", null)
                    return@setMethodCallHandler
                }

                val send = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, text)
                    call.argument<String>("subject")?.let { putExtra(Intent.EXTRA_SUBJECT, it) }
                }
                try {
                    startActivity(Intent.createChooser(send, call.argument<String>("title")))
                    result.success(true)
                } catch (error: ActivityNotFoundException) {
                    result.error("unavailable", "No app can handle sharing.", null)
                }
            }
    }
}
