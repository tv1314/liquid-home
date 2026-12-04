import 'package:material_ui/material_ui.dart';

import 'models.dart';

/// 桌面模型 ↔ 后端 JSON（字段名与 `docs/后端接口文档.md` 一致）。

/// 老数据里可能存着带域名的 /media/...，统一压成相对路径，避免反代端口变化。
String? _relativeMedia(String? value) {
  if (value == null) return null;
  final Uri? uri = Uri.tryParse(value);
  if (uri == null) return value;
  if ((uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.path.startsWith('/media/')) {
    return uri.path + (uri.hasQuery ? '?${uri.query}' : '');
  }
  return value;
}

Map<String, dynamic> itemToJson(DesktopItem item) => <String, dynamic>{
  'id': item.id,
  'name': item.name,
  'url': item.url,
  'kind': item.kind.name,
  'icon_mode': item.iconMode.name,
  'icon_url': item.iconUrl,
  'color': item.color,
  'open_mode': item.openMode.name,
  'app_key': item.appKey,
  'children': <Map<String, dynamic>>[
    for (final DesktopItem child in item.children) itemToJson(child),
  ],
};

DesktopItem itemFromJson(Map<String, dynamic> json) {
  final String name = '${json['name'] ?? ''}';
  final String? appKey = json['app_key'] as String?;
  final ItemKind kind = ItemKind.values.firstWhere(
    (ItemKind value) => value.name == json['kind'],
    orElse: () => ItemKind.link,
  );
  final List<DesktopItem> children = <DesktopItem>[
    for (final Object? child in (json['children'] as List<Object?>? ?? const <Object?>[]))
      if (child is Map) itemFromJson(Map<String, dynamic>.from(child)),
  ];
  return DesktopItem(
    id: '${json['id'] ?? ''}',
    name: name,
    url: '${json['url'] ?? ''}',
    icon: iconForItem(name: name, appKey: appKey, kind: kind),
    color: (json['color'] as num?)?.toInt() ?? 0xFF5B6CFF,
    kind: kind,
    appKey: appKey,
    iconUrl: _relativeMedia(json['icon_url'] as String?),
    iconMode: IconMode.values.firstWhere(
      (IconMode value) => value.name == json['icon_mode'],
      orElse: () => IconMode.material,
    ),
    openMode: OpenMode.values.firstWhere(
      (OpenMode value) => value.name == json['open_mode'],
      orElse: () => OpenMode.newTab,
    ),
    children: children,
  );
}

/// 文档约定图标由前端根据 `app_key` / 名称映射，这里与种子数据保持一致。
const Map<String, IconData> _iconsByName = <String, IconData>{
  '飞牛 NAS': Icons.dns_rounded,
  '路由器': Icons.router_rounded,
  'Jellyfin': Icons.movie_filter_rounded,
  '相册': Icons.photo_library_rounded,
  '下载': Icons.download_rounded,
  'GitHub': Icons.code_rounded,
  'Notion': Icons.description_rounded,
  'Figma': Icons.draw_rounded,
  '语雀': Icons.menu_book_rounded,
  '邮件': Icons.mail_rounded,
  '哔哩哔哩': Icons.live_tv_rounded,
  'YouTube': Icons.play_circle_fill_rounded,
  'Spotify': Icons.music_note_rounded,
  'Steam': Icons.sports_esports_rounded,
  'ChatGPT': Icons.auto_awesome_rounded,
  '计算器': Icons.calculate_rounded,
  '终端': Icons.terminal_rounded,
  '知乎': Icons.question_answer_rounded,
  'Telegram': Icons.send_rounded,
  '少数派': Icons.article_rounded,
  'V2EX': Icons.forum_rounded,
  '飞书': Icons.chat_bubble_rounded,
  '坚果云': Icons.cloud_rounded,
  '百度网盘': Icons.cloud_upload_rounded,
  '阿里云盘': Icons.cloud_queue_rounded,
  '网易云音乐': Icons.headphones_rounded,
  '淘宝': Icons.shopping_bag_rounded,
  '京东': Icons.local_mall_rounded,
  '豆瓣': Icons.menu_book_rounded,
  '微博': Icons.tag_rounded,
  '小红书': Icons.photo_camera_rounded,
};

IconData iconForItem({
  required String name,
  String? appKey,
  required ItemKind kind,
}) {
  if (kind == ItemKind.folder) return Icons.folder_rounded;
  if (appKey == 'calculator') return Icons.calculate_rounded;
  return _iconsByName[name.trim()] ?? Icons.public_rounded;
}

WidgetType widgetTypeFromName(Object? name) => WidgetType.values.firstWhere(
  (WidgetType value) => value.name == name,
  orElse: () => WidgetType.clock,
);

Map<String, dynamic> blockToJson(DesktopBlock block) {
  final Map<String, dynamic> json = <String, dynamic>{
    'id': block.id,
    'page': block.page,
    'kind': block is IconBlock ? 'icon' : 'widget',
    'x': block.x,
    'y': block.y,
    'w': block.w,
    'h': block.h,
  };
  if (block.layouts.isNotEmpty) {
    json['layouts'] = <String, List<int>>{
      for (final MapEntry<int, GridPlacement> entry in block.layouts.entries)
        '${entry.key}': <int>[
          entry.value.x,
          entry.value.y,
          entry.value.w,
          entry.value.h,
        ],
    };
  }
  if (block is IconBlock) {
    json['item'] = itemToJson(block.item);
  } else if (block is WidgetBlock) {
    json['widget_type'] = block.type.name;
    json['config'] = block.config;
  }
  return json;
}

DesktopBlock? blockFromJson(Map<String, dynamic> json) {
  final String id = '${json['id'] ?? ''}';
  if (id.isEmpty) return null;
  final int page = (json['page'] as num?)?.toInt() ?? 0;
  final int x = (json['x'] as num?)?.toInt() ?? 0;
  final int y = (json['y'] as num?)?.toInt() ?? 0;
  final int w = (json['w'] as num?)?.toInt() ?? 1;
  final int h = (json['h'] as num?)?.toInt() ?? 1;

  if (json['kind'] == 'widget') {
    final Map<String, String> config = <String, String>{};
    final Object? raw = json['config'];
    if (raw is Map) {
      raw.forEach((Object? key, Object? value) {
        config['$key'] = value == null ? '' : '$value';
      });
    }
    return _withLayouts(
      WidgetBlock(
        id: id,
        page: page,
        x: x,
        y: y,
        w: w,
        h: h,
        type: widgetTypeFromName(json['widget_type']),
        config: config,
      ),
      json['layouts'],
    );
  }

  final Object? rawItem = json['item'];
  if (rawItem is! Map) return null;
  return _withLayouts(
    IconBlock(
      id: id,
      page: page,
      x: x,
      y: y,
      item: itemFromJson(Map<String, dynamic>.from(rawItem)),
    ),
    json['layouts'],
  );
}

T _withLayouts<T extends DesktopBlock>(T block, Object? raw) {
  if (raw is Map) {
    raw.forEach((Object? key, Object? value) {
      final int? columns = int.tryParse('$key');
      if (columns == null || value is! List || value.length != 4) return;
      final int? lx = (value[0] as num?)?.toInt();
      final int? ly = (value[1] as num?)?.toInt();
      final int? lw = (value[2] as num?)?.toInt();
      final int? lh = (value[3] as num?)?.toInt();
      if (lx == null || ly == null || lw == null || lh == null) return;
      block.layouts[columns] = GridPlacement(lx, ly, lw, lh);
    });
  }
  return block;
}

Map<String, dynamic> noteToJson(DesktopNote note) => <String, dynamic>{
  'id': note.id,
  'page': note.page,
  'x': note.x,
  'y': note.y,
  'w': note.w,
  'h': note.h,
  'title': note.title,
  'text': note.text,
  'color_index': note.colorIndex,
  'font_size': note.fontSize,
  'locked': note.locked,
  'z': note.z,
  'layouts': <String, List<double>>{
    for (final MapEntry<int, NotePlacement> entry in note.layouts.entries)
      '${entry.key}': <double>[
        entry.value.x,
        entry.value.y,
        entry.value.w,
        entry.value.h,
      ],
  },
};

DesktopNote noteFromJson(Map<String, dynamic> json) {
  final DesktopNote note = DesktopNote(
  id: '${json['id'] ?? ''}',
  page: (json['page'] as num?)?.toInt() ?? 0,
  x: (json['x'] as num?)?.toDouble() ?? 0,
  y: (json['y'] as num?)?.toDouble() ?? 0,
  w: (json['w'] as num?)?.toDouble() ?? 0.2,
  h: (json['h'] as num?)?.toDouble() ?? 0.1,
  title: '${json['title'] ?? ''}',
  text: '${json['text'] ?? ''}',
  colorIndex: (json['color_index'] as num?)?.toInt() ?? 0,
  fontSize: (json['font_size'] as num?)?.toDouble() ?? 15,
    locked: json['locked'] == true,
    z: (json['z'] as num?)?.toInt() ?? 1,
  );
  final Object? rawLayouts = json['layouts'];
  if (rawLayouts is Map) {
    rawLayouts.forEach((Object? key, Object? value) {
      final int? columns = int.tryParse('$key');
      if (columns == null || value is! List || value.length != 4) return;
      final double? x = (value[0] as num?)?.toDouble();
      final double? y = (value[1] as num?)?.toDouble();
      final double? w = (value[2] as num?)?.toDouble();
      final double? h = (value[3] as num?)?.toDouble();
      if (x == null || y == null || w == null || h == null) return;
      note.layouts[columns] = NotePlacement(x, y, w, h);
    });
  }
  return note;
}

/// `GET /api/desktop` 的解析结果。
class RemoteDesktop {
  const RemoteDesktop({
    required this.columns,
    required this.revision,
    required this.pageCount,
    required this.blocks,
    required this.notes,
  });

  final int columns;

  /// 服务端版本号：保存时带上，避免另一个窗口用旧快照覆盖新布局。
  final int revision;

  final int pageCount;
  final List<DesktopBlock> blocks;
  final List<DesktopNote> notes;

  static RemoteDesktop fromJson(Map<String, dynamic> json) {
    final List<Object?> rawPages =
        json['pages'] as List<Object?>? ?? const <Object?>[];
    final int pageFromPages = rawPages.length;
    final List<DesktopBlock> blocks = <DesktopBlock>[
      for (final Object? raw in (json['blocks'] as List<Object?>? ?? const <Object?>[]))
        if (raw is Map) ...<DesktopBlock>[
          if (blockFromJson(Map<String, dynamic>.from(raw)) case final DesktopBlock block)
            block,
        ],
    ];
    final List<DesktopNote> notes = <DesktopNote>[
      for (final Object? raw in (json['notes'] as List<Object?>? ?? const <Object?>[]))
        if (raw is Map) noteFromJson(Map<String, dynamic>.from(raw)),
    ];
    int pageCount = pageFromPages;
    for (final DesktopBlock block in blocks) {
      if (block.page + 1 > pageCount) pageCount = block.page + 1;
    }
    for (final DesktopNote note in notes) {
      if (note.page + 1 > pageCount) pageCount = note.page + 1;
    }
    return RemoteDesktop(
      columns: (json['columns'] as num?)?.toInt() ?? GridMetrics.defaultColumns,
      revision: (json['revision'] as num?)?.toInt() ?? 0,
      pageCount: pageCount < 1 ? 1 : pageCount,
      blocks: blocks,
      notes: notes,
    );
  }
}
