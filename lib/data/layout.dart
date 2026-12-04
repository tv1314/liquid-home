import 'models.dart';

/// 两个矩形（格点 + 尺寸）是否重叠。
bool rectsOverlap(
  int ax,
  int ay,
  int aw,
  int ah,
  int bx,
  int by,
  int bw,
  int bh,
) {
  return ax < bx + bw && ax + aw > bx && ay < by + bh && ay + ah > by;
}

/// 在行优先顺序上往后挪一格（列 +1，行尾换行）。
GridCell advanceCell(
  GridCell cell,
  int w, {
  int columns = GridMetrics.defaultColumns,
}) {
  if (cell.col + 1 + w <= columns) return GridCell(cell.col + 1, cell.row);
  return GridCell(0, cell.row + 1);
}

/// 拖放结果：被拖块的落点，以及这一页所有块（含被挤开的）的新坐标。
typedef DropResolution = ({GridCell target, Map<String, GridCell> positions});

/// 把 [dragged] 放到 [target]：
///
/// - 目标位置没被占：原地放下，允许四周留空（自由摆放）；
/// - 压到了别的图标：被压住的图标沿当前行往后挤一格；同一行挤不下（到行尾
///   或撞到卡片）就跳到最近的空位，不推卡片、也不把整排图标推到下一行。
DropResolution resolveDrop({
  required List<DesktopBlock> others,
  required DesktopBlock dragged,
  required GridCell target,
  int columns = GridMetrics.defaultColumns,
}) {
  final Map<String, GridCell> positions = <String, GridCell>{
    for (final DesktopBlock block in others)
      block.id: GridCell(block.x, block.y),
  };
  positions[dragged.id] = target;

  final List<DesktopBlock> all = <DesktopBlock>[...others, dragged];

  // 本次结算中已经被往后推过的块。同格相撞时优先推“还没动过”的那个，
  // 保证是一条按顺序往后的链，而不是被列表中随手挑一个再推。
  final Set<String> moved = <String>{};

  // 每次推进都严格增大某个块的位置，所以必然会收敛。
  for (int guard = 0; guard < 2048; guard++) {
    DesktopBlock? mover;
    for (int i = 0; i < all.length && mover == null; i++) {
      for (int j = i + 1; j < all.length; j++) {
        final GridCell a = positions[all[i].id]!;
        final GridCell b = positions[all[j].id]!;
        final bool hit = rectsOverlap(
          a.col,
          a.row,
          all[i].w,
          all[i].h,
          b.col,
          b.row,
          all[j].w,
          all[j].h,
        );
        if (!hit) continue;
        // 被拖块不动，挤别人；都不是被拖块时挤更靠后的那个。
        if (all[i].id == dragged.id) {
          mover = all[j];
        } else if (all[j].id == dragged.id) {
          mover = all[i];
        } else if (a.row == b.row && a.col == b.col) {
          // 同格：推还没动过的那个（它是这一格的原主），已经推过的留下。
          final bool iMoved = moved.contains(all[i].id);
          final bool jMoved = moved.contains(all[j].id);
          if (iMoved != jMoved) {
            mover = iMoved ? all[j] : all[i];
          } else {
            mover = all[j];
          }
        } else {
          mover = a.isBefore(b) ? all[j] : all[i];
        }
        break;
      }
    }
    if (mover == null) break;

    final GridCell current = positions[mover.id]!;
    final GridCell next = advanceCell(current, mover.w, columns: columns);
    final bool isIcon = mover.w == 1 && mover.h == 1;

    GridCell destination;
    if (!isIcon || next.row != current.row) {
      destination = _firstFit(positions, all, mover, current, columns) ?? next;
    } else {
      final DesktopBlock? occupant = _occupantAt(positions, all, mover, next);
      final bool canCascade =
          occupant == null || (occupant.w == 1 && occupant.h == 1);
      destination = canCascade
          ? next
          : _firstFit(positions, all, mover, current, columns) ?? next;
    }
    positions[mover.id] = destination;
    moved.add(mover.id);
  }

  return (target: target, positions: positions);
}

/// 从 [from] 开始按行优先找第一个不与其它块重叠的位置（忽略 [mover] 自己）。
GridCell? _firstFit(
  Map<String, GridCell> positions,
  List<DesktopBlock> all,
  DesktopBlock mover,
  GridCell from,
  int columns,
) {
  for (int row = from.row; row < from.row + 64; row++) {
    for (
      int col = row == from.row ? from.col : 0;
      col + mover.w <= columns;
      col++
    ) {
      bool hit = false;
      for (final DesktopBlock block in all) {
        if (identical(block, mover)) continue;
        final GridCell cell = positions[block.id]!;
        if (rectsOverlap(
          col,
          row,
          mover.w,
          mover.h,
          cell.col,
          cell.row,
          block.w,
          block.h,
        )) {
          hit = true;
          break;
        }
      }
      if (!hit) return GridCell(col, row);
    }
  }
  return null;
}

/// [cell] 这个格子上有没有别的块（忽略 [mover]）。
DesktopBlock? _occupantAt(
  Map<String, GridCell> positions,
  List<DesktopBlock> all,
  DesktopBlock mover,
  GridCell cell,
) {
  for (final DesktopBlock block in all) {
    if (identical(block, mover)) continue;
    final GridCell at = positions[block.id]!;
    if (rectsOverlap(
      cell.col,
      cell.row,
      1,
      1,
      at.col,
      at.row,
      block.w,
      block.h,
    )) {
      return block;
    }
  }
  return null;
}

/// 从 [startRow]/[startCol] 开始按行优先找第一个能放下 w×h 的空位。
GridCell? findFreeCell(
  List<DesktopBlock> blocks,
  int w,
  int h, {
  int columns = GridMetrics.defaultColumns,
  int startCol = 0,
  int startRow = 0,
  int maxRows = 64,
}) {
  for (int row = startRow; row < startRow + maxRows; row++) {
    for (int col = row == startRow ? startCol : 0; col + w <= columns; col++) {
      bool hit = false;
      for (final DesktopBlock block in blocks) {
        if (rectsOverlap(col, row, w, h, block.x, block.y, block.w, block.h)) {
          hit = true;
          break;
        }
      }
      if (!hit) return GridCell(col, row);
    }
  }
  return null;
}

