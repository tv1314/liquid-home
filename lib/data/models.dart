import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 图标类型：外链 / 内建应用 / 文件夹。
enum ItemKind { link, app, folder }

/// URL 快捷方式的打开方式。
enum OpenMode {
  newTab('新窗口'),
  dialog('弹窗');

  const OpenMode(this.label);

  final String label;
}

/// 图标来源：内置图标 / 网站 favicon / 纯色首字。
enum IconMode { material, favicon, letter }

class DesktopItem {
  DesktopItem({
    required this.id,
    required this.name,
    this.url = '',
    this.icon = Icons.public,
    this.color = 0xFF5B6CFF,
    this.kind = ItemKind.link,
    this.appKey,
    this.iconUrl,
    this.iconMode = IconMode.material,
    this.openMode = OpenMode.newTab,
    List<DesktopItem>? children,
  }) : children = children ?? <DesktopItem>[];

  final String id;
  String name;
  String url;
  IconData icon;
  int color;
  ItemKind kind;
  String? appKey;
  String? iconUrl;
  IconMode iconMode;
  OpenMode openMode;
  final List<DesktopItem> children;

  Color get tint => Color(color);

  String get host {
    if (url.isEmpty) return '';
    try {
      return Uri.parse(url).host;
    } catch (_) {
      return '';
    }
  }

  /// 首字/首字母，用于纯色兜底图标。
  String get initial {
    final String trimmed = name.trim();
    if (trimmed.isEmpty) return '?';
    return trimmed.substring(0, 1).toUpperCase();
  }
}

/// 卡片小组件类型。
enum WidgetType {
  clock('时钟'),
  weather('天气'),
  calendar('日历'),
  news('新闻热点');

  const WidgetType(this.label);

  final String label;
}

/// 块在网格里的落点（列、行）。
class GridCell {
  const GridCell(this.col, this.row);

  final int col;
  final int row;

  /// 行优先比较：先把更靠上的算作更前，同一行再比列。
  bool isBefore(GridCell other) =>
      row < other.row || (row == other.row && col < other.col);

  @override
  bool operator ==(Object other) =>
      other is GridCell && other.col == col && other.row == row;

  @override
  int get hashCode => Object.hash(col, row);

  @override
  String toString() => 'GridCell($col, $row)';
}

/// 桌面上的一个块：自由定位在网格的 (x, y) 上。
///
/// 位置是存下来的真实数据：拖到哪就放哪，允许留空；只有压到别的块时
/// 才把被压住的块往后挤（见 `data/layout.dart`）。
/// 一个块在某个断点（列数）下的落位。
class GridPlacement {
  const GridPlacement(this.x, this.y, this.w, this.h);

  final int x;
  final int y;
  final int w;
  final int h;
}

abstract class DesktopBlock {
  DesktopBlock({
    required this.id,
    required this.page,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
  });

  final String id;
  int page;

  /// 左上角所在的格（列、行）。
  int x;
  int y;
  int w;
  int h;

  /// 按列数断点保存的布局：key 是列数，切到该断点时直接套用。
  final Map<int, GridPlacement> layouts = <int, GridPlacement>{};

  GridCell get cell => GridCell(x, y);

  String get title;
}

/// 单个图标块：图标 / 内建应用 / 文件夹，固定占一格。
class IconBlock extends DesktopBlock {
  IconBlock({
    required super.id,
    required super.page,
    required super.x,
    required super.y,
    required this.item,
  }) : super(w: 1, h: 1);

  final DesktopItem item;

  @override
  String get title => item.name;
}

class WidgetBlock extends DesktopBlock {
  WidgetBlock({
    required super.id,
    required super.page,
    required super.x,
    required super.y,
    required super.w,
    required super.h,
    required this.type,
    Map<String, String>? config,
  }) : config = config ?? <String, String>{};

  final WidgetType type;

  final Map<String, String> config;

  @override
  String get title => type.label;
}

/// 便签在某个断点（列数）下的位置与尺寸，坐标 0–1 归一化。
class NotePlacement {
  const NotePlacement(this.x, this.y, this.w, this.h);

  final double x;
  final double y;
  final double w;
  final double h;
}

/// 便签：自由定位层，坐标按 0–1 归一化，和网格无关。
class DesktopNote {
  DesktopNote({
    required this.id,
    required this.page,
    required this.x,
    required this.y,
    required this.w,
    required this.h,
    this.title = '',
    this.text = '',
    this.colorIndex = 0,
    this.fontSize = 15,
    this.locked = false,
    this.z = 1,
  });

