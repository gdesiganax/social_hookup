/// Build-time configuration.
///
/// Values can be overridden per build with `--dart-define`, for example:
///   flutter build apk --dart-define=APP_DOWNLOAD_URL=https://play.google.com/store/apps/details?id=your.app.id
class AppConfig {
  const AppConfig._();

  static const String appName = 'Hookup';

  /// Official app download link baked into the build. When empty, the link
  /// from the server's APP_DOWNLOAD_URL environment variable is used instead
  /// (see [resolveDownloadUrl]), so it can change without a new release.
  static const String appDownloadUrl = String.fromEnvironment('APP_DOWNLOAD_URL');

  /// Older name for [appDownloadUrl], still honoured.
  static const String playStoreUrl = String.fromEnvironment('PLAY_STORE_URL');

  /// Public website, the last resort when no download link is configured.
  static const String websiteUrl = String.fromEnvironment(
    'APP_WEBSITE_URL',
    defaultValue: 'https://hookup.cobim.org/',
  );

  /// Picks the download link: build-time value, then the server value, then
  /// the website.
  static String resolveDownloadUrl({String? serverUrl}) {
    for (final candidate in <String?>[appDownloadUrl, serverUrl, playStoreUrl]) {
      final value = candidate?.trim() ?? '';
      if (value.isNotEmpty) {
        return value;
      }
    }
    return websiteUrl;
  }

  static String inviteMessage(String downloadUrl) =>
      "Hey! I've been meeting genuine, interesting people on $appName - "
      'a friendly community for real connections, chats and dates near you. '
      'Join me, it only takes a minute to sign up:\n\n'
      '$downloadUrl\n\n'
      'See you there!';
}
