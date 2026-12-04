import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'layout.dart';
import 'models.dart';

/// 桌面数据仓库。
///
/// 每个块都存自己的网格坐标（自由摆放，允许留空）。拖动只改坐标；
/// 松手落点压到别的块时，由 [resolveDrop] 把被压住的块沿阅读顺序往后挤。
///
/// 目前是内存实现：接口形状按后端 API 设计，后续替换成 HTTP 实现即可。
class DesktopRepository extends ChangeNotifier {
  DesktopRepository();

  final List<List<DesktopBlock>> _pages = <List<DesktopBlock>>[
    <DesktopBlock>[],
    <DesktopBlock>[],
  ];
  final List<DesktopNote> notes = <DesktopNote>[];
  int _seq = 1000;

  /// 当前布局使用的列数（断点）。
  int _columns = GridMetrics.defaultColumns;

  /// 当前布局能放下的行数（由视口高度算出）。
  int _maxRows = 6;

  int get columns => _columns;

  int get maxRows => _maxRows;

  int get pageCount => _pages.length;

  String nextId(String prefix) => '$prefix-${_seq++}';

  /// 界面层直接修改模型字段后，用它触发重建。
  void touch() => notifyListeners();

  /// 用服务端数据整体替换当前桌面（启动、登录、切换作用域时调用）。
  void replaceAll({
    required int pageCount,
    required List<DesktopBlock> blocks,
    required List<DesktopNote> notes,
    required int columns,
    int maxRows = 6,
  }) {
    _pages.clear();
    final int count = math.max(1, pageCount);
    for (int i = 0; i < count; i++) {
      _pages.add(<DesktopBlock>[]);
    }
    for (final DesktopBlock block in blocks) {
      final int page = block.page.clamp(0, _pages.length - 1);
      block.page = page;
      _pages[page].add(block);
    }
    this.notes
      ..clear()
      ..addAll(notes);
    _columns = columns;
    _maxRows = maxRows;
    _seq = _nextSeq(blocks, notes);
    notifyListeners();
  }

  /// 服务端 id 形如 `icon-1044` / `item-1000`：续号时跳过已用过的数字。
  int _nextSeq(List<DesktopBlock> blocks, List<DesktopNote> notes) {
    int maxValue = 999;
    void consider(String id) {
      final int dash = id.lastIndexOf('-');
      if (dash < 0) return;
      final int? value = int.tryParse(id.substring(dash + 1));
      if (value != null && value > maxValue) maxValue = value;
    }

    void walkItem(DesktopItem item) {
      consider(item.id);
      for (final DesktopItem child in item.children) {
        walkItem(child);
      }
    }

    for (final DesktopBlock block in blocks) {
      consider(block.id);
      if (block is IconBlock) walkItem(block.item);
    }
    for (final DesktopNote note in notes) {
      consider(note.id);
    }
    return maxValue + 1;
  }

  /// 一页的块。
  List<DesktopBlock> blocksOf(int page) => page >= 0 && page < _pages.length
      ? List<DesktopBlock>.unmodifiable(_pages[page])
      : const <DesktopBlock>[];

  /// 所有页的块。
  List<DesktopBlock> get blocks => <DesktopBlock>[
    for (final List<DesktopBlock> page in _pages) ...page,
  ];

