/// What "Share MyPetFit" sends.
///
/// Kept apart from the report's PDF sharing on purpose: this shares the app,
/// that shares one pet's health record.
class AppShareConfig {
  AppShareConfig._();

  static const appName = 'MyPetFit';

  /// The live Google Play listing for applicationId `com.mypetfit.in`
  /// (checked against the store page when this was added).
  static const playStoreUrl =
      'https://play.google.com/store/apps/details?id=com.mypetfit.in';

  /// The App Store listing, once there is one.
  ///
  /// Not known yet, so it is not guessed: empty by default, and set at build
  /// time with `--dart-define=MYPETFIT_APP_STORE_URL=https://apps.apple.com/…`
  /// when the iOS listing is published. While empty, the message carries the
  /// Play link only.
  static const appStoreUrl = String.fromEnvironment('MYPETFIT_APP_STORE_URL');

  /// The text handed to the share sheet.
  static String message({String appStore = appStoreUrl}) {
    final lines = [
      'I use $appName to keep track of my pet’s health. Take a look:',
      'Android: $playStoreUrl',
      if (appStore.trim().startsWith('https://apps.apple.com/'))
        'iPhone: ${appStore.trim()}',
    ];
    return lines.join('\n');
  }
}
