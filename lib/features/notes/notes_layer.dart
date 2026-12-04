import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/glass.dart';
import '../../data/models.dart';

/// 便签层：位于壁纸与图标/卡片之上（手机 4 列网格会铺满整屏，
/// 放在图标下面会让便签的拖动/缩放收不到指针）。
class StickyNotesLayer extends StatelessWidget {
  const StickyNotesLayer({
    super.key,
    required this.notes,
    required this.editingId,
    required this.onStartEdit,
    required this.onEndEdit,
    required this.onChanged,
    required this.onContextMenu,
    required this.onDelete,
  });

  final List<DesktopNote> notes;
  final String? editingId;
  final ValueChanged<DesktopNote> onStartEdit;
  final ValueChanged<DesktopNote> onEndEdit;
  final ValueChanged<DesktopNote> onChanged;
  final void Function(DesktopNote note, Offset globalPosition) onContextMenu;
  final ValueChanged<DesktopNote> onDelete;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final Size size = Size(constraints.maxWidth, constraints.maxHeight);
        return Stack(
          clipBehavior: Clip.none,
          children: notes.map((DesktopNote note) {
            // 便签按模型尺寸摆放，但可见面积有最小值（120×80）：
            // 摆放框必须至少和可见面积一样大，否则右下角缩放把手会落在
            // 父级 bounds 之外而收不到指针事件（手机上尤其明显）。
            final double width = math.max(
              120,
              note.w * size.width,
            );
            final double height = math.max(80, note.h * size.height);
            return Positioned(
              key: ValueKey<String>('note-${note.id}'),
              left: note.x * size.width,
              top: note.y * size.height,
              width: width,
              height: height,
              child: _StickyNote(
                key: ValueKey<String>(note.id),
                note: note,
                editing: editingId == note.id,
                onStartEdit: () => onStartEdit(note),
                onEndEdit: () => onEndEdit(note),
                onChanged: () => onChanged(note),
                onContextMenu: (Offset p) => onContextMenu(note, p),
                onDelete: () => onDelete(note),
                bounds: size,
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _StickyNote extends StatefulWidget {
  const _StickyNote({
    super.key,
    required this.note,
    required this.editing,
    required this.onStartEdit,
    required this.onEndEdit,
    required this.onChanged,
    required this.onContextMenu,
    required this.onDelete,
    required this.bounds,
  });

  final DesktopNote note;
  final bool editing;
  final VoidCallback onStartEdit;
  final VoidCallback onEndEdit;
  final VoidCallback onChanged;
  final ValueChanged<Offset> onContextMenu;
  final VoidCallback onDelete;
  final Size bounds;

  @override
  State<_StickyNote> createState() => _StickyNoteState();
}

class _StickyNoteState extends State<_StickyNote> {
  late final TextEditingController _titleController = TextEditingController(
    text: widget.note.title,
  );
  late final TextEditingController _contentController = TextEditingController(
    text: widget.note.text,
  );
  late final FocusNode _titleFocus = FocusNode();
  late final FocusNode _contentFocus = FocusNode();
  Offset _drag = Offset.zero;
  Size _resize = Size.zero;
  bool _dragging = false;
  bool _resizing = false;

  @override
  void initState() {
    super.initState();
    _titleFocus.addListener(_onFocusChange);
    _contentFocus.addListener(_onFocusChange);
    if (widget.editing) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _contentFocus.requestFocus();
      });
    }
  }

  void _onFocusChange() {
    if (_titleFocus.hasFocus || _contentFocus.hasFocus) return;
    widget.note.title = _titleController.text;
    widget.note.text = _contentController.text;
    widget.onEndEdit();
  }

  @override
  void didUpdateWidget(covariant _StickyNote oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.editing && !_titleFocus.hasFocus && !_contentFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.editing) _contentFocus.requestFocus();
      });
    }
    if (!widget.editing && !_titleFocus.hasFocus) {
      if (widget.note.title != _titleController.text) {
        _titleController.text = widget.note.title;
      }
      if (widget.note.text != _contentController.text) {
        _contentController.text = widget.note.text;
      }
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _contentController.dispose();
    _titleFocus.dispose();
    _contentFocus.dispose();
    super.dispose();
  }

  bool get _dark => widget.note.colorIndex % 8 == 7;
  Color get _textColor => _dark ? AppColors.ink : const Color(0xFF23262F);

  void _commitMove(DragEndDetails _) {
    if (!_dragging) return;
    _dragging = false;
    final Size bounds = widget.bounds;
    widget.note.x = (widget.note.x + _drag.dx / bounds.width).clamp(
      -0.02,
      0.98,
    );
    widget.note.y = (widget.note.y + _drag.dy / bounds.height).clamp(
      -0.02,
      0.98,
    );
    _drag = Offset.zero;
    widget.onChanged();
  }

