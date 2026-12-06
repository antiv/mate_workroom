import 'dart:io';

import 'package:flutter/foundation.dart';

/// Feature flags separating desktop capabilities (local folders, stdio MCP,
/// window/tray shell) from mobile targets (iOS / Android).
abstract final class PlatformCapabilities {
  static bool get isDesktop =>
      !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);

  static bool get isMobile => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// Local filesystem tools & stdio MCP child processes are desktop-only.
  static bool get supportsLocalTools => isDesktop;

  /// Window bounds persistence & system tray are desktop-only.
  static bool get supportsDesktopShell => isDesktop;
}