  /// 切换断点时先保存旧布局、再套用/迁移新布局，并把放不下的块挪到下一页。
  ///
  /// [notify] 为 false 时供 build 期间同步整理使用，避免 build 中触发重建。
  void applyGrid(int columns, int maxRows, {bool notify = true}) {
    if (columns == _columns && maxRows == _maxRows) return;
    final int oldColumns = _columns;
    final int oldRows = _maxRows;
    final bool columnsChanged = columns != oldColumns;

    if (columnsChanged) {
      for (final List<DesktopBlock> page in _pages) {
        for (final DesktopBlock block in page) {
          block.layouts[oldColumns] = GridPlacement(
            block.x,
            block.y,
            block.w,
            block.h,
          );
        }
      }
      for (final DesktopNote note in notes) {
        note.layouts[oldColumns] = NotePlacement(
          note.x,
          note.y,
          note.w,
          note.h,
        );
      }
      for (final DesktopNote note in notes) {
        final NotePlacement? saved = note.layouts[columns];
        if (saved != null) {
          note.x = saved.x;
          note.y = saved.y;
          note.w = saved.w;
          note.h = saved.h;
        }
      }
    }

    for (int i = 0; i < _pages.length; i++) {
      final List<DesktopBlock> ordered = _pages[i].toList()
        ..sort(
          (DesktopBlock a, DesktopBlock b) =>
              a.y != b.y ? a.y.compareTo(b.y) : a.x.compareTo(b.x),
        );
      final List<DesktopBlock> placed = <DesktopBlock>[];
      final List<DesktopBlock> overflow = <DesktopBlock>[];
      for (final DesktopBlock block in ordered) {
        if (columnsChanged) {
          final GridPlacement? saved = block.layouts[columns];
          if (saved != null) {
            block.x = saved.x;
            block.y = saved.y;
            block.w = saved.w;
            block.h = saved.h;
          } else {
            // 没有该断点的记录：横向按列比例、纵向按行数比例迁移。
            block.x = (block.x * columns / oldColumns).round().clamp(
              0,
              math.max(0, columns - block.w),
            );
            final int scaledRow = oldRows <= 0 || oldRows == maxRows
                ? block.y
                : (block.y * maxRows / oldRows).round();
            block.y = scaledRow.clamp(0, math.max(0, maxRows - block.h));
          }
        }

        if (block.w > columns) block.w = columns;
        // 行/列数变少时，块原来的坐标可能越界。如果不夹回范围，
        // 每次都会被判“放不下”并不断往后追加新页（无限循环卡死）。
        block.x = block.x.clamp(0, math.max(0, columns - block.w));
        block.y = block.y.clamp(0, math.max(0, maxRows - block.h));

        if (block.h > maxRows) {
          // 比整页还高：放在顶部，避免无限往下一页推。
          block.x = 0;
          block.y = 0;
          block.page = i;
          placed.add(block);
          continue;
        }

        final GridCell? cell =
            findFreeCell(
              placed,
              block.w,
              block.h,
              columns: columns,
              startCol: block.x,
              startRow: block.y,
              maxRows: maxRows,
            ) ??
            findFreeCell(
              placed,
              block.w,
              block.h,
              columns: columns,
              maxRows: maxRows,
            );
        if (cell == null || cell.row + block.h > maxRows) {
          overflow.add(block);
          continue;
        }
        block.x = cell.col;
        block.y = cell.row;
        block.page = i;
        placed.add(block);
      }

      _pages[i] = placed;
      if (overflow.isNotEmpty) {
        _ensurePage(i + 1);
        for (final DesktopBlock block in overflow) {
          block.page = i + 1;
          _pages[i + 1].add(block);
        }
      }
    }

    _columns = columns;
    _maxRows = maxRows;
    for (final List<DesktopBlock> page in _pages) {
      for (final DesktopBlock block in page) {
        block.layouts[columns] = GridPlacement(
          block.x,
          block.y,
          block.w,
          block.h,
        );
      }
    }
    for (final DesktopNote note in notes) {
      note.layouts[columns] = NotePlacement(note.x, note.y, note.w, note.h);
    }
    if (notify) notifyListeners();
  }

  void _ensurePage(int index) {
    while (_pages.length <= index) {
      _pages.add(<DesktopBlock>[]);
    }
  }

  int indexOfBlock(DesktopBlock block) {
    if (block.page < 0 || block.page >= _pages.length) return -1;
    return _pages[block.page].indexOf(block);
  }

  List<DesktopNote> notesOf(int page) =>
      notes.where((DesktopNote n) => n.page == page).toList()
        ..sort((DesktopNote a, DesktopNote b) => a.z.compareTo(b.z));

