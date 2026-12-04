import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/glass.dart';
import '../../core/touch_support.dart';
import '../../core/wallpaper.dart';
import '../../data/api.dart';
import '../../data/layout.dart';
import '../../data/models.dart';
import '../../data/repository.dart';
import '../../data/sync.dart';
import '../apps/calculator.dart';
import '../apps/url_dialog.dart';
import '../auth/login_dialog.dart';
import '../blocks/group_block.dart';
import '../blocks/jiggle.dart';
import '../../data/settings.dart';
import '../blocks/link_editor.dart';
import '../blocks/widget_cards.dart';
import '../blocks/widget_settings.dart';
import '../notes/notes_layer.dart';
import '../settings/settings_dialog.dart';

/// 桌面主界面：壁纸 + 分页网格 + 便签层 + 玻璃顶栏与页码。
class DesktopScreen extends StatefulWidget {
  const DesktopScreen({
    super.key,
    required this.settings,
    required this.api,
    this.touchSupported,
  });

  final SettingsStore settings;
  final ApiClient api;

  /// 为空时按设备能力自动判断（Web 看 maxTouchPoints）；测试可注入。
  final bool? touchSupported;

  @override
  State<DesktopScreen> createState() => _DesktopScreenState();
}

class _DesktopScreenState extends State<DesktopScreen>
    with WidgetsBindingObserver {
  final DesktopRepository _repo = DesktopRepository();
  late final DesktopSync _sync = DesktopSync(
    api: widget.api,
    repo: _repo,
    onError: _onSyncError,
  );
  final PageController _pager = PageController();
  final GlobalKey _viewportKey = GlobalKey();

  int _page = 0;
  bool _isPhone = false;

  /// 首次从后端拉取桌面期间不渲染空网格，也不允许把空桌面回写。
  bool _booting = true;

  /// 登录态与当前查看的桌面都由 [ApiClient] 决定。
  bool get _loggedIn => widget.api.loggedIn;
  bool get _viewingPublic => widget.api.scope == 'public';

  /// 公共桌面只有管理员能改；访客看公共桌面时完全只读。
  bool get _canEdit => _loggedIn && (!_viewingPublic || widget.api.isAdmin);

  /// 登录用户自己的设置：切到公共桌面后，右上角仍显示自己的昵称/头像。
  AppSettings? _ownSettings;


  /// iPad / 平板只在设备确实支持触摸时启用触摸手势：
  /// 不支持触摸（普通台式机/笔记本）时，无论窗口多窄都走鼠标模式。
  late final bool _touchSupported = widget.touchSupported ?? supportsTouch;

  /// 最近一次按下的指针类型：混合设备（触摸屏 + 鼠标）以实际输入为准。
  bool? _pointerTouch;

  bool get _touchGestures => _touchSupported && (_pointerTouch ?? true);
  String? _editingNoteId;
  Offset? _lastPointer;
  GridMetrics? _lastMetrics;

  // 框选新建便签
  Offset? _drawStart;
  Offset? _drawCurrent;
  bool _drawing = false;
  Offset _drawGlobalStart = Offset.zero;

  /// 框选预览矩形：拖动中通过 notifier 更新，避免 setState 打断指针事件。
  final ValueNotifier<Rect?> _draftNotifier = ValueNotifier<Rect?>(null);

  // 跟手翻页：桌面/平板横向拖动时直接驱动 PageView 的滚动位置。
  bool _pageDragging = false;
  bool _modeDecided = false;
  bool _pageMode = false;
  double _pageDragStartPixels = 0;
  int _pageDragStartPage = 0;

  // 左上角提示气泡
  OverlayEntry? _toastEntry;

  /// 框选预览矩形：宽高都超过 48px 才显示蓝框，避免轻点/抖动闪一下。
  void _updateDraft() {
    final Offset? a = _drawStart;
    final Offset? b = _drawCurrent;
    if (!_drawing || _pageDragging || a == null || b == null) {
      _draftNotifier.value = null;
      return;
    }
    final Rect rect = Rect.fromPoints(a, b);
    _draftNotifier.value = rect.width < 48 || rect.height < 48 ? null : rect;
  }

  // 拖放状态机：idle → pressing（6px 内）→ dragging（拎起）→ dropping → idle
  _DragSession? _drag;
  DesktopBlock? _pressBlock;
  int? _pressPointer;
  Offset _pressGlobal = Offset.zero;

  /// 是否允许开始拖动：桌面按下即允许；手机需要先长按。
  bool _pressArmed = false;

  /// 手机上长按已触发：松手时若没超过 8px 就弹菜单。
  bool _longPressed = false;
  DateTime _dragEndedAt = DateTime.fromMillisecondsSinceEpoch(0);

  // 拖动时：ghost 跟指针走；落点格只在变化时重排页面（实时挤开）。
  final ValueNotifier<int> _ghostTick = ValueNotifier<int>(0);
  final ValueNotifier<int> _slotTick = ValueNotifier<int>(0);

  late final Listenable _dragListenable = Listenable.merge(<Listenable>[
    _ghostTick,
    _slotTick,
  ]);

  Timer? _dropTimer;

  List<DesktopItem> _allItems = const <DesktopItem>[];

  // 跨页：边缘停留 600ms 翻页，翻页后 900ms 冷却
  Timer? _edgeTimer;
  int _edgeDirection = 0;
  DateTime _lastPageFlip = DateTime.fromMillisecondsSinceEpoch(0);

  // iOS 主屏编辑态
  bool _editMode = false;

  OverlayEntry? _menu;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKeyEvent);
    WidgetsBinding.instance.addObserver(this);
    widget.settings.addListener(_onSettingsChanged);
    _repo.addListener(_onRepoChanged);
    _bootstrap();
  }

  /// 切到后台/其它标签页时立刻把待保存的改动提交，避免防抖计时器被杀掉。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _sync.flushNow();
    }
  }

  /// 仓库有任何改动（拖拽/改名/便签/翻页）→ 防抖提交整份桌面。
  void _onRepoChanged() {
    if (_booting || !_canEdit) return;
    // 拖动中块被临时拎出列表，这时保存会把块从服务端删掉。
    if (_drag != null) return;
    _sync.schedule();
  }

  Future<void> _bootstrap() async {
    await widget.api.ready;
    try {
      await widget.settings.load();
    } catch (_) {
      // 设置加载失败时沿用默认值。
    }
    await _reloadRemote();
    if (mounted) setState(() => _booting = false);
  }

  Future<void> _reloadRemote() async {
    try {
      await _sync.load(widget.api.scope);
    } catch (error) {
      if (!mounted) return;
      _toast(
        error is ApiException
            ? '加载桌面失败：${error.message}'
            : '加载桌面失败，请检查后端服务',
      );
      return;
    }
    if (!mounted) return;
    // 切换桌面后页数可能变少：把当前页夹回范围内。
    final int target = _page.clamp(0, _repo.pageCount - 1);
    setState(() {
      _page = target;
      _editingNoteId = null;
      _editMode = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pager.hasClients) _pager.jumpToPage(target);
    });
    unawaited(_migrateRemoteIcons());
  }

  /// 把旧数据里指向远程 favicon 的图标迁移到后端本地缓存。
  ///
  /// 顺序执行，并且同一个 URL 只请求一次、结果应用到所有同 URL 的图标；
  /// 全部处理完只触发一次保存，避免并发争用 revision。
  Future<void> _migrateRemoteIcons() async {
    if (!_canEdit) return;
    final Map<String, String?> resolved = <String, String?>{};
    bool changed = false;
    for (final DesktopItem item in _repo.allItems) {
      if (item.iconMode != IconMode.favicon || item.url.isEmpty) continue;
      final String? iconUrl = item.iconUrl;
      // 已是高清本地图标，或已退化成字母图标，就不再请求。
      if (iconUrl == null || iconUrl.contains('/media/icons2/')) continue;
      final String? local = resolved.containsKey(item.url)
          ? resolved[item.url]
          : (resolved[item.url] = await _requestIcon(item.url));
      if (_applyIcon(item, local)) changed = true;
    }
    if (changed && mounted) _repo.touch();
  }

  void _onSyncError(Object error) {
    if (!mounted) return;
    if (error is ApiException) {
      if (error.isUnauthorized) {
        _handleSessionExpired();
        return;
      }
      if (error.isForbidden) {
        _toast('公共桌面只读，仅管理员可编辑');
        _reloadRemote();
        return;
      }
      if (error.status == 409) {
        // 另一个窗口改过桌面：丢掉本地旧快照，重新加载最新版本。
        _toast('桌面已在其他窗口更新，已重新加载');
        _reloadRemote();
        return;
      }
      _toast('保存失败：${error.message}');
      return;
    }
    _toast('保存失败：无法连接后端');
  }

  Future<void> _handleSessionExpired() async {
    await widget.api.logout();
    if (!mounted) return;
    setState(() {
      _ownSettings = null;
    });
    await widget.settings.load();
    await _reloadRemote();
    if (mounted) _toast('登录已过期，请重新登录');
  }

  /// 设置（主题/壁纸/昵称）变化后立即重绘桌面。
  void _onSettingsChanged() {
    AppColors.setLight(widget.settings.value.lightMode);
    // 用户桌面作用域下的设置 = 登录者自己的身份，切到公共桌面后继续用它显示昵称。
    if (_loggedIn && !_viewingPublic) {
      _ownSettings = widget.settings.value;
    }
    if (mounted) setState(() {});
  }

  bool _onKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent ||
        event.logicalKey != LogicalKeyboardKey.escape) {
      return false;
    }
    if (_menu != null) {
      _closeMenu();
      return true;
    }
    if (_editMode) {
      _exitEditMode();
      return true;
    }
    return false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onKeyEvent);
    _edgeTimer?.cancel();
    _dropTimer?.cancel();
    _drag?.mergeTimer?.cancel();
    _drag?.pushTimer?.cancel();
    widget.settings.removeListener(_onSettingsChanged);
    _ghostTick.dispose();
    _slotTick.dispose();
    _menu?.remove();

    _toastEntry?.remove();
    _draftNotifier.dispose();
    _pager.dispose();
    _repo.removeListener(_onRepoChanged);
    _sync.dispose();
    _repo.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // 打开图标
  // ---------------------------------------------------------------------------

  Future<void> _openItem(DesktopItem item) async {
    // 抬起在前，点击手势在后：正在拖动或刚拖完的那一下都不算点击。
    if (_drag != null ||
        DateTime.now().difference(_dragEndedAt) <
            const Duration(milliseconds: 250)) {
      return;
    }
    switch (item.kind) {
      case ItemKind.folder:
        DesktopBlock? folderBlock;
        for (final DesktopBlock block in _repo.blocks) {
          if (block is IconBlock && identical(block.item, item)) {
            folderBlock = block;
            break;
          }
        }
        await showFolderDialog(
          context,
          item,
          _openItem,
          anchor: _blockCenter(folderBlock) ?? _lastPointer,
          onChanged: _canEdit ? _repo.touch : null,
          onDetachOut: _canEdit ? _startFolderDragOut : null,
          onExternalMove: _canEdit ? _moveFolderDragOut : null,
          onExternalEnd: _canEdit ? _endFolderDragOut : null,
          onItemMenu: _showFolderItemMenu,
          refreshOn: _repo,
        );
      case ItemKind.app:
        if (item.appKey == 'calculator') {
          await showCalculator(context);
        }
      case ItemKind.link:
        if (item.url.isEmpty) return;
        if (item.openMode == OpenMode.dialog) {
          await showUrlDialog(context, item);
          return;
        }
        final Uri uri = Uri.parse(item.url);
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri, mode: LaunchMode.externalApplication);
        }
    }
  }

  /// 块中心的全局坐标（文件夹弹窗锚点）。
  Offset? _blockCenter(DesktopBlock? block) {
    if (block == null) return null;
    final GridMetrics? metrics = _lastMetrics;
    final RenderBox? viewport =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (metrics == null || viewport == null) return null;
    final Rect rect = metrics.cellRect(block.cell, block.w, block.h);
    final double pageOffset =
        (_pager.hasClients ? _pager.page ?? _page.toDouble() : _page.toDouble()) *
        viewport.size.width;
    return viewport.localToGlobal(
      rect.center + Offset(pageOffset, 0),
    );
  }

  /// 图标拖出文件夹：浮层立即隐藏，块以「已被拎起」的状态交给桌面拖放。
  void _startFolderDragOut(
    DesktopItem item,
    DesktopItem folder,
    Offset globalPosition,
  ) {
    if (!_canEdit) return;
    final GridMetrics? m = _lastMetrics;
    if (m == null) return;

    IconBlock? folderBlock;
    for (final DesktopBlock block in _repo.blocks) {
      if (block is IconBlock && identical(block.item, folder)) {
        folderBlock = block;
        break;
      }
    }
    if (folderBlock == null) return;
    final int page = folderBlock.page;

    // 最后一个成员被拖出 → 空文件夹自动删除。
    if (folder.children.isEmpty) _repo.removeBlock(folderBlock);

    final Offset local = _toLocal(globalPosition);
    final Size size = Size(m.spanW(1), m.spanH(1));
    final _DragSession session = _DragSession(
      block: IconBlock(
        id: _repo.nextId('icon'),
        page: page,
        x: m.colAt(local.dx),
        y: m.rowAt(local.dy),
        item: item,
      ),
      page: page,
      pointer: local,
      grab: Offset(size.width / 2, size.height / 2),
      size: size,
    );
    setState(() => _drag = session);
    _refreshDragTarget();
  }

  void _moveFolderDragOut(Offset globalPosition) =>
      _moveDrag(_toLocal(globalPosition));

  void _endFolderDragOut() {
    _dragEndedAt = DateTime.now();
    _endDrag();
  }

  // ---------------------------------------------------------------------------
  // 便签
  // ---------------------------------------------------------------------------

  void _createNoteAtPointer({Offset? anchor}) {
    if (!_requireEdit()) return;
    final RenderBox? box =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final Size size = box.size;
    final Offset local = anchor == null
        ? size.center(Offset.zero)
        : box.globalToLocal(anchor);
    final double w = 280 / size.width;
    final double h = 180 / size.height;
    final double x = (local.dx / size.width).clamp(0.0, 1 - w);
    final double y = (local.dy / size.height).clamp(0.0, 1 - h);
    final DesktopNote note = _repo.addNote(page: _page, x: x, y: y, w: w, h: h);
    setState(() => _editingNoteId = note.id);
  }

  void _createNoteFromRect(Rect rect) {
    if (!_requireEdit()) return;
    final RenderBox? box =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final Size size = box.size;
    final double w = (rect.width / size.width).clamp(0.1, 0.9);
    final double h = (rect.height / size.height).clamp(0.06, 0.9);
    final double x = (rect.left / size.width).clamp(0.0, 1 - w);
    final double y = (rect.top / size.height).clamp(0.0, 1 - h);
    final DesktopNote note = _repo.addNote(page: _page, x: x, y: y, w: w, h: h);
    setState(() => _editingNoteId = note.id);
  }

  /// 编辑动作的统一入口：只读桌面直接拦下并提示。
  bool _requireEdit() {
    if (_canEdit) return true;
    _toast(_loggedIn ? '公共桌面只读，仅管理员可编辑' : '公共桌面只读，登录后可编辑');
    return false;
  }

  // ---------------------------------------------------------------------------
  // 菜单
  // ---------------------------------------------------------------------------

  void _closeMenu() {
    _menu?.remove();
    _menu = null;
  }

  void _showMenu(Offset position, Widget content) {
    _closeMenu();
    final Size screen = MediaQuery.sizeOf(context);
    const double width = 238;
    final double left = position.dx.clamp(12.0, screen.width - width - 12);
    final double top = position.dy.clamp(
      12.0,
      math.max(12.0, screen.height - 440),
    );
    _menu = OverlayEntry(
      builder: (BuildContext context) {
        return Focus(
          autofocus: true,
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              _closeMenu();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Stack(
            children: <Widget>[
              Positioned.fill(
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (PointerDownEvent _) => _closeMenu(),
                ),
              ),
              Positioned(
                left: left,
                top: top,
                width: width,
                child: GlassScope(
                  child: GlassPanel(
                    radius: 24,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: content,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
    Overlay.of(context).insert(_menu!);
  }

  Widget _menuRow(
    IconData icon,
    String label,
    VoidCallback onTap, {
    bool danger = false,
    Widget? trailing,
  }) {
    final Color color = danger ? AppColors.danger : AppColors.inkSoft;
    return Pressable(
      onTap: () {
        _closeMenu();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(label, style: TextStyle(color: color, fontSize: 13)),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  Widget _menuDivider() => Container(
    height: 1,
    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    color: AppColors.stroke,
  );

  Widget _menuLabel(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
    child: Text(
      text,
      style: TextStyle(
        color: AppColors.inkFaint,
        fontSize: 10.5,
        letterSpacing: 0.6,
      ),
    ),
  );

  void _showDesktopMenu(Offset position) {
    if (!_canEdit) {
      _showMenu(
        position,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _menuLabel('公共桌面 · 只读'),
            if (!_loggedIn)
              _menuRow(Icons.person_outline_rounded, '登录后可编辑', _login)
            else
              _menuRow(
                Icons.person_outline_rounded,
                '切换到用户桌面',
                () => _switchDesktop(false),
              ),
            _menuDivider(),
            _menuRow(Icons.info_outline_rounded, '关于 Liquid Home', _showAbout),
          ],
        ),
      );
      return;
    }
    _showMenu(
      position,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _menuLabel('添加卡片'),
          _menuRow(Icons.schedule_rounded, '时钟', () {
            _addWidget(WidgetType.clock);
          }),
          _menuRow(Icons.wb_cloudy_rounded, '天气', () {
            _addWidget(WidgetType.weather);
          }),
          _menuRow(Icons.calendar_month_rounded, '日历', () {
            _addWidget(WidgetType.calendar);
          }),
          _menuDivider(),
          _menuRow(Icons.add_link_rounded, '添加快捷方式', _addLink),
          _menuRow(Icons.create_new_folder_outlined, '新建文件夹', _createFolder),
          _menuRow(Icons.calculate_rounded, '添加计算器', _addCalculator),
          _menuRow(
            Icons.sticky_note_2_outlined,
            '新建便签',
            () => _createNoteAtPointer(anchor: position),
          ),
          _menuRow(Icons.add_rounded, '新增一页', _addPage),
          if (_repo.pageCount > 1 &&
              _repo.blocksOf(_page).isEmpty &&
              _repo.notesOf(_page).isEmpty)
            _menuRow(
              Icons.delete_sweep_outlined,
              '删除当前页',
              _deleteCurrentPage,
              danger: true,
            ),
          _menuRow(Icons.grid_view_rounded, '编辑主屏幕', _enterEditMode),
          _menuDivider(),
          if (_loggedIn) _menuRow(Icons.settings_outlined, '设置', _openSettings),
        ],
      ),
    );
  }

  void _openSettings() {
    // 未登录（公共桌面）不提供设置。
    if (!_loggedIn) return;
    if (_viewingPublic && !widget.api.isAdmin) {
      _toast('公共桌面设置仅管理员可修改');
      return;
    }
    showSettingsDialog(context, widget.settings, widget.api);
  }

  void _showBlockMenu(DesktopBlock block, Offset position) {
    final IconBlock? icon = block is IconBlock ? block : null;
    final bool isFolder = icon != null && icon.item.kind == ItemKind.folder;
    if (!_canEdit) {
      _showMenu(
        position,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null)
              _menuRow(
                isFolder
                    ? Icons.folder_open_rounded
                    : Icons.open_in_new_rounded,
                isFolder ? '打开文件夹' : '打开',
                () => _openItem(icon.item),
              ),
            _menuLabel('只读桌面'),
          ],
        ),
      );
      return;
    }
    _showMenu(
      position,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null)
            _menuRow(
              isFolder ? Icons.folder_open_rounded : Icons.open_in_new_rounded,
              isFolder ? '打开文件夹' : '打开',
              () => _openItem(icon.item),
            ),
          if (icon != null && icon.item.kind == ItemKind.link)
            _menuRow(Icons.tune_rounded, '编辑快捷方式', () => _editIcon(icon)),
          if (icon != null && isFolder)
            _menuRow(
              Icons.folder_off_outlined,
              '解散文件夹',
              () => _repo.dissolveFolder(icon),
            ),
          if (icon != null)
            _menuRow(Icons.edit_outlined, '重命名', () => _renameBlock(block)),
          if (icon == null && block is WidgetBlock)
            if (block.type == WidgetType.weather)
              _menuRow(Icons.settings_outlined, '设置', () => _editWidget(block)),
          if (icon == null) ...<Widget>[
            _menuLabel('尺寸'),
            for (final (int w, int h, IconData sizeIcon, String label)
                in _allowedCardSizes(block))
              _menuRow(sizeIcon, label, () => _resizeBlock(block, w, h)),
          ],
          if (_repo.pageCount > 1) ...<Widget>[
            _menuLabel('移动到'),
            for (int p = 0; p < _repo.pageCount; p++)
              if (p != block.page)
                _menuRow(Icons.swap_horiz_rounded, '第 ${p + 1} 页', () {
                  if (!_repo.moveBlockToPage(block, p)) {
                    _toast('第 ${p + 1} 页没有空位');
                  }
                }),
          ],
          _menuRow(Icons.grid_view_rounded, '编辑主屏幕', _enterEditMode),
          _menuDivider(),
          _menuRow(Icons.delete_outline_rounded, '删除', () {
            _repo.removeBlock(block);
          }, danger: true),
        ],
      ),
    );
  }

  void _showNoteMenu(DesktopNote note, Offset position) {
    if (!_canEdit) {
      _toast('只读桌面，登录后可编辑');
      return;
    }
    _showMenu(
      position,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _menuLabel('颜色'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: List<Widget>.generate(8, (int i) {
                final bool active = note.colorIndex == i;
                return Pressable(
                  onTap: () {
                    note.colorIndex = i;
                    _repo.updateNote(note);
                    _closeMenu();
                  },
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: AppColors.noteColors[i],
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: active ? AppColors.ink : AppColors.stroke,
                        width: active ? 2 : 1,
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          _menuDivider(),
          _menuLabel('字号'),
          _menuRow(Icons.text_fields_rounded, '小', () {
            note.fontSize = 12;
            _repo.updateNote(note);
          }, trailing: note.fontSize <= 12 ? const _Check() : null),
          _menuRow(
            Icons.text_fields_rounded,
            '中',
            () {
              note.fontSize = 15;
              _repo.updateNote(note);
            },
            trailing: note.fontSize > 12 && note.fontSize <= 16
                ? const _Check()
                : null,
          ),
          _menuRow(Icons.text_fields_rounded, '大', () {
            note.fontSize = 19;
            _repo.updateNote(note);
          }, trailing: note.fontSize > 16 ? const _Check() : null),
          _menuDivider(),
          _menuRow(
            note.locked ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
            note.locked ? '解除锁定' : '锁定位置',
            () {
              note.locked = !note.locked;
              _repo.updateNote(note);
            },
          ),
          _menuRow(Icons.delete_outline_rounded, '删除便签', () {
            _repo.deleteNote(note);
          }, danger: true),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 编辑动作
  // ---------------------------------------------------------------------------

  void _addPage() {
    if (!_requireEdit()) return;
    _repo.addPage();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_pager.hasClients) return;
      _pager.animateToPage(
        _repo.pageCount - 1,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _deleteCurrentPage() {
    if (!_requireEdit()) return;
    if (_repo.pageCount <= 1) return;
    if (_repo.blocksOf(_page).isNotEmpty || _repo.notesOf(_page).isNotEmpty) {
      _toast('当前页还有图标、卡片或便签，先清空再删除');
      return;
    }
    final int index = _page;
    _repo.removePage(index);
    final int target = math.max(0, index - 1);
    setState(() {
      _page = target;
      _editingNoteId = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_pager.hasClients) _pager.jumpToPage(target);
    });
  }

  void _enterEditMode() {
    if (_editMode) return;
    if (!_requireEdit()) return;
    setState(() => _editMode = true);
  }

  void _exitEditMode() {
    if (!_editMode) return;
    setState(() => _editMode = false);
  }

  void _deleteIcon(IconBlock block) {
    if (!_requireEdit()) return;
    _repo.removeBlock(block);
  }

  /// 长按图标：桌面端进入编辑态（iOS 主屏），手机端沿用右键菜单。
  void _handleBlockLongPress(DesktopBlock block, [Offset? at]) {
    if (_drag != null) return;
    if (!_canEdit) return;
    if (DateTime.now().difference(_dragEndedAt) <
        const Duration(milliseconds: 350)) {
      return;
    }
    if (_touchGestures) {
      // 手机/iPad：长按先进入「可拖动」状态；若移动超过 8px 就开始拖，
      // 否则松手时再弹右键菜单。
      if (_pressBlock?.id != block.id) _pressBlock = block;
      if (at != null) _pressGlobal = at;
      _pressArmed = true;
      _longPressed = true;
      return;
    }
    _enterEditMode();
  }

  void _addWidget(WidgetType type) {
    if (!_requireEdit()) return;
    if (_repo.addWidget(type, _page) == null) _toast('当前页没有空位了');
  }

  Future<void> _addLink() async {
    if (!_requireEdit()) return;
    final LinkDraft? draft = await showLinkEditor(context);
    if (draft == null) return;
    final IconBlock? block = _repo.addLink(
      page: _page,
      name: draft.name,
      url: draft.url,
      openMode: draft.openMode,
      iconMode: draft.iconMode,
    );
    if (block == null) {
      _toast('当前页没有空位了');
      return;
    }
    unawaited(_fetchIcon(block.item, block.item.url));
  }

  void _addCalculator() {
    if (!_requireEdit()) return;
    final IconBlock? block = _repo.addIcon(
      DesktopItem(
        id: _repo.nextId('item'),
        name: '计算器',
        icon: Icons.calculate_rounded,
        color: 0xFFFF9F0A,
        kind: ItemKind.app,
        appKey: 'calculator',
      ),
      _page,
    );
    if (block == null) _toast('当前页没有空位了');
  }

  Future<void> _createFolder() async {
    if (!_requireEdit()) return;
    final IconBlock? block = _repo.addFolder('新建文件夹', _page);
    if (block == null) {
      _toast('当前页没有空位了');
      return;
    }
    await _renameBlock(block);
  }

  Future<void> _editIcon(IconBlock block) async {
    if (!_requireEdit()) return;
    await _editItem(block.item);
  }

  Future<void> _editItem(DesktopItem item) async {
    final LinkDraft? draft = await showLinkEditor(context, initial: item);
    if (draft == null) return;
    final String url = DesktopRepository.normalizeUrl(draft.url);
    final Uri? uri = Uri.tryParse(url);
    final String host = uri?.host ?? '';

    item.name = draft.name.isEmpty ? host : draft.name;
    item.url = url;
    item.openMode = draft.openMode;
    item.iconMode = draft.iconMode;
    // 交给后端抓取高清图标；抓不到会退回品牌色首字。
    item.iconUrl = null;
    item.color = DesktopRepository.colorFor(host.isEmpty ? item.name : host);
    _repo.touch();
    unawaited(_fetchIcon(item, item.url));
  }

  /// favicon 交给后端抓取并保存到 upload 目录，成功后把 iconUrl 换成
  /// 本地 /media/icons/... 地址；失败时保留原来的远程兜底地址。
  Future<void> _fetchIcon(DesktopItem item, String url) async {
    if (item.iconMode != IconMode.favicon || url.isEmpty) return;
    final String? local = await _requestIcon(url);
    if (!mounted) return;
    if (_applyIcon(item, local)) _repo.touch();
  }

  Future<String?> _requestIcon(String url) async {
    try {
      final Map<String, dynamic> result = await widget.api.fetchIcon(url);
      final String? local = result['url'] as String?;
      if (local == null || local.isEmpty) return null;
      return local;
    } catch (_) {
      // 网络/图标不可用时保持当前状态，不打断用户操作。
      return null;
    }
  }

  /// 应用抓取结果；返回是否真的有变化。
  bool _applyIcon(DesktopItem item, String? local) {
    if (local == null || local.isEmpty) {
      if (item.iconUrl == null) return false;
      item.iconUrl = null;
      return true;
    }
    if (item.iconUrl == local) return false;
    item.iconUrl = local;
    return true;
  }

  Future<void> _editWidget(WidgetBlock block) async {
    if (!_requireEdit()) return;
    final Map<String, String>? config = await showWidgetSettings(
      context,
      block,
    );
    if (config == null) return;
    block.config.addAll(config);
    _repo.touch();
  }

  void _toast(String message) {
    final OverlayState? overlay = Overlay.maybeOf(context);
    if (overlay == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message), duration: const Duration(seconds: 3)),
      );
      return;
    }
    _toastEntry?.remove();
    _toastEntry = null;

    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (BuildContext context) => Positioned(
        top: 12,
        left: 0,
        right: 0,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              // 浮层必须带默认文字样式，否则会出黄色双下划线。
              child: GlassTextScope(
                child: _ToastBubble(
                  text: message,
                  onClosed: () {
                    if (_toastEntry == entry) {
                      entry.remove();
                      _toastEntry = null;
                    }
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    _toastEntry = entry;
    overlay.insert(entry);
  }

  void _resizeBlock(DesktopBlock block, int w, int h) {
    if (!_requireEdit()) return;
    _repo.resizeBlock(block, w, h);
  }

  void _showFolderItemMenu(
    DesktopItem item,
    DesktopItem folder,
    Offset position,
  ) {
    if (!_canEdit) {
      _showMenu(
        position,
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _menuRow(
              Icons.open_in_new_rounded,
              item.kind == ItemKind.app ? '打开应用' : '打开',
              () => _openItem(item),
            ),
            _menuLabel('只读桌面'),
          ],
        ),
      );
      return;
    }
    _showMenu(
      position,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _menuRow(
            Icons.open_in_new_rounded,
            item.kind == ItemKind.app ? '打开应用' : '打开',
            () => _openItem(item),
          ),
          if (item.kind == ItemKind.link)
            _menuRow(Icons.tune_rounded, '编辑快捷方式', () => _editItem(item)),
          _menuRow(
            Icons.edit_outlined,
            '重命名',
            () => _renameFolderItem(item),
          ),
          _menuDivider(),
          _menuRow(
            Icons.delete_outline_rounded,
            '删除',
            () {
              folder.children.remove(item);
              _repo.touch();
            },
            danger: true,
          ),
        ],
      ),
    );
  }

  Future<void> _renameFolderItem(DesktopItem item) async {
    if (!_requireEdit()) return;
    final String? name = await showGlassDialog<String>(
      context: context,
      maxWidth: 380,
      builder: (BuildContext context) => _NameDialog(initial: item.name),
    );
    if (name == null || name.trim().isEmpty) return;
    item.name = name.trim();
    _repo.touch();
  }

  Future<void> _renameBlock(DesktopBlock block) async {
    if (!_requireEdit()) return;
    final String? name = await showGlassDialog<String>(
      context: context,
      maxWidth: 380,
      builder: (BuildContext context) => _NameDialog(initial: block.title),
    );
    if (name == null || name.trim().isEmpty) return;
    if (block is IconBlock) {
      block.item.name = name.trim();
    }
    _repo.touch();
  }

  // ---------------------------------------------------------------------------
  // 拖放：顺序即布局。拎起 → 其余块重排 → 指针只决定插入索引 → 松手落位。
  // 用 Listener 直接接管指针，避免被内层点击/长按手势抢走。
  // ---------------------------------------------------------------------------

  /// 指针 → 桌面坐标系（用 PageView 的盒子，翻页动画中也不会漂）。
  Offset _toLocal(Offset global) {
    final RenderBox? box =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    return box == null ? global : box.globalToLocal(global);
  }

  void _onBlockPointerDown(DesktopBlock block, PointerDownEvent e) {
    if (_drag != null) return;
    if (!_canEdit) return;
    // 以实际输入设备为准：触摸屏笔记本用鼠标时立即回到鼠标模式。
    if (e.kind == PointerDeviceKind.mouse) {
      _pointerTouch = false;
    } else if (e.kind == PointerDeviceKind.touch) {
      _pointerTouch = true;
    }
    if (!_touchGestures && (e.buttons & kPrimaryMouseButton) == 0) return;
    _pressBlock = block;
    _pressPointer = e.pointer;
    _pressGlobal = e.position;
    // 触摸设备先不武装：等长按后再允许拖动，否则会和翻页/滚动抢手势。
    _pressArmed = !_touchGestures;
    _longPressed = false;
  }

  /// 移动/松手挂在整页的 Listener 上：块拎起后会从树里移除，
  /// 挂在块自己身上的监听会跟着失效，拖动就会中途卡死。
  void _onRootPointerMove(PointerMoveEvent e) {
    if (_pressPointer != e.pointer) return;
    final DesktopBlock? block = _pressBlock;
    if (block == null) return;
    final Offset local = _toLocal(e.position);
    if (_drag == null) {
      // 没长按（手机）或按下后还没动够，就先当作点击/翻页。
      if (!_pressArmed) return;
      // 桌面 6px 拎起；手机/iPad 长按后 8px 开始拖。
      final double threshold = _touchGestures ? 8 : 6;
      if ((e.position - _pressGlobal).distance < threshold) return;
      _longPressed = false; // 已经开始拖，松手不再弹菜单
      _liftBlock(block, local);
      if (_drag == null) return;
    }
    _moveDrag(local);
  }

  void _onRootPointerUp(PointerEvent e) {
    if (_pressPointer != e.pointer) return;
    final bool wasDragging = _drag != null;
    final DesktopBlock? block = _pressBlock;
    final bool showMenu =
        !wasDragging && _touchGestures && _longPressed && block != null;
    _pressPointer = null;
    _pressBlock = null;
    _pressArmed = false;
    _longPressed = false;
    if (wasDragging) {
      _dragEndedAt = DateTime.now();
      _endDrag();
    } else if (showMenu) {
      _showBlockMenu(block, _pressGlobal);
    }
  }

  /// 拎起：块从页列表里拿出，原位置直接留空（自由摆放，不自动补位）。
  void _liftBlock(DesktopBlock block, Offset local) {
    final GridMetrics? m = _lastMetrics;
    if (m == null) return;
    _dropTimer?.cancel();
    _dropTimer = null;

    final Rect rect = m.cellRect(block.cell, block.w, block.h);
    final _DragSession session = _DragSession(
      block: block,
      page: block.page,
      pointer: local,
      grab: local - rect.topLeft,
      size: rect.size,
    )..target = block.cell;
    _repo.detach(block);
    setState(() => _drag = session);
    _refreshDragTarget();
  }

  void _moveDrag(Offset local) {
    final _DragSession? session = _drag;
    if (session == null || session.dropping) return;
    session.pointer = local;
    _refreshDragTarget();
    _ghostTick.value += 1;
    _maybeFlipPage(local);
  }

  /// 预测落点：看被拖块的中心点落在哪一格，再回推它的左上角。
  ///
  /// 不用指针/左上角取整，抓着图标边缘时也不会偏一格。
  void _refreshDragTarget() {
    final _DragSession? session = _drag;
    final GridMetrics? m = _lastMetrics;
    if (session == null || m == null) return;

    final Rect ghost = session.ghost;
    final Offset center = ghost.center;
    final IconBlock? under = _iconUnderGhostCenter();
    final bool inMergeZone = under != null && _isMergeZone(under);

    // 落点：压在图标左 1/3 → 插到它左边（它自己让位）；
    // 压在右 1/3 → 插到它右边（挤开右边那个）；空隙/空格按中心点就近取格。
    final GridCell target;
    if (under != null && !inMergeZone) {
      final double tile = (m.cell * 0.76).clamp(46.0, 96.0);
      final double left =
          m.cellRect(under.cell, under.w, under.h).left + (m.cell - tile) / 2;
      final bool leftThird = center.dx < left + tile / 3;
      target = GridCell(
        (leftThird ? under.x : under.x + under.w).clamp(
          0,
          m.columns - session.block.w,
        ),
        under.y.clamp(0, math.max(0, m.maxRows - session.block.h)),
      );
    } else {
      // 空隙/空格：按格子实际跨度归属——格内算本格，格缝算右边那一格。
      final int cellCol = ((center.dx - m.originX - m.cell) / (m.cell + m.gap))
          .ceil();
      final int cellRow =
          ((center.dy - m.topInset - m.cell) / (m.cell + GridMetrics.minGap))
              .ceil();
      target = GridCell(
        (cellCol - session.block.w ~/ 2).clamp(0, m.columns - session.block.w),
        (cellRow - session.block.h ~/ 2).clamp(
          0,
          math.max(0, m.maxRows - session.block.h),
        ),
      );
    }

    final bool targetChanged = target != session.target;
    session.target = target;

    // 原图标（含文件夹）左中右三等分：
    // 中间 1/3 → 合并；其余（左右 1/3、图标间空隙、空格）都算挤开区，停 100ms 才挤。
    final String? oldMerge = session.mergeTarget?.id;
    final bool hadPending = session.pendingMergeId != null;
    final bool hadPushReady = session.pushReady;
    final String? oldPushKey = session.pendingPushKey;

    final bool pushZone = !inMergeZone;
    final String pushKey = '${target.col}:${target.row}';
    _updateMergeDwell(under, inMergeZone);
    _updatePushDwell(pushZone, pushKey);

    final bool mergeMode = session.mergeTarget != null;
    // 挤开区里还没停满 100ms 时先不挤。
    final bool holdPush = mergeMode || (pushZone && !session.pushReady);
    final bool wantPreview = !holdPush;

    final bool stateChanged =
        targetChanged ||
        session.mergeTarget?.id != oldMerge ||
        (session.pendingMergeId != null) != hadPending ||
        session.pendingPushKey != oldPushKey ||
        session.pushReady != hadPushReady;
    if (!stateChanged && (session.positions != null) == wantPreview) return;

    session.positions = wantPreview
        ? resolveDrop(
            others: _repo.blocksOf(session.page),
            dragged: session.block,
            target: target,
            columns: m.columns,
          ).positions
        : null;
    _slotTick.value += 1;
  }

  /// 被拖图标中心下的图标（用它在页面上的原始坐标判断）。
  IconBlock? _iconUnderGhostCenter() {
    final _DragSession? session = _drag;
    final GridMetrics? m = _lastMetrics;
    if (session == null || m == null) return null;
    if (session.block is! IconBlock) return null;
    if ((session.block as IconBlock).item.kind == ItemKind.folder) return null;

    final Offset center = session.ghost.center;
    for (final DesktopBlock block in _repo.blocksOf(session.page)) {
      if (block is! IconBlock) continue;
      if (m
          .cellRect(block.cell, block.w, block.h)
          .inflate(4)
          .contains(center)) {
        return block;
      }
    }
    return null;
  }

  /// 被拖图标中心是否落在原图标的**中间 1/3**（文件夹同样三等分）。
  bool _isMergeZone(IconBlock target) {
    final _DragSession? session = _drag;
    final GridMetrics? m = _lastMetrics;
    if (session == null || m == null) return false;

    final Rect cell = m.cellRect(target.cell, target.w, target.h);
    final double tile = (m.cell * 0.76).clamp(46.0, 96.0);
    final double left = cell.left + (m.cell - tile) / 2;
    final double third = tile / 3;
    final double x = session.ghost.center.dx;
    return x >= left + third && x < left + 2 * third;
  }

  /// 普通图标停 500ms 合并；文件夹只停 100ms。
  static const Duration _mergeDelay = Duration(milliseconds: 500);
  static const Duration _folderMergeDelay = Duration(milliseconds: 100);

  /// 停在挤开区（左右 1/3、图标间空隙）多久才真正挤出位置。
  static const Duration _pushDelay = Duration(milliseconds: 100);

  void _updatePushDwell(bool pushZone, String key) {
    final _DragSession? session = _drag;
    if (session == null) return;

    if (!pushZone) {
      session.pushTimer?.cancel();
      session.pushTimer = null;
      session.pendingPushKey = null;
      session.pushReady = false;
      return;
    }

    if (session.pendingPushKey == key) {
      // 同一格：计时中或已就绪，保持现状。
      return;
    }

    session.pendingPushKey = key;
    session.pushReady = false;
    session.pushTimer?.cancel();
    session.pushTimer = Timer(_pushDelay, () {
      if (!identical(_drag, session) || session.dropping) return;
      if (session.pendingPushKey != key) return;
      if (session.mergeTarget != null) return;
      session.pushReady = true;
      _refreshDragTarget();
    });
  }

  void _updateMergeDwell(IconBlock? under, bool inZone) {
    final _DragSession? session = _drag;
    if (session == null) return;

    // 中心点离开原图标中间 1/3（或离开这个图标）→ 立即取消合并，回到挤开。
    if (under == null || !inZone) {
      session.mergeTimer?.cancel();
      session.mergeTimer = null;
      session.pendingMergeId = null;
      session.mergeTarget = null;
      return;
    }

    if (session.mergeTarget?.id == under.id) return; // 已经在合并态，保持
    if (session.pendingMergeId == under.id) return; // 计时中，继续等

    session.mergeTarget = null;
    session.pendingMergeId = under.id;
    _startMergeTimer(session, under);
  }

  void _startMergeTimer(_DragSession session, IconBlock candidate) {
    session.mergeTimer?.cancel();
    final Duration delay = candidate.item.kind == ItemKind.folder
        ? _folderMergeDelay
        : _mergeDelay;
    session.mergeTimer = Timer(delay, () {
      if (!identical(_drag, session) || session.dropping) return;
      if (session.mergeTarget != null) return;
      if (session.pendingMergeId != candidate.id) return;
      session.mergeTarget = candidate;
      session.pendingMergeId = null;
      // 恢复被挤开的图标原位，改成分文件夹预览。
      session.positions = null;
      _slotTick.value += 1;
    });
  }

  void _maybeFlipPage(Offset local) {
    final GridMetrics? m = _lastMetrics;
    if (m == null) return;
    final int dir = local.dx > m.width - 40 ? 1 : (local.dx < 40 ? -1 : 0);
    if (dir == _edgeDirection) return;
    _edgeDirection = dir;
    _edgeTimer?.cancel();
    if (dir == 0) return;
    _edgeTimer = Timer(const Duration(milliseconds: 600), () {
      _edgeDirection = 0;
      final _DragSession? session = _drag;
      if (session == null) return;
      if (DateTime.now().difference(_lastPageFlip) <
          const Duration(milliseconds: 900)) {
        return;
      }
      final int target = (session.page + dir).clamp(0, _repo.pageCount - 1);
      if (target == session.page) return;

      _lastPageFlip = DateTime.now();
      session.mergeTimer?.cancel();
      session.mergeTimer = null;
      session.pushTimer?.cancel();
      session.pushTimer = null;
      setState(() {
        session.page = target;
        session.target = null;
        session.positions = null;
        session.mergeTarget = null;
        session.pendingMergeId = null;
        session.pendingPushKey = null;
        session.pushReady = false;
        _page = target;
      });
      _pager.animateToPage(
        target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      );
      _refreshDragTarget();
    });
  }

  void _cancelEdge() {
    _edgeTimer?.cancel();
    _edgeTimer = null;
    _edgeDirection = 0;
  }

  void _endDrag() {
    final _DragSession? session = _drag;
    if (session == null) return;
    _cancelEdge();
    session.pushTimer?.cancel();
    session.pushTimer = null;

    // 落在原图标中间 1/3 并停满延时 → 合并；否则按挤开落位。
    final IconBlock? target = session.mergeTarget;
    if (target != null && session.block is IconBlock) {
      final bool targetWasFolder = target.item.kind == ItemKind.folder;
      session.mergeTimer?.cancel();
      setState(() => _drag = null);
      final IconBlock? result = _repo.mergeIcons(
        session.block as IconBlock,
        target,
      );
      if (result != null && !targetWasFolder) _renameBlock(result);
      return;
    }

    // 松手：150ms 内把浮起的图标滑到预测格，再落位（压到谁就把谁往后挤）。
    final GridCell cell = session.target ?? session.block.cell;
    session.mergeTimer?.cancel();
    session.dropping = true;
    setState(() {});
    _dropTimer?.cancel();
    _dropTimer = Timer(const Duration(milliseconds: 160), () {
      if (!identical(_drag, session)) return;
      setState(() => _drag = null);
      _commitDrop(session, cell);
    });
  }

  void _commitDrop(_DragSession session, GridCell cell) {
    final GridMetrics? m = _lastMetrics;
    final DropResolution resolved = resolveDrop(
      others: _repo.blocksOf(session.page),
      dragged: session.block,
      target: cell,
      columns: m?.columns ?? _repo.columns,
    );
    _repo.commitDrop(session.page, session.block, resolved.positions);
  }

  // ---------------------------------------------------------------------------
  // 构建
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_booting) {
      return const Scaffold(
        backgroundColor: Color(0xFF05070F),
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xFF05070F),
      body: AnimatedBuilder(
        animation: _repo,
        builder: (BuildContext context, _) {
          return LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final bool isPhone = constraints.maxWidth < 768;
              _isPhone = isPhone;
              _allItems = _repo.allItems;
              final int targetColumns = GridMetrics.columnsFor(
                constraints.maxWidth,
                isPhone: isPhone,
              );
              final int targetRows = GridMetrics(
                width: constraints.maxWidth,
                height: constraints.maxHeight,
                isPhone: isPhone,
                columns: targetColumns,
              ).maxRows;
              // 翻页过程中不重排：手机浏览器地址栏收放会触发高度变化，
              // 此时 applyGrid 可能改页数，把正在滑动的 PageView 卡在中间。
              final bool pageScrolling =
                  _pager.hasClients &&
                  _pager.position.isScrollingNotifier.value;
              // 手指还按在桌面上（可能正准备翻页）时也先不重排。
              final bool interacting = pageScrolling || _drawing || _drag != null;
              // 断点不一致时先同步整理布局（不 notify），这样本帧就用新断点渲染，
              // 不会出现一帧“12 列塞进手机屏”的错乱。
              if (!interacting &&
                  (targetColumns != _repo.columns ||
                      targetRows != _repo.maxRows)) {
                _repo.applyGrid(targetColumns, targetRows, notify: false);
                // 断点迁移会改变落点，也要落库（只读桌面不回写）。
                if (_canEdit) _sync.schedule();
              }
              final GridMetrics metrics = GridMetrics(
                width: constraints.maxWidth,
                height: constraints.maxHeight,
                isPhone: isPhone,
                columns: _repo.columns,
              );
              _lastMetrics = metrics;
              return MouseRegion(
                onHover: (event) => _lastPointer = event.position,
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (PointerDownEvent e) =>
                      _lastPointer = e.position,
                  onPointerMove: _onRootPointerMove,
                  onPointerUp: _onRootPointerUp,
                  onPointerCancel: _onRootPointerUp,
                  child: Stack(
                    children: <Widget>[
                      Positioned.fill(
                        child: WallpaperBackground(
                          index: widget.settings.value.wallpaperIndex,
                          customUrl: widget.settings.value.customWallpaperUrl,
                          fit: widget.settings.value.wallpaperFit,
                          blur: widget.settings.value.wallpaperBlur,
                          light: widget.settings.value.lightMode,
                        ),
                      ),
                      Positioned.fill(
                        child: PageView.builder(
                          key: _viewportKey,
                          controller: _pager,
                          // 桌面端翻页交给页码/边缘拖动，避免和图标拖动抢手势。
                          // 注意不要在滑动过程中切换 physics（手机上下滑时会
                          // 让 ScrollPosition 卡在旧的拖动状态里，表现为整页卡死）。
                          physics: isPhone && _drag == null
                              ? const PageScrollPhysics()
                              : const NeverScrollableScrollPhysics(),
                          // 桌面/平板自己驱动跟手翻页并吸附；关掉 PageView 的
                          // 自动吸附，避免它在拖动中途弹回最近页。
                          pageSnapping: false,
                          onPageChanged: (int index) {
                            setState(() {
                              _page = index;
                              _editingNoteId = null;
                            });
                          },
                          itemCount: _repo.pageCount,
                          itemBuilder: (BuildContext context, int index) {
                            // 手机也用同一套分页网格（4 列），只是不响应拖动。
                            return _buildDesktopPage(index, metrics);
                          },
                        ),
                      ),
                      if (_drag != null) _buildDragLayer(metrics),
                      if (!isPhone)
                        Positioned(
                          top: 24,
                          left: metrics.padding,
                          right: metrics.padding,
                          child: _buildTopBar(leftInset: _iconInset(metrics)),
                        ),
                      if (isPhone)
                        Positioned(
                          top: 12,
                          left: 16,
                          right: 16,
                          child: _buildTopBar(
                            compact: true,
                            leftInset: _iconInset(metrics),
                          ),
                        ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: isPhone ? 18 : 26,
                        child: Center(child: _buildPageIndicator(isPhone)),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }

  /// 图标本体在格子里居中后左边会缩进一点；日期胶囊按这个缩进对齐。
  double _iconInset(GridMetrics m) {
    final double tile = (m.cell * 0.76).clamp(46.0, 96.0);
    // 窗口很窄时格子可能比图标还小，内缩量不能是负数（Padding 不接受负值）。
    return math.max(0, (m.cell - tile) / 2);
  }

  Widget _buildDatePill({required bool compact, double leftInset = 0}) {
    final DateTime now = DateTime.now();
    const List<String> weekdays = <String>[
      '周一',
      '周二',
      '周三',
      '周四',
      '周五',
      '周六',
      '周日',
    ];
    final String label = compact
        ? '${now.month}月${now.day}日'
        : '${now.month} 月 ${now.day} 日 · ${weekdays[now.weekday - 1]}';
    return Padding(
      padding: EdgeInsets.only(left: leftInset),
      child: GlassPill(
        key: const ValueKey<String>('top-date-pill'),
        height: compact ? 34 : 38,
        padding: EdgeInsets.symmetric(horizontal: compact ? 11 : 14),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 6,
              height: 6,
              decoration: const BoxDecoration(
                color: AppColors.accent,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: TextStyle(
                color: AppColors.inkSoft,
                fontSize: compact ? 11 : 12.5,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar({bool compact = false, double leftInset = 0}) {
    // 手机顶栏：日期和搜索框都固定宽度会重叠，改为弹性 Row。
    if (compact) {
      final bool showDate = widget.settings.value.showDatePill;
      final bool showSearch = widget.settings.value.showSearch;
      return Padding(
        padding: EdgeInsets.only(left: leftInset, right: leftInset),
        child: Row(
          children: <Widget>[
            if (showDate) _buildDatePill(compact: true),
            if (showDate && showSearch && !_editMode) const SizedBox(width: 8),
            if (showSearch && !_editMode)
              Expanded(
                child: SearchPill(
                  items: _allItems,
                  onOpen: _openItem,
                  engine: widget.settings.value.searchEngine,
                  width: double.infinity,
                  compact: true,
                  api: _loggedIn ? widget.api : null,
                ),
              ),
            if (!showSearch || _editMode) const Spacer(),
            if (_editMode)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: GlassPill(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  onTap: _exitEditMode,
                  child: const Text(
                    '完成',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            _loggedIn ? _buildUserPill(true) : _buildLoginPill(true),
          ],
        ),
      );
    }

    return Stack(
      alignment: Alignment.center,
      children: <Widget>[
        Row(
          children: <Widget>[
            if (widget.settings.value.showDatePill)
              _buildDatePill(compact: false, leftInset: leftInset),
            const Spacer(),
            if (_editMode)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: GlassPill(
                  height: compact ? 34 : 38,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  onTap: _exitEditMode,
                  child: Text(
                    '完成',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            if (!compact) const SizedBox(width: 10),
            Padding(
              padding: EdgeInsets.only(right: leftInset),
              child: _loggedIn
                  ? _buildUserPill(compact)
                  : _buildLoginPill(compact),
            ),
          ],
        ),
        // 顶栏正中：搜索胶囊（高度与管理员按钮一致）。
        if (widget.settings.value.showSearch)
          Center(
            child: SearchPill(
              items: _allItems,
              onOpen: _openItem,
              engine: widget.settings.value.searchEngine,
              width: compact ? 120 : 300,
              compact: compact,
              api: _loggedIn ? widget.api : null,
            ),
          ),
      ],
    );
  }

  // ---------------------------------------------------------------------------
  // 登录态：右上角入口
  // ---------------------------------------------------------------------------

  /// 未登录：只显示登录图标，点开有「登录 / 关于」。
  Widget _buildLoginPill(bool compact) {
    return GlassPill(
      height: compact ? 34 : 38,
      padding: const EdgeInsets.symmetric(horizontal: 11),
      onTap: () => _showMenu(
        Offset(MediaQuery.sizeOf(context).width - 220, 74),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _menuRow(Icons.person_outline_rounded, '登录', _login),
            _menuDivider(),
            _menuRow(Icons.info_outline_rounded, '关于 Liquid Home', _showAbout),
          ],
        ),
      ),
      child: Icon(
        Icons.person_outline_rounded,
        size: compact ? 15 : 16,
        color: AppColors.inkSoft,
      ),
    );
  }

  /// 已登录：头像 + 昵称；看公共桌面时额外标一个「公共桌面」。
  Widget _buildUserPill(bool compact) {
    // 公共桌面的设置属于全体访客，但身份要显示登录者自己的昵称/头像。
    final AppSettings identity = _ownSettings ?? widget.settings.value;
    return GlassPill(
      height: compact ? 34 : 38,
      padding: EdgeInsets.only(left: 4, right: compact ? 9 : 12),
      onTap: () => _showMenu(
        Offset(MediaQuery.sizeOf(context).width - 280, 74),
        Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            // 当前在公共桌面就只能切回用户桌面，反之亦然。
            if (_viewingPublic)
              _menuRow(Icons.person_outline_rounded, '切换到用户桌面', () {
                _switchDesktop(false);
              })
            else
              _menuRow(Icons.public_rounded, '切换到公共桌面', () {
                _switchDesktop(true);
              }),
            _menuDivider(),
            _menuRow(Icons.settings_outlined, '设置', _openSettings),
            _menuRow(Icons.logout_rounded, '退出登录', _logout),
            _menuRow(Icons.info_outline_rounded, '关于 Liquid Home', _showAbout),
          ],
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _buildAvatar(identity, compact),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: compact ? 96 : 132),
            child: Text(
              identity.nickname,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.inkSoft,
                fontSize: compact ? 11.5 : 12.5,
              ),
            ),
          ),
          if (_viewingPublic) ...<Widget>[
            const SizedBox(width: 6),
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: compact ? 4 : 6,
                vertical: 2,
              ),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: AppColors.accent.withValues(alpha: 0.38),
                ),
              ),
              child: Text(
                '公共桌面',
                style: TextStyle(
                  color: AppColors.accent,
                  fontSize: compact ? 9 : 10,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _avatarLetter(String nickname) {
    final String trimmed = nickname.trim();
    if (trimmed.isEmpty) return 'A';
    return trimmed.characters.first.toUpperCase();
  }

  Widget _buildAvatar(AppSettings s, bool compact) {
    final double size = compact ? 26 : 30;
    final String? img = s.avatarImage;
    if (img != null && img.isNotEmpty) {
      final bytes = decodeDataUrl(img);
      if (bytes != null || !img.startsWith('data:')) {
        return Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.strokeStrong),
          ),
          child: ClipOval(
            child: bytes != null
                ? Image.memory(
                    bytes,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => _letterAvatar(s, compact),
                  )
                : Image.network(
                    img,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => _letterAvatar(s, compact),
                  ),
          ),
        );
      }
    }
    return _letterAvatar(s, compact);
  }

  Widget _letterAvatar(AppSettings s, bool compact) {
    return Container(
      width: compact ? 26 : 30,
      height: compact ? 26 : 30,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: avatarGradients[s.avatarIndex % avatarGradients.length],
        ),
        border: Border.all(color: AppColors.strokeStrong),
      ),
      child: Center(
        child: Text(
          _avatarLetter(s.nickname),
          style: TextStyle(
            color: Colors.white,
            fontSize: compact ? 12 : 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }

  Future<void> _login() async {
    await showLoginDialog(context, widget.api);
    if (!widget.api.loggedIn) return;
    await _sync.flushNow();
    widget.api.scope = 'user';
    if (!mounted) return;
    setState(() {});
    await widget.settings.load();
    await _reloadRemote();
    if (mounted) _toast('已登录');
  }

  Future<void> _logout() async {
    await _sync.flushNow();
    await widget.api.logout();
    if (!mounted) return;
    setState(() {
      _ownSettings = null;
    });
    await widget.settings.load();
    await _reloadRemote();
    if (mounted) _toast('已退出登录');
  }

  /// 登录状态下切换公共 / 用户桌面，并重新拉取对应作用域的数据。
  Future<void> _switchDesktop(bool public) async {
    if (!_loggedIn) return;
    await _sync.flushNow();
    widget.api.scope = public ? 'public' : 'user';
    if (!mounted) return;
    setState(() {});
    await widget.settings.load();
    await _reloadRemote();
    if (mounted) _toast(public ? '已切换到公共桌面' : '已切换到用户桌面');
  }

  void _showAbout() {
    showGlassDialog<void>(
      context: context,
      builder: (BuildContext context) => GlassPanel(
        radius: 30,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const GlassDialogHeader(
              title: 'Liquid Home',
              subtitle: 'Web 桌面 · 玻璃风格原型',
            ),
            const SizedBox(height: 16),
            Text(
              '已接入 FastAPI + SQLite：登录后桌面布局、图标、便签与设置都会保存到服务端，'
              '刷新页面数据不丢。',
              style: TextStyle(
                color: AppColors.inkSoft,
                fontSize: 13,
                height: 1.6,
              ),
            ),
            const SizedBox(height: 18),
            Align(
              alignment: Alignment.centerRight,
              child: GlassPill(
                onTap: () => Navigator.of(context).pop(),
                child: Text(
                  '知道了',
                  style: TextStyle(color: AppColors.ink, fontSize: 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 桌面：顺序驱动的流式网格（块不存坐标，位置由布局算）
  // ---------------------------------------------------------------------------

  Widget _buildDesktopPage(int index, GridMetrics m) {
    final List<DesktopBlock> blocks = _repo.blocksOf(index);
    final List<DesktopNote> notes = _repo.notesOf(index);
    final _DragSession? drag = _drag?.page == index ? _drag : null;
    final double scale = (m.cell / 136).clamp(0.62, 1.9);
    final List<DesktopItem> allItems = _allItems;

    return KeyedSubtree(
      key: ValueKey<String>('page-$index'),
      child: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          Positioned.fill(
            child: _EmptyArea(
              onTap: () {
                if (_editMode) {
                  _exitEditMode();
                  return;
                }
                if (_editingNoteId != null) {
                  setState(() => _editingNoteId = null);
                }
              },
              onDoubleTap: (Offset local) => _createNoteFromRect(
                Rect.fromLTWH(local.dx, local.dy, 280, 180),
              ),
              onSecondaryTap: _showDesktopMenu,
              onLongPress: (Offset global) => _enterEditMode(),
              onDragStart: (Offset global) {
                _pageDragStartPixels = _pager.position.pixels;
                _pageDragStartPage = _pager.page?.round() ?? _page;
                _pageDragging = false;
                _modeDecided = false;
                _pageMode = false;
                _drawGlobalStart = global;
                _drawing = true;
                _drawStart = _toLocal(global);
                _drawCurrent = _drawStart;
                _draftNotifier.value = null;
              },
              onDragUpdate: (Offset global) {
                final Offset? a = _drawStart;
                if (a == null) return;
                // 位移用视口全局坐标算，页面跟着移动时不会把位移抵消掉。
                final double dx = global.dx - _drawGlobalStart.dx;
                final Offset local = _toLocal(global);
                final double dy = local.dy - a.dy;
                if (_pageDragging) {
                  final ScrollPosition pos = _pager.position;
                  pos.jumpTo(
                    (_pageDragStartPixels - dx).clamp(
                      pos.minScrollExtent,
                      pos.maxScrollExtent,
                    ),
                  );
                  return;
                }
                // 手机交给 PageView 原生物理。
                if (_isPhone) return;
                // 只在起始阶段判一次方向：横向主导 → 翻页，否则一直是框选。
                if (!_modeDecided) {
                  if (Offset(dx, dy).distance < 10) return;
                  _modeDecided = true;
                  _pageMode = dx.abs() > 12 && dx.abs() > dy.abs() * 1.1;
                }
                if (!_pageMode) {
                  // 起步判成框选后，若后面明显横滑，仍可升级为翻页。
                  if (dx.abs() < 60 || dx.abs() <= dy.abs() * 4) {
                    _drawCurrent = local;
                    _updateDraft();
                    return;
                  }
                  _pageMode = true;
                }
                if (!_pageDragging) {
                  _pageDragging = true;
                  _drawing = false;
                  _draftNotifier.value = null;
                }
                final ScrollPosition pos = _pager.position;
                pos.jumpTo(
                  (_pageDragStartPixels - dx).clamp(
                    pos.minScrollExtent,
                    pos.maxScrollExtent,
                  ),
                );
              },
              onDragEnd: () {
                final Offset? a = _drawStart;
                final Offset? end = _drawCurrent;
                final bool wasPageDrag = _pageDragging;
                final double viewport = _pager.position.viewportDimension;
                final double progress = viewport <= 0
                    ? 0
                    : (_pager.position.pixels - _pageDragStartPixels) /
                          viewport;
                _drawing = false;
                _drawStart = null;
                _drawCurrent = null;
                _pageDragging = false;
                _modeDecided = false;
                _pageMode = false;
                _draftNotifier.value = null;
                if (wasPageDrag) {
                  // 松手时新桌面露出超过 1/4 就切换。
                  int target = _pageDragStartPage;
                  if (progress > 0.25) {
                    target += 1;
                  } else if (progress < -0.25) {
                    target -= 1;
                  }
                  _pager.animateToPage(
                    target.clamp(0, _repo.pageCount - 1),
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic,
                  );
                  return;
                }
                if (a == null || end == null) return;
                final Offset delta = end - a;
                // 手机横滑（原生翻页）不建便签。
                if (_isPhone && delta.dx.abs() > delta.dy.abs() * 1.8) return;
                final Rect rect = Rect.fromPoints(a, end);
                // 阈值与蓝框预览保持一致：看到蓝框就一定能建出便签。
                if (rect.width < 48 || rect.height < 48) return;
                _createNoteFromRect(rect);
              },
              onDragCancel: () {
                final bool wasPageDrag = _pageDragging;
                final int start = _pageDragStartPage;
                _drawing = false;
                _drawStart = null;
                _drawCurrent = null;
                _pageDragging = false;
                _modeDecided = false;
                _pageMode = false;
                _draftNotifier.value = null;
                if (wasPageDrag) {
                  _pager.animateToPage(
                    start.clamp(0, _repo.pageCount - 1),
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                  );
                }
              },
            ),
          ),
          // 便签预览用 ValueListenable 画，避免拖动过程中重建整页。
          Positioned.fill(
            child: IgnorePointer(
              child: ValueListenableBuilder<Rect?>(
                valueListenable: _draftNotifier,
                builder: (BuildContext context, Rect? rect, Widget? _) {
                  if (rect == null) return const SizedBox.shrink();
                  return Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: EdgeInsets.only(left: rect.left, top: rect.top),
                      child: SizedBox(
                        width: rect.width,
                        height: rect.height,
                        child: Container(
                          key: const ValueKey<String>('note-draft'),
                          decoration: BoxDecoration(
                            color: AppColors.accent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: AppColors.accent.withValues(alpha: 0.7),
                              width: 1.4,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          // 自由摆放：块就在自己的坐标上；拖动时按预览位置实时挤开。
          if (drag == null)
            ..._blockLayer(blocks, m, scale, allItems, null, null)
          else
            Positioned.fill(
              child: ValueListenableBuilder<int>(
                valueListenable: _slotTick,
                builder: (BuildContext context, int _, Widget? _) {
                  final _DragSession? session = _drag;
                  return Stack(
                    clipBehavior: Clip.none,
                    children: _blockLayer(
                      blocks,
                      m,
                      scale,
                      allItems,
                      session?.positions,
                      // 合并预览期间隐藏原图标，只显示文件夹图标。
                      session?.mergeTarget?.id,
                    ),
                  );
                },
              ),
            ),
          // 便签放在块之上：手机上 4 列网格会铺满整屏，若在块下面，
          // 便签的拖动/缩放会被压在下面的图标抢走指针。
          Positioned.fill(
            child: StickyNotesLayer(
              notes: notes,
              editingId: _editingNoteId,
              onStartEdit: (DesktopNote note) {
                if (note.locked) return;
                if (!_canEdit) return;
                _repo.bringToFront(note);
                setState(() => _editingNoteId = note.id);
              },
              onEndEdit: (DesktopNote note) {
                if (_editingNoteId == note.id) {
                  setState(() => _editingNoteId = null);
                }
              },
              onChanged: (DesktopNote note) {
                if (_canEdit) _repo.updateNote(note);
              },
              onContextMenu: _showNoteMenu,
              onDelete: (DesktopNote note) {
                if (_canEdit) _repo.deleteNote(note);
              },
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _blockLayer(
    List<DesktopBlock> blocks,
    GridMetrics m,
    double scale,
    List<DesktopItem> allItems,
    Map<String, GridCell>? positions,
    String? hiddenId,
  ) {
    return <Widget>[
      for (final DesktopBlock block in blocks)
        if (block.id != hiddenId)
          _buildBlock(
            block,
            positions?[block.id] ?? block.cell,
            m,
            scale,
            allItems: allItems,
          ),
    ];
  }

  /// 拖动层：ghost 跟着指针走（放大 1.05 + 阴影），落点用占位框标出来。
  ///
  /// 松手时 ghost 才滑到预测格（150ms），平时不吸附，手感更跟手。
  Widget _buildDragLayer(GridMetrics m) {
    final _DragSession? active = _drag;
    if (active == null) return const SizedBox.shrink();
    // ghost 内容整次拖动都不变：缓存成 child，指针移动时只重排位置；
    // 套一层 RepaintBoundary，移动时只挪图层，不重绘整页。
    final Widget ghostChild = RepaintBoundary(
      child: _buildDragGhost(active.block, m),
    );
    return AnimatedBuilder(
      animation: _dragListenable,
      child: ghostChild,
      builder: (BuildContext context, Widget? child) {
        final _DragSession? session = _drag;
        final GridCell? target = session?.target;
        if (session == null) return const SizedBox.shrink();
        final IconBlock? candidate = session.mergeTarget;
        final bool merging = candidate != null;
        final Rect ghost = session.ghost;
        final Rect snap = target == null
            ? ghost
            : m.cellRect(target, session.block.w, session.block.h);
        // ghost 始终跟着指针，合并时只是缩小（不再吸附到文件夹格）。
        final Rect rect = session.dropping ? snap : ghost;
        return Positioned.fill(
          child: IgnorePointer(
            child: Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                if (target != null && !merging)
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    left: m.xOf(target.col),
                    top: m.yOf(target.row),
                    width: m.spanW(session.block.w),
                    height: m.spanH(session.block.h),
                    child: const RepaintBoundary(
                      child: _DropPlaceholder(
                        key: ValueKey<String>('drop-placeholder'),
                      ),
                    ),
                  ),
                if (merging)
                  // 原图标先换成文件夹图标（只含原有内容），拖着的图标随后缩进去。
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    left: m.xOf(candidate.x),
                    top: m.yOf(candidate.y),
                    width: m.spanW(candidate.w),
                    height: m.spanH(candidate.h),
                    child: RepaintBoundary(
                      key: const ValueKey<String>('merge-folder-preview'),
                      child: _buildMergePreview(candidate, m),
                    ),
                  ),
                AnimatedPositioned(
                  duration: session.dropping
                      ? const Duration(milliseconds: 150)
                      : Duration.zero,
                  curve: Curves.easeOutCubic,
                  left: rect.left,
                  top: rect.top,
                  width: rect.width,
                  height: rect.height,
                  child: AnimatedScale(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    scale: merging ? 0.36 : 1,
                    child: child ?? const SizedBox.shrink(),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 合并预览：和桌面上的文件夹图标同一套样式（3×3 缩略图拼贴）。
  ///
  /// 只放原有内容，被拖的图标由上方缩小后的 ghost 表示，形成"放进去"的过程。
  Widget _buildMergePreview(IconBlock target, GridMetrics m) {
    final bool intoFolder = target.item.kind == ItemKind.folder;
    final DesktopItem preview = DesktopItem(
      id: 'merge-preview',
      name: intoFolder ? target.item.name : '',
      kind: ItemKind.folder,
      color: 0xFF64D2FF,
      children: intoFolder
          ? <DesktopItem>[...target.item.children]
          : <DesktopItem>[target.item],
    );
    return IconBlockView(
      block: IconBlock(
        id: 'merge-preview-block',
        page: target.page,
        x: target.x,
        y: target.y,
        item: preview,
      ),
      tileSize: (m.cell * 0.76).clamp(46.0, 96.0),
      onOpen: (_) {},
    );
  }

  Widget _buildDragGhost(DesktopBlock block, GridMetrics m) {
    final Widget body = block is IconBlock
        ? IconBlockView(
            block: block,
            tileSize: (m.cell * 0.76).clamp(46.0, 96.0),
            onOpen: (_) {},
          )
        : WidgetCardView(
            block: block as WidgetBlock,
            scale: (m.cell / 136).clamp(0.62, 1.9),
            allItems: _allItems,
            onOpen: (_) {},
          );
    return Transform.scale(
      scale: 1.05,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(26),
          // 浅色模式下不要深色重影（会显脏），保留一圈很淡的白色高光。
          boxShadow: AppColors.isLight
              ? <BoxShadow>[
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.65),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : <BoxShadow>[
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.42),
                    blurRadius: 30,
                    offset: const Offset(0, 16),
                  ),
                ],
        ),
        // 拖动中的卡片用实色底，跳过 BackdropFilter：
        // 跟着指针每帧重新做一次大面积模糊会直接掉帧。
        child: Opacity(
          opacity: 0.97,
          child: GlassSurface(solid: true, child: body),
        ),
      ),
    );
  }

  Widget _buildBlock(
    DesktopBlock block,
    GridCell cell,
    GridMetrics m,
    double scale, {
    required List<DesktopItem> allItems,
  }) {
    Widget content = Listener(
      behavior: HitTestBehavior.deferToChild,
      onPointerDown: (PointerDownEvent e) => _onBlockPointerDown(block, e),
      child: GestureDetector(
        behavior: HitTestBehavior.deferToChild,
        onSecondaryTapDown: (TapDownDetails d) =>
            _showBlockMenu(block, d.globalPosition),
        onLongPressStart: (LongPressStartDetails d) =>
            _handleBlockLongPress(block, d.globalPosition),
        child: KeyedSubtree(
          key: ValueKey<String>(block.id),
          child: block is IconBlock
              ? IconBlockView(
                  block: block,
                  tileSize: (m.cell * 0.76).clamp(46.0, 96.0),
                  onOpen: _openItem,
                  onMenu: () => _handleBlockLongPress(block),
                )
              : RepaintBoundary(
                  // 卡片每秒会自更新（时钟），单独成层避免整页重绘。
                  child: WidgetCardView(
                    block: block as WidgetBlock,
                    scale: scale,
                    allItems: allItems,
                    onOpen: _openItem,
                  ),
                ),
        ),
      ),
    );

    // 编辑态：抖动 + 左上角删除角标（iOS 主屏逻辑）。
    if (_editMode && block is IconBlock) {
      final double tile = (m.cell * 0.76).clamp(46.0, 96.0);
      final double inset = (m.cell - tile) / 2 - 9;
      content = Jiggle(
        active: true,
        phase: (block.id.hashCode % 100) / 100 * math.pi * 2,
        child: Stack(
          clipBehavior: Clip.none,
          children: <Widget>[
            content,
            Positioned(
              left: inset,
              top: inset,
              child: Pressable(
                onTap: () => _deleteIcon(block),
                child: Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(
                    color: const Color(0xFF3A3A44),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.45),
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.35),
                        blurRadius: 6,
                      ),
                    ],
                  ),
                  child: Icon(
                    Icons.remove_rounded,
                    size: 12,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // 其余块跟着占位一起重排，220ms easeOutCubic。
    return AnimatedPositioned(
      key: ValueKey<String>('slot-${block.id}'),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      left: m.xOf(cell.col),
      top: m.yOf(cell.row),
      width: m.spanW(block.w),
      height: m.spanH(block.h),
      child: content,
    );
  }

  // ---------------------------------------------------------------------------
  // 页码指示
  // ---------------------------------------------------------------------------

  Widget _buildPageIndicator(bool isPhone) {
    if (_repo.pageCount <= 1) {
      return _AddPageButton(onTap: _addPage, size: isPhone ? 38 : 42);
    }
    return GlassPill(
      height: isPhone ? 34 : 38,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (int i = 0; i < _repo.pageCount; i++)
            Pressable(
              onTap: () => _pager.animateToPage(
                i,
                duration: const Duration(milliseconds: 380),
                curve: Curves.easeOutCubic,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  width: i == _page ? 9 : 6.5,
                  height: i == _page ? 9 : 6.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.ink.withValues(
                      alpha: i == _page ? 0.95 : 0.40,
                    ),
                    boxShadow: i == _page
                        ? <BoxShadow>[
                            BoxShadow(
                              color: AppColors.ink.withValues(alpha: 0.35),
                              blurRadius: 8,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            ),
          const SizedBox(width: 6),
          Pressable(
            onTap: _addPage,
            child: Icon(Icons.add_rounded, size: 15, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }
}

class _Check extends StatelessWidget {
  const _Check();

  @override
  Widget build(BuildContext context) {
    return const Icon(Icons.check_rounded, size: 14, color: AppColors.accent);
  }
}

class _AddPageButton extends StatelessWidget {
  const _AddPageButton({required this.onTap, required this.size});

  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.12),
          border: Border.all(color: AppColors.strokeStrong),
        ),
        child: Icon(Icons.add_rounded, color: AppColors.inkSoft, size: 20),
      ),
    );
  }
}

/// 桌面空白区域：处理双击新建、框选新建、右键菜单。
class _EmptyArea extends StatelessWidget {
  const _EmptyArea({
    required this.onTap,
    required this.onDoubleTap,
    required this.onSecondaryTap,
    required this.onLongPress,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.onDragCancel,
  });

  final VoidCallback onTap;
  final void Function(Offset local) onDoubleTap;
  final void Function(Offset global) onSecondaryTap;
  final void Function(Offset global) onLongPress;
  final void Function(Offset local) onDragStart;
  final void Function(Offset local) onDragUpdate;
  final VoidCallback onDragEnd;
  final VoidCallback onDragCancel;

  @override
  Widget build(BuildContext context) {
    // 框选/翻页用原始指针事件驱动：不会被长按等手势抢走，
    // 按住多久都不会丢拖动状态。
    return MouseRegion(
      cursor: SystemMouseCursors.basic,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (PointerDownEvent e) {
          if (e.kind != PointerDeviceKind.touch &&
              (e.buttons & kPrimaryMouseButton) == 0) {
            return;
          }
          onDragStart(e.position);
        },
        onPointerMove: (PointerMoveEvent e) => onDragUpdate(e.position),
        onPointerUp: (_) => onDragEnd(),
        onPointerCancel: (_) => onDragCancel(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onDoubleTapDown: (TapDownDetails d) => onDoubleTap(d.localPosition),
          onDoubleTap: () {},
          onSecondaryTapDown: (TapDownDetails d) =>
              onSecondaryTap(d.globalPosition),
          onLongPressStart: (LongPressStartDetails d) =>
              onLongPress(d.globalPosition),
          // 无 child 的 GestureDetector 尺寸是 0，必须撑满才能接到空白区手势。
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.initial});

  final String initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: 28,
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '重命名',
            style: TextStyle(
              color: AppColors.ink,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.stroke),
            ),
            child: TextField(
              controller: _controller,
              autofocus: true,
              style: TextStyle(color: AppColors.ink, fontSize: 14),
              cursorColor: AppColors.accent,
              onSubmitted: (String value) => Navigator.of(context).pop(value),
              decoration: const InputDecoration(
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              Pressable(
                onTap: () => Navigator.of(context).pop(),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  child: Text(
                    '取消',
                    style: TextStyle(color: AppColors.inkFaint, fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Pressable(
                onTap: () => Navigator.of(context).pop(_controller.text),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '确定',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 松手后会落的那一格：半透明底 + 描边。
class _DropPlaceholder extends StatelessWidget {
  const _DropPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(26),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.30),
          width: 1.3,
        ),
      ),
    );
  }
}

/// 卡片允许的规格：时间/天气只有 1×1、2×1；日历多一个 2×2。
List<(int w, int h, IconData icon, String label)> _allowedCardSizes(
  DesktopBlock block,
) {
  final bool calendar =
      block is WidgetBlock && block.type == WidgetType.calendar;
  return <(int, int, IconData, String)>[
    (1, 1, Icons.crop_square_rounded, '1 × 1'),
    (2, 1, Icons.crop_landscape_rounded, '2 × 1'),
    if (calendar) (2, 2, Icons.aspect_ratio_rounded, '2 × 2'),
  ];
}

/// 一次拖放的过程状态。
///
/// 块被 [detach] 后就不在页面里了；指针只更新 [target]（块左上角所在格），
/// 松手时直接落在该格，压到谁就由 `resolveDrop` 把谁往后挤。
class _DragSession {
  _DragSession({
    required this.block,
    required this.page,
    required this.pointer,
    required this.grab,
    required this.size,
  });

  final DesktopBlock block;

  /// 指针当前所在的页（跨页拖动后会变）。
  int page;

  /// 指针位置，相对桌面视口。
  Offset pointer;

  /// 拎起时指针在块矩形内的偏移，保证块贴着指针而不是跳到角落。
  final Offset grab;

  final Size size;

  /// 当前落点（块左上角所在格）。
  GridCell? target;

  /// 实时推挤预览：其它块被挤到哪。合并态为 null（恢复原位、不推）。
  Map<String, GridCell>? positions;

  /// 合并目标（中心落在中间 1/3 并停满延时）。
  IconBlock? mergeTarget;

  /// 正在计时、尚未确认的图标 id。
  String? pendingMergeId;

  Timer? mergeTimer;

  /// 挤开判定：停在挤开区（左右 1/3、图标间空隙）满 100ms 后 [pushReady] 变 true。
  String? pendingPushKey;
  bool pushReady = false;
  Timer? pushTimer;

  /// 松手后正在滑向落点格（这段时间忽略新的指针输入）。
  bool dropping = false;

  Rect get ghost => Rect.fromLTWH(
    pointer.dx - grab.dx,
    pointer.dy - grab.dy,
    size.width,
    size.height,
  );
}

/// 左上角提示气泡：深色玻璃、左侧强调圆点、淡入上滑。
/// iOS 通知栏样式：从顶部中间滑出，3 秒自动收起，点击立即收起。
class _ToastBubble extends StatefulWidget {
  const _ToastBubble({required this.text, required this.onClosed});

  final String text;
  final VoidCallback onClosed;

  @override
  State<_ToastBubble> createState() => _ToastBubbleState();
}

class _ToastBubbleState extends State<_ToastBubble>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 340),
    reverseDuration: const Duration(milliseconds: 220),
  );
  late final Animation<Offset> _slide =
      Tween<Offset>(begin: const Offset(0, -1.6), end: Offset.zero).animate(
        CurvedAnimation(
          parent: _controller,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
      );
  Timer? _timer;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _timer = Timer(const Duration(seconds: 3), _dismiss);
  }

  Future<void> _dismiss() async {
    if (_closing) return;
    _closing = true;
    _timer?.cancel();
    await _controller.reverse();
    if (mounted) widget.onClosed();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SlideTransition(
      position: _slide,
      child: FadeTransition(
        opacity: _controller,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _dismiss,
          child: Container(
            key: const ValueKey<String>('toast-card'),
            padding: const EdgeInsets.fromLTRB(12, 10, 14, 11),
            decoration: BoxDecoration(
              color: const Color(0xF2181C26),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.38),
                  blurRadius: 26,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(11),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[Color(0xFF7DD3FC), Color(0xFF6366F1)],
                    ),
                  ),
                  child: Icon(
                    Icons.notifications_rounded,
                    size: 19,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 10),
                Flexible(
                  // 宽度按内容自适应，超过上限才换行；最多三行。
                  child: Text(
                    widget.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Color(0xFFF2F5FB),
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
