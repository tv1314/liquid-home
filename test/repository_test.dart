import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/data/layout.dart';
import 'package:flutter_app/data/models.dart';
import 'package:flutter_app/data/repository.dart';

import 'support/demo_desktop.dart';

DesktopItem itemOf(String id) => DesktopItem(id: id, name: id);

IconBlock iconAt(String id, int x, int y) =>
    IconBlock(id: id, page: 0, x: x, y: y, item: itemOf(id));

WidgetBlock cardAt(String id, int x, int y, int w, int h) => WidgetBlock(
  id: id,
  page: 0,
  x: x,
  y: y,
  w: w,
  h: h,
  type: WidgetType.clock,
);

void main() {
  test('卡片的尺寸和位置按断点分别保存', () {
    final DesktopRepository repo = DesktopRepository();
    final WidgetBlock card = repo.addWidget(WidgetType.clock, 0)!;

    repo.resizeBlock(card, 3, 2);
    expect(card.layouts[12]?.w, 3);
    expect(card.layouts[12]?.h, 2);

    repo.applyGrid(4, 6);
    repo.resizeBlock(card, 2, 1);
    expect(card.layouts[4]?.w, 2);
    expect(card.layouts[4]?.h, 1);

    repo.applyGrid(12, 6);
    expect(card.w, 3);
    expect(card.h, 2);

    repo.applyGrid(4, 6);
    expect(card.w, 2);
    expect(card.h, 1);
  });

  test('便签的位置和大小按断点分别保存', () {
    final DesktopRepository repo = DesktopRepository();
    final DesktopNote note = repo.addNote(
      page: 0,
      x: 0.1,
      y: 0.2,
      w: 0.3,
      h: 0.1,
    );

    // 12 列下改位置/大小
    note.x = 0.4;
    note.y = 0.5;
    note.w = 0.5;
    note.h = 0.2;
    repo.updateNote(note);

    repo.applyGrid(4, 6);
    note.x = 0.05;
    note.w = 0.9;
    repo.updateNote(note);

    // 回到 12 列：恢复 12 列下的位置
    repo.applyGrid(12, 6);
    expect(note.x, closeTo(0.4, 1e-9));
    expect(note.w, closeTo(0.5, 1e-9));

    // 再回 4 列：恢复 4 列下的位置
    repo.applyGrid(4, 6);
    expect(note.x, closeTo(0.05, 1e-9));
    expect(note.w, closeTo(0.9, 1e-9));
  });

  test('行数变少时 applyGrid 必须终止，不能无限加页', () {
    final DesktopRepository repo = demoRepository();
    const List<(int, int)> cases = <(int, int)>[
      (4, 2),
      (12, 2),
      (4, 3),
      (12, 3),
      (4, 1),
      (12, 1),
    ];
    for (final (int columns, int rows) in cases) {
      repo.applyGrid(columns, rows);
      expect(
        repo.pageCount,
        lessThan(60),
        reason: '$columns 列 $rows 行时页数异常膨胀',
      );
    }
  }, timeout: const Timeout(Duration(seconds: 10)));

  group('自由摆放', () {
    test('放到空位就留在那里，不动别人', () {
      final IconBlock a = iconAt('a', 0, 0);
      final IconBlock b = iconAt('b', 1, 0);
      final IconBlock dragged = iconAt('x', 0, 0);

      final DropResolution res = resolveDrop(
        others: <DesktopBlock>[a, b],
        dragged: dragged,
        target: const GridCell(5, 2),
      );

      expect(res.positions['x'], const GridCell(5, 2));
      expect(res.positions['a'], const GridCell(0, 0));
      expect(res.positions['b'], const GridCell(1, 0));
    });

    test('压到图标上把它往后挤一格，同一行顺延', () {
      final IconBlock a = iconAt('a', 0, 0);
      final IconBlock b = iconAt('b', 1, 0);
      final IconBlock c = iconAt('c', 2, 0);
      final IconBlock dragged = iconAt('x', 0, 0);

      final DropResolution res = resolveDrop(
        others: <DesktopBlock>[a, b, c],
        dragged: dragged,
        target: const GridCell(1, 0),
      );

      expect(res.positions['x'], const GridCell(1, 0));
      expect(res.positions['b'], const GridCell(2, 0));
      expect(res.positions['c'], const GridCell(3, 0));
      expect(res.positions['a'], const GridCell(0, 0));
    });

    test('挤到卡片前不推卡片，图标跳到最近的空位', () {
      final List<DesktopBlock> others = <DesktopBlock>[
        iconAt('a', 0, 0),
        iconAt('b', 1, 0),
        iconAt('c', 2, 0),
        iconAt('d', 3, 0),
        iconAt('e', 4, 0),
        cardAt('card', 5, 0, 2, 1),
      ];
      final IconBlock dragged = iconAt('x', 0, 0);

      final DropResolution res = resolveDrop(
        others: others,
        dragged: dragged,
        target: const GridCell(1, 0),
      );

      expect(res.positions['x'], const GridCell(1, 0));
      // 卡片原地不动
      expect(res.positions['card'], const GridCell(5, 0));
      // e 被挤到卡片后面最近的空位
      expect(res.positions['e'], const GridCell(7, 0));
    });

    test('列表顺序被打乱时，挤开仍按位置依次往后', () {
      final IconBlock a = iconAt('a', 0, 0);
      final IconBlock b = iconAt('b', 1, 0);
      final IconBlock c = iconAt('c', 2, 0);
      final IconBlock d = iconAt('d', 3, 0);
      final IconBlock dragged = iconAt('x', 0, 0);

      final DropResolution res = resolveDrop(
        // 故意不是行优先顺序：拖动几次后仓库列表就是这个样子。
        others: <DesktopBlock>[c, a, d, b],
        dragged: dragged,
        target: const GridCell(1, 0),
      );

      expect(res.positions['x'], const GridCell(1, 0));
      expect(res.positions['b'], const GridCell(2, 0));
      expect(res.positions['c'], const GridCell(3, 0));
      expect(res.positions['d'], const GridCell(4, 0));
      expect(res.positions['a'], const GridCell(0, 0));
    });

    test('findFreeCell 会优先复用中间的空位', () {
      final List<DesktopBlock> blocks = <DesktopBlock>[
        iconAt('a', 0, 0),
        iconAt('b', 2, 0),
      ];

      expect(findFreeCell(blocks, 1, 1), const GridCell(1, 0));
      expect(findFreeCell(blocks, 4, 2), const GridCell(3, 0));
    });
  });

  group('断点布局', () {
    test('切到 16 列再切回 12 列会恢复原布局', () {
      final DesktopRepository repo = demoRepository();
      final Map<String, (int, int)> original = <String, (int, int)>{
        for (final DesktopBlock b in repo.blocksOf(0)) b.id: (b.x, b.y),
      };

      repo.applyGrid(16, 8);
      expect(repo.columns, 16);
      final List<DesktopBlock> wide = repo.blocksOf(0);
      for (final DesktopBlock b in wide) {
        expect(b.x + b.w, lessThanOrEqualTo(16));
        expect(b.x, greaterThanOrEqualTo(0));
        expect(b.y, greaterThanOrEqualTo(0));
      }
      for (int i = 0; i < wide.length; i++) {
        for (int j = i + 1; j < wide.length; j++) {
          expect(
            rectsOverlap(
              wide[i].x,
              wide[i].y,
              wide[i].w,
              wide[i].h,
              wide[j].x,
              wide[j].y,
              wide[j].w,
              wide[j].h,
            ),
            isFalse,
          );
        }
      }

      repo.applyGrid(12, 6);
      expect(repo.columns, 12);
      for (final DesktopBlock b in repo.blocksOf(0)) {
        expect((b.x, b.y), original[b.id]);
      }
    });

    test('在大屏断点下的调整会单独保存', () {
      final DesktopRepository repo = demoRepository();
      repo.applyGrid(16, 8);

      final DesktopBlock block = repo.blocksOf(0).first;
      block.x = 15;
      block.y = 7;
      final (int, int) moved = (block.x, block.y);

      repo.applyGrid(12, 6);
      repo.applyGrid(16, 8);

      expect((block.x, block.y), moved);
    });

    test('列数按视口宽度分档', () {
      expect(GridMetrics.columnsFor(1440, isPhone: false), 12);
      expect(GridMetrics.columnsFor(2560, isPhone: false), 16);
      expect(GridMetrics.columnsFor(3840, isPhone: false), 20);
      expect(GridMetrics.columnsFor(390, isPhone: true), 4);
    });

    test('一页放不下的块自动移到下一页', () {
      final DesktopRepository repo = demoRepository();

      // 4 列 × 4 行 = 一页 16 格，种子里两页的块肯定装不下。
      repo.applyGrid(4, 4);
      expect(repo.pageCount, greaterThan(2));

      for (int p = 0; p < repo.pageCount; p++) {
        for (final DesktopBlock b in repo.blocksOf(p)) {
          expect(b.page, p);
          expect(b.x + b.w, lessThanOrEqualTo(4));
          expect(b.y + b.h, lessThanOrEqualTo(4));
        }
      }
    });
  });

  group('坐标仓库', () {
    test('种子数据按坐标摆放，右侧留给卡片', () {
      final DesktopRepository repo = demoRepository();
      final List<DesktopBlock> page = repo.blocksOf(0);

      final DesktopBlock nas = page.firstWhere(
        (DesktopBlock b) => b.title == '飞牛 NAS',
      );
      final DesktopBlock clock = page.firstWhere(
        (DesktopBlock b) => b.title == '时钟',
      );

      expect((nas.x, nas.y), (0, 0));
      expect((clock.x, clock.y), (8, 0));
    });

    test('拖到远处松手：坐标原样保留，别的块不动', () {
      final DesktopRepository repo = demoRepository();
      final DesktopBlock nas = repo.blocksOf(0).first;
      final List<(String, int, int)> before = <(String, int, int)>[
        for (final DesktopBlock b in repo.blocksOf(0))
          if (b.id != nas.id) (b.id, b.x, b.y),
      ];

      repo.detach(nas);
      final DropResolution res = resolveDrop(
        others: repo.blocksOf(0),
        dragged: nas,
        target: const GridCell(1, 4),
      );
      repo.commitDrop(0, nas, res.positions);

      expect((nas.x, nas.y), (1, 4));
      for (final (String id, int x, int y) in before) {
        final DesktopBlock block = repo.blocks.firstWhere((DesktopBlock b) => b.id == id);
        expect((block.x, block.y), (x, y), reason: block.title);
      }
    });

    test('压到图标上松手会把它挤到后面', () {
      final DesktopRepository repo = demoRepository();
      final DesktopBlock nas = repo
          .blocksOf(0)
          .firstWhere((DesktopBlock b) => b.title == '飞牛 NAS');
      final DesktopBlock album = repo
          .blocksOf(0)
          .firstWhere((DesktopBlock b) => b.title == '相册');

      repo.detach(nas);
      final DropResolution res = resolveDrop(
        others: repo.blocksOf(0),
        dragged: nas,
        target: album.cell,
      );
      repo.commitDrop(0, nas, res.positions);

      expect((nas.x, nas.y), (3, 0));
      expect((album.x, album.y), (4, 0));
    });

    test('删除中间图标后不会自动补齐', () {
      final DesktopRepository repo = demoRepository();
      final DesktopBlock nas = repo.blocksOf(0).first;
      final DesktopBlock router = repo
          .blocksOf(0)
          .firstWhere((DesktopBlock b) => b.title == '路由器');

      repo.removeBlock(nas);

      expect((router.x, router.y), (1, 0));
    });

    test('新图标放到第一个空位', () {
      final DesktopRepository repo = demoRepository();
      final IconBlock? block = repo.addIcon(itemOf('new'), 0);

      expect(block, isNotNull);
      // 搜索卡片移除后，(8,1) 成了第一个空位。
      expect((block!.x, block.y), (8, 1));
    });

    test('拖到另一个图标上合并成文件夹，位置沿用目标', () {
      final DesktopRepository repo = demoRepository();
      final List<IconBlock> icons = repo
          .blocksOf(0)
          .whereType<IconBlock>()
          .toList();
      final IconBlock a = icons[0];
      final IconBlock b = icons[1];
      final int before = repo.blocksOf(0).length;

      repo.detach(a);
      final IconBlock? folder = repo.mergeIcons(a, b);

      expect(folder, isNotNull);
      expect(folder!.item.kind, ItemKind.folder);
      expect(folder.item.children.length, 2);
      expect(repo.blocksOf(0).length, before - 1);
      expect((folder.x, folder.y), (b.x, b.y));
      expect(repo.indexOfBlock(a), -1);
    });

    test('拖进已有文件夹后成员增加', () {
      final DesktopRepository repo = demoRepository();
      final IconBlock folder = repo
          .blocksOf(0)
          .whereType<IconBlock>()
          .firstWhere((IconBlock b) => b.item.kind == ItemKind.folder);
      final IconBlock other = repo
          .blocksOf(0)
          .whereType<IconBlock>()
          .firstWhere((IconBlock b) => b.item.name == '飞牛 NAS');
      final int count = folder.item.children.length;

      repo.detach(other);
      repo.mergeIcons(other, folder);

      expect(folder.item.children.length, count + 1);
      expect(repo.indexOfBlock(other), -1);
    });

    test('文件夹不能合并进文件夹', () {
      final DesktopRepository repo = demoRepository();
      final IconBlock folder = repo
          .blocksOf(0)
          .whereType<IconBlock>()
          .firstWhere((IconBlock b) => b.item.kind == ItemKind.folder);
      final IconBlock? second = repo.addFolder('第二个文件夹', 0);
      expect(second, isNotNull);

      repo.detach(second!);
      expect(repo.mergeIcons(second, folder), isNull);
    });

    test('解散文件夹把成员放到文件夹附近的空位', () {
      final DesktopRepository repo = demoRepository();
      final IconBlock folder = repo
          .blocksOf(0)
          .whereType<IconBlock>()
          .firstWhere((IconBlock b) => b.item.kind == ItemKind.folder);
      final int members = folder.item.children.length;
      final int folderX = folder.x;
      final int folderY = folder.y;
      final int iconsBefore = repo.blocksOf(0).whereType<IconBlock>().length;

      repo.dissolveFolder(folder);

      expect(repo.indexOfBlock(folder), -1);
      expect(
        repo.blocksOf(0).whereType<IconBlock>().length,
        iconsBefore - 1 + members,
      );
      expect(
        repo
            .blocksOf(0)
            .whereType<IconBlock>()
            .where((IconBlock b) => b.y == folderY && b.x >= folderX),
        isNotEmpty,
      );
    });

    test('移动到另一页会落在空位', () {
      final DesktopRepository repo = demoRepository();
      repo.addPage();
      final DesktopBlock block = repo.blocksOf(0).first;

      expect(repo.moveBlockToPage(block, 1), isTrue);
      expect(block.page, 1);
      expect(repo.blocksOf(0).contains(block), isFalse);
      // 第 2 页 0-7 列被图标占着，天气卡片缩小为 2×2 在 (8,0)，
      // 因此第一个空位是 (10,0)。
      expect((block.x, block.y), (10, 0));
    });

    test('快捷方式自动补协议，图标留待后端抓取', () {
      final DesktopRepository repo = demoRepository();
      final IconBlock? block = repo.addLink(
        page: 0,
        name: '',
        url: 'example.com',
      );

      expect(block, isNotNull);
      expect(block!.item.url, 'https://example.com');
      expect(block.item.name, 'example.com');
      expect(block.item.iconMode, IconMode.favicon);
      expect(block.item.iconUrl, isNull);
    });
  });
}
