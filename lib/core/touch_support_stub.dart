import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;

/// 没有触摸能力的平台一律走鼠标模式。
bool get supportsTouch {
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
    case TargetPlatform.iOS:
    case TargetPlatform.fuchsia:
      return true;
    case TargetPlatform.windows:
    case TargetPlatform.macOS:
    case TargetPlatform.linux:
      return false;
  }
}
