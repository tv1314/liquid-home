import 'dart:ui_web' as ui_web;

import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

int _seq = 0;

/// 用 HtmlElementView 承载 iframe。每个实例注册一个唯一的 viewType，
/// 因为同一 viewType 的工厂只能注册一次。
Widget buildWebEmbed(String url) {
  final String viewType = 'liquid-iframe-${_seq++}';

  ui_web.platformViewRegistry.registerViewFactory(viewType, (int viewId) {
    final web.HTMLIFrameElement iframe = web.HTMLIFrameElement()
      ..src = url
      ..title = url;
    iframe.setAttribute('loading', 'lazy');
    iframe.setAttribute('referrerpolicy', 'no-referrer');
    iframe.style
      ..border = 'none'
      ..width = '100%'
      ..height = '100%'
      ..display = 'block';
    return iframe;
  });

  return HtmlElementView(viewType: viewType);
}