  /// 桌面上的全部图标（含文件夹子项），供搜索使用。
  List<DesktopItem> get allItems {
    final List<DesktopItem> result = <DesktopItem>[];
    void collect(DesktopItem item) {
      result.add(item);
      for (final DesktopItem child in item.children) {
        collect(child);
      }
    }

    for (final DesktopBlock block in blocks) {
      if (block is IconBlock) collect(block.item);
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // 自由摆放
  // ---------------------------------------------------------------------------

  /// 拖动开始时把块「拿起」：从页列表移除，不参与遮挡与挤开。
  int detach(DesktopBlock block) {
    final int index = indexOfBlock(block);
    if (index >= 0) _pages[block.page].removeAt(index);
    notifyListeners();
    return index;
  }

  /// 松手放下：应用 [resolveDrop] 算出的全部坐标，并把块放回这一页。
  void commitDrop(
    int page,
    DesktopBlock block,
    Map<String, GridCell> positions, {
    bool notify = true,
  }) {
    if (page < 0 || page >= _pages.length) return;
    for (final DesktopBlock other in _pages[page]) {
      final GridCell? cell = positions[other.id];
      if (cell != null) {
        other.x = cell.col;
        other.y = cell.row;
      }
    }
    final GridCell? cell = positions[block.id];
    if (cell != null) {
      block.x = cell.col;
      block.y = cell.row;
    }
    block.page = page;
    _pages[page].add(block);
    for (final DesktopBlock other in _pages[page]) {
      other.layouts[_columns] = GridPlacement(
        other.x,
        other.y,
        other.w,
        other.h,
      );
    }
    if (notify) notifyListeners();
  }

  /// 从 [startCol]/[startRow] 开始找第一个能放下 w×h 的空位。
  GridCell? freeCell(
    int page,
    int w,
    int h, {
    int startCol = 0,
    int startRow = 0,
  }) {
    if (page < 0 || page >= _pages.length) return null;
    return findFreeCell(
      _pages[page],
      w,
      h,
      columns: _columns,
      startCol: startCol,
      startRow: startRow,
    );
  }

  // ---------------------------------------------------------------------------
  // 增删改
  // ---------------------------------------------------------------------------

  /// 添加单个图标：自动找第一个空位。
  IconBlock? addIcon(DesktopItem item, int page) {
    if (page < 0 || page >= _pages.length) return null;
    final GridCell? cell = freeCell(page, 1, 1);
    if (cell == null) return null;
    final IconBlock block = IconBlock(
      id: nextId('icon'),
      page: page,
      x: cell.col,
      y: cell.row,
      item: item,
    );
    block.layouts[_columns] = GridPlacement(
      block.x,
      block.y,
      block.w,
      block.h,
    );
    _pages[page].add(block);
    notifyListeners();
    return block;
  }

  /// 新建一个空文件夹。
  IconBlock? addFolder(String name, int page) {
    return addIcon(
      DesktopItem(
        id: nextId('item'),
        name: name,
        icon: Icons.folder_rounded,
        color: 0xFF64D2FF,
        kind: ItemKind.folder,
      ),
      page,
    );
  }

  static String normalizeUrl(String raw) {
    final String t = raw.trim();
    if (t.isEmpty) return '';
    if (t.startsWith('http://') || t.startsWith('https://')) return t;
    return 'https://$t';
  }

  static int colorFor(String seed) {
    const List<int> palette = <int>[
      0xFF4F8CFF,
      0xFF2DD4BF,
      0xFFA855F7,
      0xFFF472B6,
      0xFF38BDF8,
      0xFFF97316,
      0xFF22C55E,
      0xFFFF5252,
    ];
    int hash = 0;
    for (final int unit in seed.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }

  /// 新建 URL 快捷方式，自动补全协议、取图标、按域名取色。
  IconBlock? addLink({
    required int page,
    required String name,
    required String url,
    OpenMode openMode = OpenMode.newTab,
    IconMode iconMode = IconMode.favicon,
  }) {
    final String normalized = normalizeUrl(url);
    if (normalized.isEmpty) return null;
    final String host = Uri.tryParse(normalized)?.host ?? '';
    final DesktopItem item = DesktopItem(
      id: nextId('item'),
      name: name.trim().isEmpty ? (host.isEmpty ? '快捷方式' : host) : name.trim(),
      url: normalized,
      color: colorFor(host.isEmpty ? name : host),
      iconMode: iconMode,
      // 图标由后端抓取高清版本后写入，这里先留空，避免远程小图标发糊。
      iconUrl: null,
      openMode: openMode,
    );
    return addIcon(item, page);
  }

  /// 卡片默认尺寸，单位是网格格数。
  static (int, int) sizeOf(WidgetType type) => switch (type) {
    WidgetType.clock => (2, 1),
    WidgetType.calendar => (2, 2),
    WidgetType.weather => (2, 1),
    WidgetType.news => (2, 1),
  };

  WidgetBlock? addWidget(WidgetType type, int page) {
    if (page < 0 || page >= _pages.length) return null;
    final (int w, int h) = sizeOf(type);
    final GridCell? cell = freeCell(page, w, h);
    if (cell == null) return null;
    final WidgetBlock block = WidgetBlock(
      id: nextId('widget'),
      page: page,
      x: cell.col,
      y: cell.row,
      w: w,
      h: h,
      type: type,
      config: <String, String>{
        'city': type == WidgetType.weather ? '杭州' : '上海',
        'lat': '31.2304',
        'lon': '121.4737',
      },
    );
    block.layouts[_columns] = GridPlacement(
      block.x,
      block.y,
      block.w,
      block.h,
    );
    _pages[page].add(block);
    notifyListeners();
    return block;
  }

  void resizeBlock(DesktopBlock block, int w, int h) {
    final int oldW = block.w;
    final int oldH = block.h;
    if (oldW == w && oldH == h) return;

    final List<DesktopBlock> others = <DesktopBlock>[
      for (final DesktopBlock other in blocksOf(block.page))
        if (!identical(other, block)) other,
    ];
    final int newW = math.max(1, w);
    final int newH = math.max(1, h);

    // 变大后如果压到别人，就近找空位；找不到就保持原尺寸。
    final bool hit = others.any(
      (DesktopBlock other) => rectsOverlap(
        block.x,
        block.y,
        newW,
        newH,
        other.x,
        other.y,
        other.w,
        other.h,
      ),
    );
    if (hit) {
      final GridCell? cell = findFreeCell(
        others,
        newW,
        newH,
        columns: _columns,
        startCol: block.x,
        startRow: block.y,
      );
      if (cell == null) return;
      block.x = cell.col;
      block.y = cell.row;
    }
    block.w = newW;
    block.h = newH;
    block.layouts[_columns] = GridPlacement(
      block.x,
      block.y,
      block.w,
      block.h,
    );
    notifyListeners();
  }

  /// 合并图标：目标是文件夹就放进去，否则在目标所在位置新建文件夹。
  ///
  /// [dragged] 必须已经被拎起（不在页列表里）。
  IconBlock? mergeIcons(IconBlock dragged, IconBlock target) {
    if (identical(dragged, target)) return null;
    if (indexOfBlock(dragged) >= 0) detach(dragged);

    if (target.item.kind == ItemKind.folder) {
      if (dragged.item.kind == ItemKind.folder) return null;
      target.item.children.add(dragged.item);
      notifyListeners();
      return target;
    }
    if (dragged.item.kind == ItemKind.folder) return null;

    final int index = indexOfBlock(target);
    if (index < 0) return null;
    final DesktopItem folder = DesktopItem(
      id: nextId('item'),
      name: '新建文件夹',
      icon: Icons.folder_rounded,
      color: 0xFF64D2FF,
      kind: ItemKind.folder,
      children: <DesktopItem>[target.item, dragged.item],
    );
    final IconBlock block = IconBlock(
      id: nextId('icon'),
      page: target.page,
      x: target.x,
      y: target.y,
      item: folder,
    );
    _pages[target.page][index] = block;
    notifyListeners();
    return block;
  }

  /// 解散文件夹：成员从文件夹所在位置开始，依次放到最近的空位。
  void dissolveFolder(IconBlock folder) {
    final int index = indexOfBlock(folder);
    if (index < 0) return;
    final int page = folder.page;
    final int startCol = folder.x;
    final int startRow = folder.y;
    _pages[page].removeAt(index);

    final List<IconBlock> added = <IconBlock>[];
    for (final DesktopItem child in folder.item.children) {
      final GridCell? cell = findFreeCell(
        <DesktopBlock>[..._pages[page], ...added],
        1,
        1,
        startCol: startCol,
        startRow: startRow,
      );
      if (cell == null) break;
      added.add(
        IconBlock(
          id: nextId('icon'),
          page: page,
          x: cell.col,
          y: cell.row,
          item: child,
        ),
      );
    }
    _pages[page].insertAll(index, added);
    notifyListeners();
  }

  void removeBlock(DesktopBlock block) {
    final int index = indexOfBlock(block);
    if (index < 0) return;
    _pages[block.page].removeAt(index);
    notifyListeners();
  }

  /// 移到另一页的空位（菜单「移动到第 N 页」）。
  bool moveBlockToPage(DesktopBlock block, int page) {
    if (page == block.page || page < 0 || page >= _pages.length) return false;
    final GridCell? cell = freeCell(page, block.w, block.h);
    if (cell == null) return false;
    _pages[block.page].remove(block);
    block.page = page;
    block.x = cell.col;
    block.y = cell.row;
    block.layouts[_columns] = GridPlacement(
      block.x,
      block.y,
      block.w,
      block.h,
    );
    _pages[page].add(block);
    notifyListeners();
    return true;
  }

  void addPage() {
    _pages.add(<DesktopBlock>[]);
    notifyListeners();
  }

  void removePage(int index) {
    if (_pages.length <= 1) return;
    if (index < 0 || index >= _pages.length) return;
    _pages.removeAt(index);
    notes.removeWhere((DesktopNote n) => n.page == index);
    for (int i = 0; i < _pages.length; i++) {
      for (final DesktopBlock block in _pages[i]) {
        block.page = i;
      }
    }
    for (final DesktopNote note in notes) {
      if (note.page > index) note.page -= 1;
    }
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // 便签（自由定位层，不参与网格）
  // ---------------------------------------------------------------------------

  DesktopNote addNote({
    required int page,
    required double x,
    required double y,
    required double w,
    required double h,
    String title = '',
    String text = '',
  }) {
    final int topZ = notes.fold<int>(
      0,
      (int prev, DesktopNote n) => math.max(prev, n.z),
    );
    final DesktopNote note = DesktopNote(
      id: nextId('note'),
      page: page,
      x: x,
      y: y,
      w: w,
      h: h,
      title: title,
      text: text,
      colorIndex: notes.length % 3,
      z: topZ + 1,
    );
    note.layouts[_columns] = NotePlacement(note.x, note.y, note.w, note.h);
    notes.add(note);
    notifyListeners();
    return note;
  }

  void updateNote(DesktopNote note) {
    note.layouts[_columns] = NotePlacement(note.x, note.y, note.w, note.h);
    notifyListeners();
  }

  void deleteNote(DesktopNote note) {
    notes.removeWhere((DesktopNote n) => n.id == note.id);
    notifyListeners();
  }

  void bringToFront(DesktopNote note) {
    if (notes.isEmpty) return;
    note.z = notes.fold<int>(0, (int p, DesktopNote n) => math.max(p, n.z)) + 1;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // 种子数据：用于首屏演示，接后端后整段删除。
  // ---------------------------------------------------------------------------
}
