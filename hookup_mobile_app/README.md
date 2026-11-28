# Hookup mobile app

Flutter client for the HookUp PHP API (`C:\xampp\htdocs\Hookup\api`).

## Requirements

- **Flutter 3.3.10 or newer, within the 3.x line** (Dart 2.18). `pubspec.yaml` enforces this.
  Flutter 3.3.0 and the 3.3.0-0.x pre-releases have an Android engine bug: pressing Caps Lock
  (or a Shift key event without the matching meta state) throws
  `AssertionError: Unexpected metaState` and closes the app. Upgrade with:

  ```sh
  cd <flutter-sdk>
  git fetch origin refs/tags/3.3.10:refs/tags/3.3.10
  git checkout 3.3.10
  flutter --version
  ```

- Android SDK platform 33 (compileSdk/targetSdk 33).

## Build-time configuration (`--dart-define`)

| Key | Default | Purpose |
| --- | --- | --- |
| `API_BASE_URL` | Android: `https://hookup.cobim.org/api/`, web/desktop: `http://127.0.0.1/Hookup/api/` | API root (keep the trailing `api/`). Emulator against local XAMPP: `http://10.0.2.2/Hookup/api/` |
| `PLAY_STORE_URL` | empty | Google Play listing used by **Invite friends**. While empty, invitations link to `APP_WEBSITE_URL`. |
| `APP_WEBSITE_URL` | `https://hookup.cobim.org/` | Fallback invite link. |

Example:

```sh
flutter build apk --release --dart-define=PLAY_STORE_URL=https://play.google.com/store/apps/details?id=<application id>
```

## Push notifications (Firebase Cloud Messaging)

The app builds and runs without Firebase; push notifications are just disabled. To enable them:

1. Create a Firebase project and add an Android app whose package name matches
   `applicationId` in `android/app/build.gradle` (currently `com.example.testing`; change it to
   your real id before publishing).
2. Download `google-services.json` into `android/app/`. The Gradle build applies the
   Google Services plugin automatically when the file exists.
3. On the server, create a service account key (Firebase console → Project settings → Service
   accounts), store the JSON **outside the web root**, and set `FIREBASE_CREDENTIALS_PATH`
   (see `C:\xampp\htdocs\Hookup\config\config.example.php`).
4. Run `database/migration_2026_11_25_push_notifications.sql` and schedule
   `cron/send_engagement_notifications.php` (see that file's header).

Notification taps carry a `screen` data field (`home`, `dashboard`, `matches`, `messages`,
`profile`); anything else is ignored.
