import 'dart:convert';

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:flutter_app/app.dart';
import 'package:flutter_app/core/glass.dart';
import 'package:flutter_app/data/api.dart';
import 'package:flutter_app/data/desktop_codec.dart';
import 'package:flutter_app/data/models.dart';
import 'package:flutter_app/data/repository.dart';

import 'support/demo_desktop.dart';
import 'package:flutter_app/features/apps/calculator.dart';
import 'package:flutter_app/features/blocks/group_block.dart';
import 'package:flutter_app/features/blocks/widget_cards.dart';

/// 页面里有每秒刷新的时钟，不能用 pumpAndSettle；
/// 这里按帧推进，让隐式动画（重排 / 落下 150ms）真正跑完。
Future<void> pumpFrames(WidgetTester tester, int count) async {
  for (int i = 0; i < count; i++) {
    await tester.pump(const Duration(milliseconds: 40));
  }
}

const Map<String, dynamic> _adminUser = <String, dynamic>{
  'id': 1,
  'username': 'tv1314',
  'nickname': '管理员',
  'avatar_url': null,
  'role': 'admin',
};

Map<String, dynamic> _seededDesktopJson() {
  final DesktopRepository repo = demoRepository();
  return <String, dynamic>{
    'scope': 'user',
    'columns': repo.columns,
    'pages': <Map<String, int>>[
      for (int i = 0; i < repo.pageCount; i++) <String, int>{'index': i},
    ],
    'blocks': <Map<String, dynamic>>[
      for (final DesktopBlock block in repo.blocks) blockToJson(block),
    ],
    'notes': <Map<String, dynamic>>[
      for (final DesktopNote note in repo.notes) noteToJson(note),
    ],
    'revision': 1,
    'updated_at': '2026-12-04T00:00:00Z',
  };
}

Map<String, dynamic> _settingsJson({
  String nickname = '管理员',
  bool lightMode = false,
}) => <String, dynamic>{
  'light_mode': lightMode,
  'show_date_pill': true,
  'show_search': true,
  'wallpaper_index': 0,
  'custom_wallpaper_url': null,
  'wallpaper_fit': 'cover',
  'wallpaper_blur': 0,
  'nickname': nickname,
  'avatar_index': 0,
  'avatar_image': null,
  'search_engine': 'bing',
  'updated_at': '2026-12-04T00:00:00Z',
};

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
);

/// 用内存假后端替代真实服务：桌面内容就是原来的种子数据，写操作直接成功。
ApiClient testApi({bool lightMode = false}) {
  final Map<String, dynamic> desktop = _seededDesktopJson();
  final List<Map<String, dynamic>> history = <Map<String, dynamic>>[
    <String, dynamic>{
      'query': '飞牛',
      'hits': 2,
      'last_used_at': '2026-12-04T10:00:00Z',
    },
    <String, dynamic>{
      'query': 'GitHub',
      'hits': 1,
      'last_used_at': '2026-12-04T09:00:00Z',
    },
  ];
  final MockClient client = MockClient((http.Request request) async {
    switch (request.url.path) {
      case '/api/auth/login':
        return _json(<String, dynamic>{'token': 'test-token', 'user': _adminUser});
      case '/api/auth/me':
        return _json(_adminUser);
      case '/api/auth/logout':
        return http.Response('', 204);
      case '/api/auth/account':
        return _json(_adminUser);
      case '/api/settings':
        final String scope = request.url.queryParameters['scope'] ?? 'public';
        return _json(
          _settingsJson(
            nickname: scope == 'public' ? '公共昵称' : '管理员',
            lightMode: lightMode,
          ),
        );
      case '/api/desktop':
        return request.method == 'GET'
            ? _json(desktop)
            : _json(<String, dynamic>{'revision': 2});
      case '/api/search-history':
        if (request.method == 'GET') {
          return _json(<String, dynamic>{'items': history});
        }
        if (request.method == 'DELETE') {
          final String? query = request.url.queryParameters['query'];
          if (query == null) {
            history.clear();
          } else {
            history.removeWhere(
              (Map<String, dynamic> item) => item['query'] == query,
            );
          }
          return http.Response('', 204);
        }
        final Map<String, dynamic> body =
            jsonDecode(request.body) as Map<String, dynamic>;
        history.insert(0, <String, dynamic>{
          'query': body['query'],
          'hits': 1,
          'last_used_at': '2026-12-04T11:00:00Z',
        });
        return _json(history.first, 201);
      case '/api/uploads':
        return _json(<String, dynamic>{
          'url': 'http://127.0.0.1:8000/media/avatar/1/test.png',
          'width': 1,
          'height': 1,
        });
      default:
        return _json(<String, dynamic>{});
    }
  });
  return ApiClient(client: client, token: 'test-token', user: _adminUser);
}