  void _commitResize() {
    if (!_resizing) return;
    _resizing = false;
    final Size bounds = widget.bounds;
    // 可见面积有 120×80 的下限，模型可能比它小；按可见尺寸累加才跟手。
    final double baseW = math.max(120, widget.note.w * bounds.width);
    final double baseH = math.max(80, widget.note.h * bounds.height);
    widget.note.w = ((baseW + _resize.width) / bounds.width).clamp(
      120 / bounds.width,
      0.9,
    );
    widget.note.h = ((baseH + _resize.height) / bounds.height).clamp(
      80 / bounds.height,
      0.9,
    );
    _resize = Size.zero;
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final double radius = 20;
    final Widget surface = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
      decoration: BoxDecoration(
        color: widget.note.tint,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.shadowSoft,
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: widget.editing
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      TextField(
                        controller: _titleController,
                        focusNode: _titleFocus,
                        maxLines: 1,
                        textInputAction: TextInputAction.next,
                        onSubmitted: (_) => _contentFocus.requestFocus(),
                        cursorColor: _dark
                            ? Colors.white
                            : const Color(0xFF3B3F4A),
                        style: TextStyle(
                          color: _textColor,
                          fontSize: widget.note.fontSize + 1,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: EdgeInsets.zero,
                          hintText: '标题',
                          hintStyle: TextStyle(
                            color: Color(0x6623262F),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        onChanged: (String value) {
                          widget.note.title = value;
                        },
                      ),
                      const SizedBox(height: 4),
                      Expanded(
                        child: TextField(
                          controller: _contentController,
                          focusNode: _contentFocus,
                          maxLines: null,
                          expands: true,
                          textAlignVertical: TextAlignVertical.top,
                          cursorColor: _dark
                              ? Colors.white
                              : const Color(0xFF3B3F4A),
                          style: TextStyle(
                            color: _textColor,
                            fontSize: widget.note.fontSize,
                            height: 1.45,
                          ),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                            hintText: '写点什么…',
                            hintStyle: TextStyle(color: Color(0x6623262F)),
                          ),
                          onChanged: (String value) {
                            widget.note.text = value;
                          },
                        ),
                      ),
                    ],
                  )
                : GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.note.locked ? null : widget.onStartEdit,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        if (widget.note.title.isNotEmpty) ...<Widget>[
                          Text(
                            widget.note.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _textColor,
                              fontSize: widget.note.fontSize + 1,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                          ),
                          const SizedBox(height: 3),
                        ],
                        if (widget.note.text.isNotEmpty)
                          Expanded(
                            child: Text(
                              widget.note.text,
                              overflow: TextOverflow.clip,
                              style: TextStyle(
                                color: _textColor,
                                fontSize: widget.note.fontSize,
                                height: 1.45,
                              ),
                            ),
                          )
                        else if (widget.note.title.isEmpty)
                          Text(
                            '点这里写标题和内容…',
                            style: TextStyle(
                              color: _textColor.withValues(alpha: 0.45),
                              fontSize: widget.note.fontSize,
                              height: 1.45,
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
          if (widget.note.locked)
            Positioned(
              right: 0,
              top: 0,
              child: Icon(
                Icons.lock_rounded,
                size: 12,
                color: _textColor.withValues(alpha: 0.35),
              ),
            ),
        ],
      ),
    );

    final Widget content = ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: surface,
    );

    final double baseW = math.max(120, widget.note.w * widget.bounds.width);
    final double baseH = math.max(80, widget.note.h * widget.bounds.height);
    final double visW = math.max(120, baseW + _resize.width);
    final double visH = math.max(80, baseH + _resize.height);

    return Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onSecondaryTapDown: (TapDownDetails d) =>
                widget.onContextMenu(d.globalPosition),
            onLongPressStart: (LongPressStartDetails d) =>
                widget.onContextMenu(d.globalPosition),
            onPanStart: widget.editing || widget.note.locked
                ? null
                : (_) {
                    setState(() => _dragging = true);
                  },
            onPanUpdate: widget.editing || widget.note.locked
                ? null
                : (DragUpdateDetails d) {
                    setState(() => _drag += d.delta);
                  },
            onPanEnd: widget.editing || widget.note.locked ? null : _commitMove,
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: 0,
              maxWidth: double.infinity,
              minHeight: 0,
              maxHeight: double.infinity,
              child: SizedBox(
                width: visW,
                height: visH,
                child: _drag == Offset.zero
                    ? content
                    : Transform.translate(offset: _drag, child: content),
              ),
            ),
          ),
        ),
        // 缩放把手：完全透明，只保留右下角 28×28 的拖动热区。
        if (!widget.note.locked && !widget.editing)
          Positioned(
            left: visW - 28,
            top: visH - 28,
            child: MouseRegion(
              cursor: SystemMouseCursors.resizeDownRight,
              // 用 RawGestureDetector + Listener 抢在 PageView 之前拿到指针：
              // 手机上横向拖动时，普通 GestureDetector 会把缩放让给翻页。
              child: RawGestureDetector(
                gestures: <Type, GestureRecognizerFactory>{
                  EagerGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                        () => EagerGestureRecognizer(),
                        (EagerGestureRecognizer instance) {},
                      ),
                },
                child: Listener(
                  key: ValueKey<String>('note-resize-${widget.note.id}'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) => setState(() => _resizing = true),
                  onPointerMove: (PointerMoveEvent event) {
                    setState(() => _resize += event.delta);
                  },
                  onPointerUp: (_) => _commitResize(),
                  onPointerCancel: (_) => _commitResize(),
                  child: const SizedBox(width: 28, height: 28),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