  final String id;
  int page;
  double x;
  double y;
  double w;
  double h;
  String title;
  String text;
  int colorIndex;
  double fontSize;
  bool locked;
  int z;

  /// 按列数断点保存的布局：切到某个断点时套用，改位置/大小后回写。
  final Map<int, NotePlacement> layouts = <int, NotePlacement>{};

  Color get tint => _noteTints[colorIndex % _noteTints.length];

  static const List<Color> _noteTints = <Color>[
    Color(0xFFF7DE8B),
    Color(0xFF9BE3B8),
    Color(0xFFF6A8C0),
    Color(0xFF9FC5FF),
    Color(0xFFC3AEFF),
    Color(0xFFF7B98D),
    Color(0xFFF0F1F6),
    Color(0xFF3A3A44),
  ];
}

/// 网格尺寸计算：12 列固定，格子物理尺寸随视口缩放。
///
/// 宽度决定列宽上限，高度决定下限：当视口过矮时按高度收缩格子，
/// 保证「一屏装下」的约束不被打破，多余的水平空间居中留白。
class GridMetrics {
  const GridMetrics({
    required this.width,
    required this.height,
    required this.isPhone,
    this.columns = defaultColumns,
  });

  /// 默认 / 小屏的列数。
  static const int defaultColumns = 12;

  /// 大屏按断点增加列数：一列更窄，图标和卡片不会跟着无限放大。
  static int columnsFor(double width, {required bool isPhone}) {
    if (isPhone) return phoneColumns;
    if (width >= 3200) return 20;
    if (width >= 2200) return 16;
    return defaultColumns;
  }

  /// 手机固定 4 列（像 iOS 主屏那样分页，不再上下滚动）。
  static const int phoneColumns = 4;

  static const double minGap = 16;

  /// 高度受限时会拉大列间距把网格横向撑满，避免左右留白。
  static const double maxGap = 64;

  /// 设计基准：一页最多按 6 行来压高度。
  static const int fitRows = 6;

  final double width;
  final double height;
  final bool isPhone;

  /// 当前布局使用的列数（与仓库保存的断点一致）。
  final int columns;

  double get padding {
    if (width >= 2200) return 40;
    if (width >= 1440) return 24;
    if (width >= 1024) return 20;
    return 12;
  }

  double get topInset => isPhone ? 64 : 86;
  double get bottomInset => isPhone ? 56 : 76;

  double get contentHeight => height - topInset - bottomInset;

  /// 格子边长：窗口极窄/极矮时按 1px 兜底，避免出现负尺寸与除零。
  double get _cellByWidth => math.max(
    1,
    (width - padding * 2 - minGap * (columns - 1)) / columns,
  );

  double get _cellByHeight => math.max(
    1,
    (contentHeight - minGap * (fitRows - 1)) / fitRows,
  );

  double get cell => math.min(_cellByWidth, _cellByHeight);

  /// 水平间距：宽度富余时保持 16，高度受限时撑满整行。
  double get gap {
    if (cell >= _cellByWidth - 0.5) return minGap;
    final double stretched =
        (width - padding * 2 - cell * columns) / (columns - 1);
    return stretched.clamp(minGap, maxGap);
  }

  double get gridWidth => cell * columns + gap * (columns - 1);

  double get originX => (width - gridWidth) / 2;

  double spanW(int cells) => cell * cells + gap * (cells - 1);

  double spanH(int cells) => cell * cells + minGap * (cells - 1);

  double xOf(int col) => originX + col * (cell + gap);

  double yOf(int row) => topInset + row * (cell + minGap);

  /// 块落在某格时的像素矩形。
  Rect cellRect(GridCell cell, int w, int h) =>
      Rect.fromLTWH(xOf(cell.col), yOf(cell.row), spanW(w), spanH(h));

  /// 指针落在哪一格：用 floor 而不是四舍五入，抓着图标右半边时
  /// 目标格仍是图标自己，不会一拎起就挤到下一格。
  int colAt(double px) => ((px - originX) / (cell + gap)).floor();

  int rowAt(double py) => ((py - topInset) / (cell + minGap)).floor();

  int get maxRows =>
      math.max(1, ((contentHeight + minGap) / (cell + minGap)).floor());
}