void main() {
  Future<void> pumpAt(
    WidgetTester tester,
    Size size, {
    ApiClient? api,
    bool? touchSupported,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      LiquidHomeApp(
        api: api ?? testApi(),
        // 测试跑在桌面环境：默认按鼠标模式，触摸用例显式注入 true。
        touchSupported: touchSupported ?? false,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }

  // 1440×900 下：格宽 101.33，格间距 16，所以一格 = 117.33 像素。
  const double pitch = 117.33333333333333;

  testWidgets('手机顶栏日期与搜索框不重叠', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844), touchSupported: true);

    final Rect date = tester.getRect(
      find.byKey(const ValueKey<String>('top-date-pill')),
    );
    final Rect search = tester.getRect(
      find.byWidgetPredicate((Widget w) => w is SearchPill),
    );
    expect(date.right, lessThanOrEqualTo(search.left + 0.5));
    expect(search.width, greaterThan(140));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面：搜索胶囊在顶栏正中，高度与管理员一致', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Finder pill = find.byWidgetPredicate((Widget w) => w is SearchPill);
    expect(pill, findsOneWidget);
    final Rect rect = tester.getRect(pill);
    expect(rect.height, closeTo(38, 1));
    expect(rect.center.dx, closeTo(720, 2));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('搜索结果浮层包了 GlassScope，文字没有黄绿双下划线', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Finder pill = find.byWidgetPredicate((Widget w) => w is SearchPill);
    await tester.enterText(
      find.descendant(of: pill, matching: find.byType(EditableText)),
      '飞牛',
    );
    await tester.pump();

    expect(
      find.byWidgetPredicate((Widget w) => w is GlassScope),
      findsOneWidget,
    );
    expect(find.text('飞牛 NAS'), findsWidgets);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('搜索框聚焦时显示最近搜索，可删除和清空', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Finder field = find.descendant(
      of: find.byWidgetPredicate((Widget w) => w is SearchPill),
      matching: find.byType(TextField),
    );
    await tester.tap(field);
    await pumpFrames(tester, 8);

    expect(find.text('最近搜索'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('search-history-delete-飞牛')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('search-history-delete-GitHub')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('search-history-delete-飞牛')),
    );
    await pumpFrames(tester, 8);
    expect(
      find.byKey(const ValueKey<String>('search-history-delete-飞牛')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('search-history-delete-GitHub')),
      findsOneWidget,
    );

    await tester.tap(find.text('清空'));
    await pumpFrames(tester, 8);
    expect(find.text('最近搜索'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('点击搜索结果可以打开内建应用', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Finder field = find.descendant(
      of: find.byWidgetPredicate((Widget w) => w is SearchPill),
      matching: find.byType(TextField),
    );
    await tester.tap(field);
    await tester.pump();
    await tester.enterText(field, '计算器');
    await tester.pump();
    expect(find.text('计算器'), findsWidgets);

    await tester.tap(find.text('计算器').last);
    await pumpFrames(tester, 8);

    expect(find.byType(CalculatorApp), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('时钟/天气/日历在允许的规格下都不溢出', (WidgetTester tester) async {
    final Map<(int w, int h), (double width, double height)> boxes =
        <(int, int), (double, double)>{
          (1, 1): (100, 100),
          (2, 1): (220, 100),
          (2, 2): (220, 220),
        };
    final Map<WidgetType, List<(int w, int h)>> allowed =
        <WidgetType, List<(int, int)>>{
          WidgetType.clock: <(int, int)>[(1, 1), (2, 1)],
          WidgetType.weather: <(int, int)>[(1, 1), (2, 1)],
          WidgetType.calendar: <(int, int)>[(1, 1), (2, 1), (2, 2)],
        };

    for (final MapEntry<WidgetType, List<(int w, int h)>> entry
        in allowed.entries) {
      for (final (int w, int h) in entry.value) {
        final (double width, double height) = boxes[(w, h)]!;
        final WidgetBlock block = WidgetBlock(
          id: 'test-${entry.key.name}-$w-$h',
          page: 0,
          x: 0,
          y: 0,
          w: w,
          h: h,
          type: entry.key,
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  height: height,
                  child: WidgetCardView(
                    block: block,
                    scale: 1,
                    allItems: const <DesktopItem>[],
                    onOpen: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 50));
        if (entry.key == WidgetType.calendar && w == 2 && h == 1) {
          // 临时：打印完整错误
          await tester.pump();
        }
        expect(
          tester.takeException(),
          isNull,
          reason: '${entry.key.name} $w×$h',
        );
      }
    }

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('2K 分辨率下卡片字号随格子等比放大', (WidgetTester tester) async {
    Future<double> fontSizeOf(
      WidgetType type,
      int w,
      int h,
      double boxW,
      double boxH,
      String hit, {
      Key? key,
    }) async {
      final WidgetBlock block = WidgetBlock(
        id: '2k-${type.name}',
        page: 0,
        x: 0,
        y: 0,
        w: w,
        h: h,
        type: type,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: boxW,
                height: boxH,
                child: WidgetCardView(
                  block: block,
                  scale: 192 / 136,
                  allItems: const <DesktopItem>[],
                  onOpen: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      final Text text = key != null
          ? tester.widget<Text>(find.byKey(key))
          : tester
                .widgetList<Text>(find.byType(Text))
                .firstWhere((Text t) => t.data != null && t.data!.contains(hit));
      return text.style?.fontSize ?? 0;
    }

    // 2K：格宽 192、2×1 卡片约 400×192。
    expect(
      await fontSizeOf(WidgetType.clock, 2, 1, 400, 192, ':'),
      greaterThan(60),
    );
    expect(
      await fontSizeOf(
        WidgetType.weather,
        2,
        1,
        400,
        192,
        '',
        key: const ValueKey<String>('weather-temp'),
      ),
      greaterThan(60),
    );
    expect(
      await fontSizeOf(WidgetType.calendar, 2, 2, 400, 400, '月'),
      greaterThan(15),
    );
  });

  testWidgets('手机慢速滑页能翻到下一页', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844), touchSupported: true);

    final TestGesture gesture = await tester.startGesture(
      const Offset(195, 151),
    );
    await tester.pump(const Duration(milliseconds: 20));
    for (int i = 0; i < 5; i++) {
      await gesture.moveBy(const Offset(-120, 0));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await gesture.up();
    await pumpFrames(tester, 20);

    expect(find.text('周末待办'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机滑页中途视口高度变化不崩', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844), touchSupported: true);

    final TestGesture gesture = await tester.startGesture(
      const Offset(195, 151),
    );
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump(const Duration(milliseconds: 40));

    // 地址栏收放导致高度变化：滑页途中不能重排/改页数。
    tester.view.physicalSize = const Size(390, 800);
    await tester.pump(const Duration(milliseconds: 40));

    await gesture.moveBy(const Offset(-100, 0));
    await tester.pump(const Duration(milliseconds: 40));
    await gesture.up();
    await pumpFrames(tester, 20);

    expect(tester.takeException(), isNull);
    expect(find.byType(PageView), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机连续左右翻页不卡死', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844), touchSupported: true);

    for (int i = 0; i < 8; i++) {
      await tester.dragFrom(
        const Offset(320, 780),
        const Offset(-240, 0),
        touchSlopX: 0,
        touchSlopY: 0,
      );
      await pumpFrames(tester, 10);
      await tester.dragFrom(
        const Offset(80, 780),
        const Offset(240, 0),
        touchSlopX: 0,
        touchSlopY: 0,
      );
      await pumpFrames(tester, 10);
    }

    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('计算器删除后可以从桌面菜单重新添加', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final TestGesture gesture = await tester.startGesture(
      const Offset(1390, 700),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.up();
    await pumpFrames(tester, 8);
    await tester.tap(find.text('添加计算器'));
    await pumpFrames(tester, 6);

    expect(find.text('计算器'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('当前页有内容时菜单不提供删除页', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final TestGesture gesture = await tester.startGesture(
      const Offset(1390, 700),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.up();
    await pumpFrames(tester, 8);

    expect(find.text('删除当前页'), findsNothing);
    expect(find.text('新加一页'), findsNothing);
    expect(find.text('新增一页'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('视口高度骤降不会卡死', (WidgetTester tester) async {
    final List<String> errors = <String>[];
    final void Function(FlutterErrorDetails)? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      errors.add(details.exceptionAsString());
    };
    addTearDown(() => FlutterError.onError = previous);

    await pumpAt(tester, const Size(1200, 900));
    for (final Size size in <Size>[
      const Size(1200, 1),
      const Size(900, 1),
      const Size(1, 1),
      const Size(1200, 900),
    ]) {
      tester.view.physicalSize = size;
      await tester.pump(const Duration(milliseconds: 40));
    }

    final List<String> fatal = errors
        .where((String message) => !message.contains('overflowed'))
        .toList();
      expect(fatal, isEmpty, reason: fatal.join('\n'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, timeout: const Timeout(Duration(seconds: 20)));

  testWidgets('极窄窗口不出现负 padding / 尺寸异常', (WidgetTester tester) async {
    // 顶栏/卡片在极窄时允许溢出告警，这里专门拦“负 padding / 非法尺寸”这类致命错误。
    final List<String> errors = <String>[];
    final void Function(FlutterErrorDetails)? previous = FlutterError.onError;
    FlutterError.onError = (FlutterErrorDetails details) {
      errors.add(details.exceptionAsString());
    };
    addTearDown(() => FlutterError.onError = previous);

    await pumpAt(tester, const Size(1200, 900));

    for (final double width in <double>[700, 360, 160, 100, 30, 12]) {
      tester.view.physicalSize = Size(width, 900);
      await tester.pump(const Duration(milliseconds: 40));
    }

    // 再拉回宽屏，断点迁移也不能出错。
    tester.view.physicalSize = const Size(1200, 900);
    await tester.pump(const Duration(milliseconds: 40));

    final List<String> fatal = errors
        .where((String message) => !message.contains('overflowed'))
        .toList();
    expect(fatal, isEmpty, reason: fatal.join('\n'));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('不支持触摸的窄窗口按鼠标模式拖动（无需长按）', (WidgetTester tester) async {
    await pumpAt(
      tester,
      const Size(1024, 768),
      touchSupported: false,
    );

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(8, 0));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(24, 0));
    await pumpFrames(tester, 4);

    expect(
      find.byKey(const ValueKey<String>('drop-placeholder')),
      findsOneWidget,
      reason: '没有触摸能力时应该直接拖动，而不是等长按',
    );

    await gesture.up();
    await pumpFrames(tester, 10);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('iPad 尺寸长按弹菜单，长按后移动才开始拖动', (WidgetTester tester) async {
    // 只有设备支持触摸时才走触摸手势（这里注入 true 模拟 iPad）。
    await pumpAt(
      tester,
      const Size(1366, 1024),
      touchSupported: true,
    );

    // 长按不动 → 弹菜单（不进入编辑态）。
    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.up();
    await pumpFrames(tester, 6);
    expect(find.text('重命名'), findsOneWidget);

    // 点空白关掉菜单。
    await tester.tapAt(const Offset(620, 420));
    await pumpFrames(tester, 6);

    // 长按 + 移动 → 开始拖动。
    final Offset start2 = tester.getCenter(find.text('路由器'));
    gesture = await tester.startGesture(start2);
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 40));
    await gesture.moveBy(const Offset(60, 0));
    await pumpFrames(tester, 4);
    expect(
      find.byKey(const ValueKey<String>('drop-placeholder')),
      findsOneWidget,
    );

    await gesture.up();
    await pumpFrames(tester, 10);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机长按后拖动超过 8px 会开始拖放', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844), touchSupported: true);

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 650)); // 触发长按
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 40));
    await gesture.moveBy(const Offset(60, 0));
    await pumpFrames(tester, 4);

    // 已经拎起：出现落点占位框。
    expect(
      find.byKey(const ValueKey<String>('drop-placeholder')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await gesture.up();
    await pumpFrames(tester, 10);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机长按不移动则弹出菜单', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844), touchSupported: true);

    final Offset start = tester.getCenter(find.text('路由器'));
    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.up();
    await pumpFrames(tester, 6);

    expect(find.text('重命名'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机端与桌面共用分页网格，不再滚动', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844));

    // 手机走 4 列分页网格，不再用 ListView 滚动。
    expect(find.byType(ListView), findsNothing);
    // 4 列时格宽约 79.5，图标本体约 60。
    final double tileWidth = tester.getSize(find.byType(IconTile).first).width;
    expect(tileWidth, lessThan(90));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('天气 1×1 显示城市，日历 2×2 日期完整', (WidgetTester tester) async {
    for (final (WidgetType type, int w, int h, double boxW, double boxH) in [
      (WidgetType.weather, 1, 1, 100.0, 100.0),
      (WidgetType.calendar, 2, 2, 220.0, 220.0),
      (WidgetType.calendar, 2, 2, 400.0, 400.0),
    ]) {
      final WidgetBlock block = WidgetBlock(
        id: 'detail-${type.name}-$boxW',
        page: 0,
        x: 0,
        y: 0,
        w: w,
        h: h,
        type: type,
        config: type == WidgetType.weather
            ? <String, String>{'city': '上海'}
            : const <String, String>{},
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: boxW,
                height: boxH,
                child: WidgetCardView(
                  block: block,
                  scale: boxW / 200,
                  allItems: const <DesktopItem>[],
                  onOpen: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      if (type == WidgetType.weather) {
        expect(find.text('上海'), findsOneWidget);
      } else {
        final int dayTexts = tester
            .widgetList<Text>(find.byType(Text))
            .where((Text t) => int.tryParse(t.data ?? '') != null)
            .length;
        expect(dayTexts, greaterThanOrEqualTo(28));
      }
    }
  });

  testWidgets('天气 1×1 城市在左上，温度在左、多云图标在右上', (WidgetTester tester) async {
    final WidgetBlock block = WidgetBlock(
      id: 'weather-tiny',
      page: 0,
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      type: WidgetType.weather,
      config: <String, String>{'city': '上海'},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 100,
              height: 100,
              child: WidgetCardView(
                block: block,
                scale: 1,
                allItems: const <DesktopItem>[],
                onOpen: (_) {},
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('上海'), findsOneWidget);
    final Finder icon = find.byKey(const ValueKey<String>('weather-icon'));
    expect(icon, findsOneWidget);
    final Rect cityRect = tester.getRect(find.text('上海'));
    final Rect tempRect = tester.getRect(
      find.byKey(const ValueKey<String>('weather-temp')),
    );
    final Rect iconRect = tester.getRect(icon);
    expect(tempRect.center.dx, lessThan(iconRect.center.dx));
    expect(iconRect.top, lessThan(tempRect.bottom));
    expect(cityRect.top, lessThan(tempRect.top));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('日历标题不省略，2×1 年份贴右', (WidgetTester tester) async {
    for (final (int w, int h) in [(2, 2), (2, 1)]) {
      final WidgetBlock block = WidgetBlock(
        id: 'cal-align-$w-$h',
        page: 0,
        x: 0,
        y: 0,
        w: w,
        h: h,
        type: WidgetType.calendar,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: w == 2 && h == 2 ? 220 : 400,
                height: w == 2 && h == 2 ? 220 : 192,
                child: WidgetCardView(
                  block: block,
                  scale: 1,
                  allItems: const <DesktopItem>[],
                  onOpen: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      if (h == 2) {
        final Text header = tester
            .widgetList<Text>(find.byType(Text))
            .firstWhere(
              (Text t) =>
                  (t.data ?? '').contains('年') && (t.data ?? '').contains('月'),
            );
        expect(header.overflow, isNull, reason: '标题不能被省略号截断');
      } else {
        expect(
          find.byWidgetPredicate(
            (Widget widget) =>
                widget is Align && widget.alignment == Alignment.centerRight,
          ),
          findsWidgets,
          reason: '年份/月份需要贴右',
        );
      }
    }
  });

  testWidgets('卡片文案：12月31日与天气卡片不溢出', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    expect(find.textContaining('12月31日'), findsWidgets);
    expect(find.byKey(const ValueKey<String>('weather-temp')), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('便签支持标题和内容，可编辑标题', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    // 种子里第一条便签带标题和正文。
    expect(find.text('NAS 固件维护'), findsOneWidget);
    expect(find.textContaining('本周六 22:00'), findsOneWidget);

    await tester.tap(find.text('NAS 固件维护'));
    await pumpFrames(tester, 6);
    final Finder titleField = find.byWidgetPredicate(
      (Widget w) => w is TextField && w.decoration?.hintText == '标题',
    );
    expect(titleField, findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (Widget w) => w is TextField && w.decoration?.hintText == '写点什么…',
      ),
      findsOneWidget,
    );

    await tester.enterText(titleField, '新标题');
    await tester.pump();
    // 点空白处退出编辑。
    await tester.tapAt(const Offset(760, 420));
    await pumpFrames(tester, 8);

    expect(find.text('新标题'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('2560 自动切到 16 列，图标不再过大', (WidgetTester tester) async {
    await pumpAt(tester, const Size(2560, 1440));

    // 16 列时格宽 140，图标本体约 106；不再像 12 列时的 146。
    final double tileSize = tester.getSize(find.byType(IconTile).first).width;
    expect(tileSize, lessThan(120));
    expect(tileSize, greaterThan(80));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面按住很久再拖不会丢拖动状态', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset before = tester.getCenter(find.text('飞牛 NAS'));
    final TestGesture gesture = await tester.startGesture(
      const Offset(1200, 640),
    );
    // 按住超过长按时间再拖，仍应跟手翻页。
    await tester.pump(const Duration(milliseconds: 800));
    await gesture.moveBy(const Offset(-30, 0));
    await pumpFrames(tester, 2);
    await gesture.moveBy(const Offset(-120, 0));
    await pumpFrames(tester, 2);

    final Offset mid = tester.getCenter(find.text('飞牛 NAS'));
    expect(mid.dx, lessThan(before.dx - 20));

    await gesture.up();
    await pumpFrames(tester, 12);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('按住不松手时页面不会回弹', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset before = tester.getCenter(find.text('飞牛 NAS'));
    final TestGesture gesture = await tester.startGesture(
      const Offset(1200, 640),
    );
    await gesture.moveBy(const Offset(-30, 0));
    await pumpFrames(tester, 2);
    await gesture.moveBy(const Offset(-200, 0));
    await pumpFrames(tester, 2);
    final Offset held = tester.getCenter(find.text('飞牛 NAS'));
    expect(held.dx, lessThan(before.dx - 100));

    // 按住不动 1 秒，位置应该保持（不能自己回弹）。
    await tester.pump(const Duration(seconds: 1));
    final Offset still = tester.getCenter(find.text('飞牛 NAS'));
    expect((still.dx - held.dx).abs(), lessThan(2));

    await gesture.up();
    await pumpFrames(tester, 10);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('框选可以拉出便签', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final TestGesture gesture = await tester.startGesture(
      const Offset(700, 600),
    );
    await gesture.moveBy(const Offset(10, 10));
    await pumpFrames(tester, 2);
    await gesture.moveBy(const Offset(160, 120));
    await pumpFrames(tester, 2);
    expect(find.byKey(const ValueKey<String>('note-draft')), findsOneWidget);

    await gesture.up();
    await pumpFrames(tester, 12);

    // 新建的便签处于编辑态：标题/正文输入框各一个。
    expect(
      find.byWidgetPredicate(
        (Widget w) => w is TextField && w.decoration?.hintText == '标题',
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('先竖后横的拖动仍然是建便签', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final TestGesture gesture = await tester.startGesture(
      const Offset(700, 600),
    );
    await gesture.moveBy(const Offset(0, 30));
    await pumpFrames(tester, 2);
    await gesture.moveBy(const Offset(140, 10));
    await pumpFrames(tester, 2);
    await gesture.moveBy(const Offset(0, 60));
    await pumpFrames(tester, 2);
    await gesture.up();
    await pumpFrames(tester, 12);

    // 新建便签处于编辑态：出现「标题」输入框。
    expect(
      find.byWidgetPredicate(
        (Widget w) => w is TextField && w.decoration?.hintText == '标题',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('通知文字没有默认下划线且最多三行', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    await tester.tap(find.text('管理员'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('切换到公共桌面'));
    await pumpFrames(tester, 10);

    final Text text = tester.widget<Text>(find.text('已切换到公共桌面'));
    expect(text.maxLines, 3);
    expect(find.text('Liquid Home'), findsNothing);
    final BuildContext ctx = tester.element(find.text('已切换到公共桌面'));
    final TextStyle style = DefaultTextStyle.of(ctx).style;
    expect(style.decoration, isNot(TextDecoration.underline));
    expect(style.decorationColor, isNot(const Color(0xFFFFFF00)));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('通知从顶部中间滑出，点击立即消失', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    await tester.tap(find.text('管理员'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('切换到公共桌面'));
    await pumpFrames(tester, 10);

    final Finder card = find.byKey(const ValueKey<String>('toast-card'));
    expect(card, findsOneWidget);
    expect(find.text('已切换到公共桌面'), findsOneWidget);
    final Rect rect = tester.getRect(card);
    expect(rect.top, lessThan(140));
    expect((rect.center.dx - 720).abs(), lessThan(2));

    // 点击立即收起。
    await tester.tap(find.text('已切换到公共桌面'));
    await pumpFrames(tester, 10);
    expect(find.text('已切换到公共桌面'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('通知 3 秒后自动消失', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    await tester.tap(find.text('管理员'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('切换到公共桌面'));
    await pumpFrames(tester, 10);
    expect(find.text('已切换到公共桌面'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 3200));
    await pumpFrames(tester, 8);
    expect(find.text('已切换到公共桌面'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面横滑时页面跟手移动再吸附翻页', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset before = tester.getCenter(find.text('飞牛 NAS'));
    final TestGesture gesture = await tester.startGesture(
      const Offset(1200, 640),
    );
    // 越过手势 slop 后开始跟手翻页。
    await gesture.moveBy(const Offset(-25, 0));
    await pumpFrames(tester, 2);
    await gesture.moveBy(const Offset(-120, 0));
    await pumpFrames(tester, 2);

    final Offset mid = tester.getCenter(find.text('飞牛 NAS'));
    expect(mid.dx, lessThan(before.dx - 20));

    // 拖过 1/4 屏，松手吸附到下一页。
    await gesture.moveBy(const Offset(-300, 0));
    await pumpFrames(tester, 2);
    await gesture.up();
    await pumpFrames(tester, 14);

    // 翻到第二页：第一页图标已经不在当前视口，第二页的便签标题出现。
    expect(find.text('周末待办'), findsWidgets);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('右上角登录态切换', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    // 预置登录态：头像 + 昵称，菜单里有切换桌面 / 设置 / 退出。
    expect(find.text('管理员'), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsNothing);

    await tester.tap(find.text('管理员'));
    await pumpFrames(tester, 4);
    expect(find.text('切换到公共桌面'), findsOneWidget);
    expect(find.text('切换到用户桌面'), findsNothing);
    expect(find.text('退出登录'), findsOneWidget);
    expect(find.text('设置'), findsOneWidget);
    expect(find.text('关于 Liquid Home'), findsOneWidget);

    // 切到公共桌面后，菜单项反过来；右上角仍显示自己的昵称，并标出公共桌面。
    await tester.tap(find.text('切换到公共桌面'));
    await pumpFrames(tester, 12);
    expect(find.text('管理员'), findsOneWidget);
    expect(find.text('公共昵称'), findsNothing);
    expect(find.text('公共桌面'), findsOneWidget);
    await tester.tap(find.text('管理员'));
    await pumpFrames(tester, 4);
    expect(find.text('切换到用户桌面'), findsOneWidget);
    expect(find.text('切换到公共桌面'), findsNothing);
    await tester.tap(find.text('切换到用户桌面'));
    await pumpFrames(tester, 12);
    expect(find.text('公共桌面'), findsNothing);

    // 退出登录：回到访客态，只剩登录图标。
    await tester.tap(find.text('管理员'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('退出登录'));
    await pumpFrames(tester, 12);
    expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
    expect(find.text('管理员'), findsNothing);

    // 再次登录必须输入账号密码。
    await tester.tap(find.byIcon(Icons.person_outline_rounded));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('登录'));
    await pumpFrames(tester, 6);

    final Finder username = find.byWidgetPredicate(
      (Widget w) => w is TextField && w.decoration?.hintText == '账号',
    );
    final Finder password = find.byWidgetPredicate(
      (Widget w) => w is TextField && w.decoration?.hintText == '密码',
    );
    expect(username, findsOneWidget);
    expect(password, findsOneWidget);
    await tester.enterText(username, 'tv1314');
    await tester.enterText(password, 'tv1314');
    await tester.tap(find.widgetWithText(GlassPill, '登录'));
    await pumpFrames(tester, 24);

    expect(find.text('管理员'), findsOneWidget);
    expect(find.byIcon(Icons.person_outline_rounded), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机：公共桌面标记不溢出', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844));

    await tester.tap(find.text('管理员'));
    await pumpFrames(tester, 4);
    await tester.tap(find.text('切换到公共桌面'));
    await pumpFrames(tester, 12);

    expect(find.text('管理员'), findsOneWidget);
    expect(find.text('公共桌面'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面：鼠标拖动便签右下角可以缩放', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Finder grip = find.byWidgetPredicate(
      (Widget w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('note-resize-'),
    );
    expect(grip, findsOneWidget);

    final Offset before = tester.getCenter(grip);
    final TestGesture gesture = await tester.startGesture(
      before,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(30, 20));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(20, 20));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.up();
    await pumpFrames(tester, 8);

    final Offset after = tester.getCenter(grip);
    expect(after.dx, greaterThan(before.dx + 20), reason: '鼠标横向拖动后把手应右移');
    expect(after.dy, greaterThan(before.dy + 15), reason: '鼠标纵向拖动后把手应下移');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('浅色主题下便签右下角仍可缩放', (WidgetTester tester) async {
    await pumpAt(
      tester,
      const Size(1440, 900),
      api: testApi(lightMode: true),
    );
    expect(AppColors.isLight, isTrue);

    final Finder grip = find.byWidgetPredicate(
      (Widget w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('note-resize-'),
    );
    expect(grip, findsOneWidget, reason: '浅色主题也要保留缩放把手');

    final Offset before = tester.getCenter(grip);
    final TestGesture gesture = await tester.startGesture(
      before,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(24, 18));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(20, 16));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.up();
    await pumpFrames(tester, 8);

    final Offset after = tester.getCenter(grip);
    expect(after.dx, greaterThan(before.dx + 15));
    expect(after.dy, greaterThan(before.dy + 10));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机：便签右下角可以拖动缩放', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844));

    final Finder grip = find.byWidgetPredicate(
      (Widget w) =>
          w.key is ValueKey<String> &&
          (w.key! as ValueKey<String>).value.startsWith('note-resize-'),
    );
    expect(grip, findsOneWidget);

    final Offset before = tester.getCenter(grip);
    final TestGesture gesture = await tester.startGesture(before);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(20, 12));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(16, 16));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.up();
    await pumpFrames(tester, 8);

    final Offset after = tester.getCenter(grip);
    expect(after.dx, greaterThan(before.dx + 15), reason: '横向拖动后把手应右移');
    expect(after.dy, greaterThan(before.dy + 10), reason: '纵向拖动后把手应下移');
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('文件夹弹窗标题与最左图标对齐', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    await tester.tap(find.text('开发'));
    await pumpFrames(tester, 12);

    final Rect titleIcon = tester.getRect(
      find.byKey(const ValueKey<String>('folder-title-icon')),
    );
    final Finder firstTile = find
        .descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(IconTile),
        )
        .first;
    expect(
      (tester.getRect(firstTile).left - titleIcon.left).abs(),
      lessThan(1.5),
    );

    // 面板按 3 个图标收缩：左右各 16px，不再固定 520 宽。
    final Rect panel = tester.getRect(find.byType(GlassPanel).last);
    expect(panel.width, closeTo(276, 2));
    expect(titleIcon.left - panel.left, closeTo(16, 1));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('1920/2560 下文件夹弹窗跟随图标位置', (WidgetTester tester) async {
    for (final Size size in <Size>[
      const Size(1920, 1080),
      const Size(2560, 1440),
    ]) {
      await pumpAt(tester, size);

      final Finder folderTile = find.ancestor(
        of: find.text('开发'),
        matching: find.byType(IconTile),
      );
      final Rect tile = tester.getRect(folderTile);
      await tester.tap(folderTile);
      await pumpFrames(tester, 12);

      final Rect panel = tester.getRect(find.byType(GlassPanel).last);
      expect(panel.center.dx, closeTo(tile.center.dx, 40), reason: '$size');
      expect(panel.top, greaterThan(tile.top), reason: '$size');
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('触摸模式长按图标弹出菜单', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1920, 1080), touchSupported: true);

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(find.text('飞牛 NAS')),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.up();
    await pumpFrames(tester, 10);

    expect(find.text('编辑快捷方式'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('触摸长按文件夹里的图标弹出菜单', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1920, 1080), touchSupported: true);

    await tester.tap(find.text('开发'));
    await pumpFrames(tester, 12);

    final Finder tiles = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(IconTile),
    );
    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(tiles.first),
    );
    await tester.pump(const Duration(milliseconds: 700));
    await gesture.up();
    await pumpFrames(tester, 10);

    expect(find.text('编辑快捷方式'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('文件夹里的图标支持右键菜单', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    await tester.tap(find.text('开发'));
    await pumpFrames(tester, 12);

    final Finder tiles = find.descendant(
      of: find.byType(SingleChildScrollView),
      matching: find.byType(IconTile),
    );
    final int before = tiles.evaluate().length;

    final TestGesture gesture = await tester.startGesture(
      tester.getCenter(tiles.first),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await gesture.up();
    await pumpFrames(tester, 8);

    expect(find.text('编辑快捷方式'), findsOneWidget);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    await tester.tap(find.text('删除'));
    await pumpFrames(tester, 8);
    expect(tiles.evaluate().length, before - 1);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('日期胶囊与左侧图标对齐', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Rect pill = tester.getRect(
      find.byKey(const ValueKey<String>('top-date-pill')),
    );
    final Rect tile = tester.getRect(find.byType(IconTile).first);
    final double tileSize =
        tester.getSize(find.byType(IconTile).first).width / 1.16;
    // 图标本体在格子里居中，左边 = 中心 - 半个图标。
    final double iconLeft = tile.center.dx - tileSize / 2;
    expect((pill.left - iconLeft).abs(), lessThan(1.5));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('框选便签：小于 48px 不显示蓝框', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final TestGesture gesture = await tester.startGesture(
      const Offset(700, 640),
    );
    // 先越过手势 slop 触发拖拽，再小幅移动：不足 48px 不该出蓝框。
    await gesture.moveBy(const Offset(20, 20));
    await pumpFrames(tester, 2);
    await gesture.moveBy(const Offset(14, 14));
    await pumpFrames(tester, 2);
    expect(find.byKey(const ValueKey<String>('note-draft')), findsNothing);

    // 继续拉开到 48px 以上，蓝框出现。
    await gesture.moveBy(const Offset(60, 60));
    await pumpFrames(tester, 2);
    expect(find.byKey(const ValueKey<String>('note-draft')), findsOneWidget);

    await gesture.up();
    await pumpFrames(tester, 10);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('设置面板仅登录后可用，按分组展示', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    expect(find.byKey(const ValueKey<String>('top-date-pill')), findsOneWidget);

    // 已登录：管理员菜单里直接有设置。
    await tester.tap(find.text('管理员'));
    await pumpFrames(tester, 4);
    expect(find.text('设置'), findsOneWidget);
    // 当前在用户桌面：只显示“切换到公共桌面”。
    expect(find.text('切换到公共桌面'), findsOneWidget);
    expect(find.text('切换到用户桌面'), findsNothing);
    expect(find.text('设置'), findsOneWidget);
    await tester.tap(find.text('设置'));
    await pumpFrames(tester, 8);

    expect(find.text('个人设置'), findsOneWidget);
    expect(find.text('偏好设置'), findsOneWidget);
    expect(find.text('外观设置'), findsOneWidget);
    expect(find.text('壁纸设置'), findsNothing);

    // 外观 Tab：主题 + 壁纸设置合并在一起。
    await tester.tap(find.text('外观设置'));
    await pumpFrames(tester, 6);
    expect(find.text('图片缩放'), findsOneWidget);
    await tester.tap(find.text('浅色'));
    await pumpFrames(tester, 8);
    expect(AppColors.isLight, isTrue);
    // 弹窗里的文字要立即换成浅色主题的深色文字，不能停留在旧色。
    final Text dialogTitle = tester.widget<Text>(find.text('设置'));
    expect(dialogTitle.style?.color, AppColors.ink);
    // 弹窗内的分组标题也必须换色（const 组件曾导致不重绘）。
    for (final String label in <String>['主题', '预设壁纸', '自定义图片']) {
      final Text t = tester.widget<Text>(find.text(label));
      expect(t.style?.color, AppColors.ink, reason: '$label 没有跟着换色');
    }
    // 桌面元素也要立即换色。
    final Text desktopLabel = tester.widget<Text>(find.text('飞牛 NAS'));
    expect(desktopLabel.style?.color, AppColors.ink);
    // 搜索框文字同样要用浅色主题的深色。
    final TextField search = tester.widget<TextField>(
      find.descendant(
        of: find.byType(SearchPill),
        matching: find.byType(TextField),
      ),
    );
    expect(search.style?.color, AppColors.ink);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('深色'));
    await pumpFrames(tester, 6);
    expect(AppColors.isLight, isFalse);
    final Text darkTitle = tester.widget<Text>(find.text('设置'));
    expect(darkTitle.style?.color, AppColors.ink);

    // 个人 Tab：头像、昵称、账号。
    await tester.tap(find.text('个人设置'));
    await pumpFrames(tester, 6);
    await tester.enterText(
      find.byKey(const ValueKey<String>('nickname-field')),
      '测试员',
    );
    await pumpFrames(tester, 6);
    expect(
      find.byWidgetPredicate(
        (Widget w) => w is TextField && w.decoration?.hintText == '当前密码',
      ),
      findsOneWidget,
    );

    // 偏好 Tab：搜索框开关、搜索引擎、日期胶囊。
    await tester.tap(find.text('偏好设置'));
    await pumpFrames(tester, 6);
    expect(find.byType(SearchPill), findsOneWidget);
    await tester.tap(find.byType(Switch).first);
    await pumpFrames(tester, 6);
    expect(find.byType(SearchPill), findsNothing);
    await tester.tap(find.byType(Switch).first);
    await pumpFrames(tester, 6);
    expect(find.byType(SearchPill), findsOneWidget);

    await tester.tap(find.byType(Switch).last);
    await pumpFrames(tester, 8);
    expect(find.byKey(const ValueKey<String>('top-date-pill')), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('宽屏：渲染图标与卡片', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    expect(find.text('飞牛 NAS'), findsOneWidget);
    expect(find.text('GitHub'), findsWidgets);
    expect(find.text('开发'), findsOneWidget);

    // 卸载以释放时钟 Timer 与壁纸动画。
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面拖放：拖到空格就留在那里，不挤到别处', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final Offset router = tester.getCenter(find.text('路由器'));

    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    // 垂直挪几像素触发拎起，抓取点仍在图标正中。
    await gesture.moveBy(const Offset(0, 7));
    await tester.pump(const Duration(milliseconds: 20));
    // 往右下拖 2 格、4 格，再多偏 25px：图标应跟着指针走，落点仍是中心所在格。
    final Offset target = start + const Offset(2 * pitch + 25, 4 * pitch + 25);
    await gesture.moveTo(target);
    await pumpFrames(tester, 6);

    // 拖动中：ghost 跟手（没有吸附到格子）。
    final Offset during = tester.getCenter(find.text('飞牛 NAS'));
    expect(during.dx, closeTo(target.dx, 6));
    expect(during.dy, closeTo(target.dy - 7, 6));

    await gesture.up();
    await pumpFrames(tester, 10);

    expect(tester.takeException(), isNull);

    // 松手后才吸附到预测格（图标中心所在的那一格）。
    final Offset dropped = tester.getCenter(find.text('飞牛 NAS'));
    expect(dropped.dx, closeTo(start.dx + 2 * pitch, 6));
    expect(dropped.dy, closeTo(start.dy + 4 * pitch, 6));

    // 自由摆放：别的图标一点都没动。
    expect(tester.getCenter(find.text('路由器')), router);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面拖放：落在图标左 1/3 会插到它左边', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final Offset albumBefore = tester.getCenter(find.text('相册'));

    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, 7));
    await tester.pump(const Duration(milliseconds: 20));
    // 落在相册左边 1/3（不是中间），走挤开。
    await gesture.moveTo(albumBefore - const Offset(25, 0));
    await pumpFrames(tester, 2); // 80ms：还没停满 100ms，先不挤
    expect(tester.getCenter(find.text('相册')).dx, closeTo(albumBefore.dx, 6));

    await pumpFrames(tester, 10); // 累计 480ms：挤开并完成动画

    expect(tester.takeException(), isNull);
    // 相册让到右边一格，占位框仍在，没有合并提示。
    final Offset albumDuringDrag = tester.getCenter(find.text('相册'));
    expect(albumDuringDrag.dx, closeTo(albumBefore.dx + pitch, 6));
    expect(
      find.byKey(const ValueKey<String>('drop-placeholder')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('merge-folder-preview')),
      findsNothing,
    );

    await gesture.up();
    await pumpFrames(tester, 10);

    // 松手还是挤开：被拖图标落在相册原来的格子，相册让到右边一格。
    final Offset dropped = tester.getCenter(find.text('飞牛 NAS'));
    expect(dropped.dx, closeTo(albumBefore.dx, 6));
    final Offset albumAfter = tester.getCenter(find.text('相册'));
    expect(albumAfter.dx, closeTo(albumBefore.dx + pitch, 6));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面拖放：图标之间的空隙算插到左边图标右侧', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final Offset album = tester.getCenter(find.text('相册'));
    final Offset downloadBefore = tester.getCenter(find.text('下载'));

    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, 7));
    await tester.pump(const Duration(milliseconds: 20));
    // 相册与下载之间的 16px 空隙中心：插到相册右边，挤开下载。
    await gesture.moveTo(Offset(album.dx + 101.33 / 2 + 8, album.dy));
    await pumpFrames(tester, 2); // 80ms：还没到 100ms
    expect(tester.getCenter(find.text('下载')).dx, closeTo(downloadBefore.dx, 6));

    await pumpFrames(tester, 10);
    expect(tester.takeException(), isNull);
    // 相册不动，下载让到右边一格。
    expect(tester.getCenter(find.text('相册')).dx, closeTo(album.dx, 6));
    expect(
      tester.getCenter(find.text('下载')).dx,
      closeTo(downloadBefore.dx + pitch, 6),
    );

    await gesture.up();
    await pumpFrames(tester, 10);
    expect(
      tester.getCenter(find.text('飞牛 NAS')).dx,
      closeTo(downloadBefore.dx, 6),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面拖放：落在图标右 1/3 会插到它右边', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final Offset album = tester.getCenter(find.text('相册'));
    final Offset downloadBefore = tester.getCenter(find.text('下载'));

    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, 7));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveTo(album + const Offset(25, 0)); // 相册右 1/3
    await pumpFrames(tester, 2);
    expect(tester.getCenter(find.text('下载')).dx, closeTo(downloadBefore.dx, 6));

    await pumpFrames(tester, 10);
    expect(tester.takeException(), isNull);
    expect(tester.getCenter(find.text('相册')).dx, closeTo(album.dx, 6));
    expect(
      tester.getCenter(find.text('下载')).dx,
      closeTo(downloadBefore.dx + pitch, 6),
    );

    await gesture.up();
    await pumpFrames(tester, 10);
    expect(
      tester.getCenter(find.text('飞牛 NAS')).dx,
      closeTo(downloadBefore.dx, 6),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面拖放：挤开是一条依次往后的链', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final Offset albumBefore = tester.getCenter(find.text('相册'));
    final Offset downloadBefore = tester.getCenter(find.text('下载'));
    final Offset githubBefore = tester.getCenter(find.text('GitHub'));
    final Offset notionBefore = tester.getCenter(find.text('Notion'));

    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, 7));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveTo(albumBefore - const Offset(25, 0));
    await pumpFrames(tester, 12); // 480ms：100ms 延迟 + 挤开动画
    await gesture.up();
    await pumpFrames(tester, 10);

    expect(tester.takeException(), isNull);

    // 每一个都只往后挪一格，顺序不乱、不跳格。
    expect(
      tester.getCenter(find.text('相册')).dx,
      closeTo(albumBefore.dx + pitch, 6),
    );
    expect(
      tester.getCenter(find.text('下载')).dx,
      closeTo(downloadBefore.dx + pitch, 6),
    );
    expect(
      tester.getCenter(find.text('GitHub')).dx,
      closeTo(githubBefore.dx + pitch, 6),
    );
    expect(
      tester.getCenter(find.text('Notion')).dx,
      closeTo(notionBefore.dx + pitch, 6),
    );

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面拖放：在图标中间三分之一停满 500ms 才合并', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final Offset album = tester.getCenter(find.text('相册'));

    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, 7));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveTo(album); // 正中间 1/3
    await pumpFrames(tester, 8); // 320ms：还没停满 500ms，先走挤开

    expect(tester.takeException(), isNull);
    expect(tester.getCenter(find.text('相册')).dx, closeTo(album.dx + pitch, 6));
    expect(
      find.byKey(const ValueKey<String>('merge-folder-preview')),
      findsNothing,
    );
    final double ghostWidth = tester.getRect(find.text('飞牛 NAS')).width;

    await pumpFrames(tester, 16); // 累计 960ms，等恢复原位

    // 原图标被文件夹图标替换；被拖的图标没有消失，而是缩小滑进文件夹里。
    expect(find.text('相册'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('merge-folder-preview')),
      findsOneWidget,
    );
    final Rect preview = tester.getRect(
      find.byKey(const ValueKey<String>('merge-folder-preview')),
    );
    expect(preview.left, closeTo(24 + 3 * pitch, 4));
    expect(preview.top, closeTo(86, 4));
    expect(find.text('合并'), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('drop-placeholder')),
      findsNothing,
    );
    expect(find.text('飞牛 NAS'), findsOneWidget);
    expect(
      tester.getRect(find.text('飞牛 NAS')).width,
      lessThan(ghostWidth * 0.6),
    );
    // 缩小后的图标落在文件夹格子里，并且继续跟着鼠标走。
    final Rect shrunk = tester.getRect(find.text('飞牛 NAS'));
    expect(shrunk.center.dx, closeTo(preview.center.dx, 12));
    expect(shrunk.center.dy, closeTo(preview.center.dy, 20));

    await gesture.moveBy(const Offset(8, 0));
    await pumpFrames(tester, 2);
    expect(
      tester.getRect(find.text('飞牛 NAS')).center.dx,
      closeTo(shrunk.center.dx + 8, 3),
    );

    await gesture.up();
    await tester.pump();
    await pumpFrames(tester, 8);

    // 新建文件夹后弹出重命名；取消后保留默认名字。
    expect(find.text('重命名'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await pumpFrames(tester, 8);
    expect(find.text('新建文件夹'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面拖放：文件夹中间只要停 100ms 就能合并', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final Offset folder = tester.getCenter(find.text('开发'));

    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, 7));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveTo(folder);
    await pumpFrames(tester, 4); // 160ms > 100ms

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey<String>('merge-folder-preview')),
      findsOneWidget,
    );

    await gesture.up();
    await tester.pump();
    await pumpFrames(tester, 10);

    // 并入已有文件夹：不弹重命名，桌面上的飞牛 NAS 消失。
    expect(find.text('重命名'), findsNothing);
    expect(find.text('飞牛 NAS'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面拖放：合并预览后移出中间 1/3 会取消合并', (WidgetTester tester) async {
    await pumpAt(tester, const Size(1440, 900));

    final Offset start = tester.getCenter(find.text('飞牛 NAS'));
    final Offset album = tester.getCenter(find.text('相册'));

    final TestGesture gesture = await tester.startGesture(start);
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveBy(const Offset(0, 7));
    await tester.pump(const Duration(milliseconds: 20));
    await gesture.moveTo(album);
    await pumpFrames(tester, 24); // 停满 500ms，出现文件夹预览

    expect(
      find.byKey(const ValueKey<String>('merge-folder-preview')),
      findsOneWidget,
    );

    // 中心移出中间 1/3 → 立刻取消合并，回到挤开。
    await gesture.moveTo(album - const Offset(25, 0));
    await pumpFrames(tester, 10); // 100ms 延迟 + 挤开动画

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey<String>('merge-folder-preview')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('drop-placeholder')),
      findsOneWidget,
    );
    expect(tester.getCenter(find.text('相册')).dx, closeTo(album.dx + pitch, 6));

    await gesture.up();
    await pumpFrames(tester, 10);

    // 松手按挤开落位。
    final Offset dropped = tester.getCenter(find.text('飞牛 NAS'));
    expect(dropped.dx, closeTo(album.dx, 6));

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机：流式布局不溢出', (WidgetTester tester) async {
    await pumpAt(tester, const Size(390, 844));

    expect(find.text('飞牛 NAS'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final Size size in <Size>[
    const Size(768, 1024),
    const Size(1024, 768),
    const Size(1920, 1080),
    const Size(2560, 1440),
    const Size(3840, 2160),
  ]) {
    testWidgets('断点 ${size.width.toInt()}×${size.height.toInt()} 不溢出', (
      WidgetTester tester,
    ) async {
      await pumpAt(tester, size);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
