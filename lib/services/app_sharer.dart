import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:share_plus/share_plus.dart';

import '../config/app_share.dart';

/// Opens the native share sheet with the app's store link.
///
/// One sheet at a time: a double tap, or a sign-in that notifies twice,
/// must not stack a second sheet over the first.
class AppSharer {
  AppSharer._();

  static bool _open = false;

  /// Replaced in tests so no platform channel is needed.
  @visibleForTesting
  static Future<void> Function(ShareParams params) sendParams = (params) =>
      SharePlus.instance.share(params);

  /// Whether a share sheet from here is already open.
  static bool get isOpen => _open;

  /// Shares the app. Returns false when a sheet was already open and this
  /// call did nothing.
  ///
  /// [origin] anchors the sheet on iPad, where a share sheet without one
  /// throws; phones ignore it.
  static Future<bool> share({Rect? origin}) async {
    if (_open) return false;
    _open = true;
    try {
      await sendParams(
        ShareParams(
          text: AppShareConfig.message(),
          subject: AppShareConfig.appName,
          sharePositionOrigin: origin,
        ),
      );
      return true;
    } finally {
      _open = false;
    }
  }
}
