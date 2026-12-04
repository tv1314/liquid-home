import 'package:web/web.dart' as web;

/// Web：有触摸点（手机、平板、带触摸屏的笔记本）或主指针是粗粒度时启用触摸手势。
bool get supportsTouch {
  try {
    if (web.window.navigator.maxTouchPoints > 0) return true;
    return web.window.matchMedia('(any-pointer: coarse)').matches;
  } catch (_) {
    return false;
  }
}
