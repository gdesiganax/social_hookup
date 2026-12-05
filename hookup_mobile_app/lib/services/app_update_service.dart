import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/app_config.dart';
import 'api_service.dart';

/// What the Home page needs to offer an app update.
class AppUpdateInfo {
  const AppUpdateInfo({
    required this.downloadUrl,
    this.installedVersion,
    this.latestVersion,
  });

  /// Where "Download update" goes (see [AppConfig.resolveDownloadUrl]).
  final String downloadUrl;

  /// Version of this install; null where it is unknown (web, desktop).
  final String? installedVersion;

  /// Newest released version from the server (`APP_LATEST_VERSION`); null
  /// when the server does not announce one.
  final String? latestVersion;

  /// True when the server announces a version newer than this install.
  bool get updateAvailable {
    final installed = installedVersion;
    final latest = latestVersion;
    if (installed == null || latest == null) {
      return false;
    }
    return compareVersions(latest, installed) > 0;
  }
}

/// Compares dotted versions numerically ("1.10.0" > "1.9.2"). Build
/// suffixes ("+3") and pre-release tags ("-beta") are ignored, and missing
/// parts count as 0, so "1.2" equals "1.2.0".
int compareVersions(String a, String b) {
  List<int> parts(String version) => version
      .trim()
      .replaceFirst(RegExp(r'^[vV]'), '')
      .split(RegExp(r'[+-]'))
      .first
      .split('.')
      .map((String part) => int.tryParse(part.trim()) ?? 0)
      .toList(growable: false);

  final left = parts(a);
  final right = parts(b);
  final length = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < length; i++) {
    final l = i < left.length ? left[i] : 0;
    final r = i < right.length ? right[i] : 0;
    if (l != r) {
      return l.compareTo(r);
    }
  }
  return 0;
}

/// Checks the server's app settings (`app_config.php`) for a newer release.
class AppUpdateService {
  AppUpdateService({ApiService? apiService, Future<String?> Function()? installedVersion})
      : _apiService = apiService ?? ApiService(),
        _installedVersion = installedVersion ?? _nativeInstalledVersion;

  static const MethodChannel _channel = MethodChannel('hookup/share');

  final ApiService _apiService;
  final Future<String?> Function() _installedVersion;

  /// Never throws: when the server can't be reached, the download link
  /// falls back to the built-in one and no update is announced.
  Future<AppUpdateInfo> check() async {
    String? serverUrl;
    String? latest;
    try {
      final config = await _apiService.appConfig();
      serverUrl = _clean(config['app_download_url']);
      latest = _clean(config['latest_app_version']);
    } on ApiException catch (error) {
      debugPrint('Update check skipped: $error');
    }

    String? installed;
    try {
      installed = _clean(await _installedVersion());
    } catch (error) {
      debugPrint('Installed version unavailable: $error');
    }

    return AppUpdateInfo(
      downloadUrl: AppConfig.resolveDownloadUrl(serverUrl: serverUrl),
      installedVersion: installed,
      latestVersion: latest,
    );
  }

  /// The Android versionName (from pubspec `version:`); null elsewhere. Web
  /// builds are always current, so they never announce an update.
  static Future<String?> _nativeInstalledVersion() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return null;
    }
    try {
      return await _channel.invokeMethod<String>('appVersion');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static String? _clean(Object? value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }
}
