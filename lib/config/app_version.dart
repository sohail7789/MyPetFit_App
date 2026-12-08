import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

/// The app's version name, as the running build was given it.
///
/// pubspec.yaml is the one place the version is set: Flutter builds Android's
/// versionName and iOS's CFBundleShortVersionString from it. Every `flutter
/// run` / `flutter build` also passes the same value to Dart as the
/// `FLUTTER_BUILD_NAME` define — including a `--build-name` override — so
/// that define is read first and the label always matches the installed
/// build. The bundled pubspec is the fallback for hosts that do not pass the
/// define (plain `dart` tooling). Keeps the Account screen's label from
/// drifting the way a hardcoded "v1.0" did.
class AppVersion {
  AppVersion._();

  /// Set by the Flutter tool on every build; empty when it was not.
  static const buildName = String.fromEnvironment('FLUTTER_BUILD_NAME');

  static Future<String?>? _cached;

  /// The version name, such as "1.1.0", or null if it cannot be read.
  static Future<String?> load({AssetBundle? bundle, String define = buildName}) =>
      _cached ??= _read(bundle ?? rootBundle, define);

  static Future<String?> _read(AssetBundle bundle, String define) async {
    final fromBuild = normalise(define);
    if (fromBuild != null) return fromBuild;
    try {
      return parse(await bundle.loadString('pubspec.yaml'));
    } catch (_) {
      // A missing label is better than a wrong one.
      return null;
    }
  }

  /// [raw] as a version name, or null when it is not one.
  @visibleForTesting
  static String? normalise(String raw) {
    final match = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+$').firstMatch(raw.trim());
    return match?.group(0);
  }

  /// The version name from pubspec text, without the build number.
  @visibleForTesting
  static String? parse(String pubspec) {
    final match = RegExp(
      r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)',
      multiLine: true,
    ).firstMatch(pubspec);
    return match?.group(1);
  }

  @visibleForTesting
  static void resetForTest() => _cached = null;
}
