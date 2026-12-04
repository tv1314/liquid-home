import 'package:material_ui/material_ui.dart';

import 'web_embed_stub.dart'
    if (dart.library.js_interop) 'web_embed_web.dart'
    as impl;

/// 在应用内嵌入网页（仅 Web 平台真正生效）。
Widget buildWebEmbed(String url) => impl.buildWebEmbed(url);
