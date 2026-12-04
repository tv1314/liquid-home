import 'package:flutter_app/data/desktop_codec.dart' show iconForItem;
import 'package:flutter_app/data/models.dart';
import 'package:flutter_app/data/repository.dart';

/// 测试/本地演示用的桌面数据（原 `DesktopRepository.seeded()`）。
///
/// 生产环境不再内置演示数据；需要时由后端首次初始化写入。
DesktopRepository demoRepository() {
  final DesktopRepository repo = DesktopRepository();
  int seq = 1000;
  String nextId(String prefix) => '$prefix-${seq++}';

  DesktopItem item(
    String name, {
    String url = '',
    int color = 0xFF5B6CFF,
    ItemKind kind = ItemKind.link,
    String? appKey,
    List<DesktopItem>? children,
  }) {
    return DesktopItem(
      id: nextId('item'),
      name: name,
      url: url,
      color: color,
      kind: kind,
      appKey: appKey,
      icon: iconForItem(name: name, appKey: appKey, kind: kind),
      children: children,
    );
  }

  void put(int page, int x, int y, DesktopItem icon) {
    final IconBlock block = IconBlock(
      id: nextId('icon'),
      page: page,
      x: x,
      y: y,
      item: icon,
    );
    repo.commitDrop(page, block, <String, GridCell>{
      block.id: GridCell(x, y),
    });
  }

  void widget(
    int page,
    int x,
    int y,
    int w,
    int h,
    WidgetType type, {
    Map<String, String>? config,
  }) {
    final WidgetBlock block = WidgetBlock(
      id: nextId('widget'),
      page: page,
      x: x,
      y: y,
      w: w,
      h: h,
      type: type,
      config: config,
    );
    repo.commitDrop(page, block, <String, GridCell>{
      block.id: GridCell(x, y),
    });
  }

  void note(
    int page,
    double x,
    double y,
    double w,
    double h, {
    String title = '',
    String text = '',
    int colorIndex = 0,
    double fontSize = 15,
    int z = 1,
  }) {
    final DesktopNote saved = repo.addNote(
      page: page,
      x: x,
      y: y,
      w: w,
      h: h,
      title: title,
      text: text,
    );
    saved.colorIndex = colorIndex;
    saved.fontSize = fontSize;
    saved.z = z;
  }

  // 第 1 页：4 行图标 + 文件夹 + 3 张卡片 + 1 张便签。
  const List<(int, int, String, String, int, String, String?)> page0 =
      <(int, int, String, String, int, String, String?)>[
        (0, 0, '飞牛 NAS', 'http://192.168.1.10:5666', 0xFF4F8CFF, 'link', null),
        (1, 0, '路由器', 'http://192.168.1.1', 0xFF2DD4BF, 'link', null),
        (2, 0, 'Jellyfin', 'http://192.168.1.10:8096', 0xFFA855F7, 'link', null),
        (3, 0, '相册', 'http://192.168.1.10:5666', 0xFFF472B6, 'link', null),
        (4, 0, '下载', 'http://192.168.1.10:5666', 0xFF38BDF8, 'link', null),
        (5, 0, 'GitHub', 'https://github.com', 0xFF8B949E, 'link', null),
        (6, 0, 'Notion', 'https://notion.so', 0xFFB4BCC8, 'link', null),
        (7, 0, 'Figma', 'https://figma.com', 0xFFF97316, 'link', null),
        (0, 1, '语雀', 'https://yuque.com', 0xFF22C55E, 'link', null),
        (1, 1, '邮件', 'https://mail.google.com', 0xFFEF4444, 'link', null),
        (2, 1, '哔哩哔哩', 'https://bilibili.com', 0xFFFB7299, 'link', null),
        (3, 1, 'YouTube', 'https://youtube.com', 0xFFFF0033, 'link', null),
        (4, 1, 'Spotify', 'https://open.spotify.com', 0xFF1DB954, 'link', null),
        (5, 1, 'Steam', 'https://store.steampowered.com', 0xFF66C0F4, 'link', null),
        (6, 1, 'ChatGPT', 'https://chatgpt.com', 0xFF10A37F, 'link', null),
        (7, 1, '计算器', '', 0xFFFF9F0A, 'app', 'calculator'),
        (0, 2, '终端', 'http://192.168.1.10:5666', 0xFF4ADE80, 'link', null),
        (2, 2, '知乎', 'https://zhihu.com', 0xFF0A84FF, 'link', null),
        (3, 2, 'Telegram', 'https://telegram.org', 0xFF2AABEE, 'link', null),
        (4, 2, '少数派', 'https://sspai.com', 0xFFFF5252, 'link', null),
        (5, 2, 'V2EX', 'https://v2ex.com', 0xFF778087, 'link', null),
        (6, 2, '飞书', 'https://feishu.cn', 0xFF3370FF, 'link', null),
        (7, 2, '坚果云', 'https://jianguoyun.com', 0xFF23A3FF, 'link', null),
        (0, 3, '百度网盘', 'https://pan.baidu.com', 0xFF06A7FF, 'link', null),
        (1, 3, '阿里云盘', 'https://aliyundrive.com', 0xFF7B61FF, 'link', null),
        (2, 3, '网易云音乐', 'https://music.163.com', 0xFFE60026, 'link', null),
        (3, 3, '淘宝', 'https://taobao.com', 0xFFFF5000, 'link', null),
        (4, 3, '京东', 'https://jd.com', 0xFFE1251B, 'link', null),
        (5, 3, '豆瓣', 'https://douban.com', 0xFF2E963B, 'link', null),
        (6, 3, '微博', 'https://weibo.com', 0xFFE6162D, 'link', null),
        (7, 3, '小红书', 'https://xiaohongshu.com', 0xFFFF2442, 'link', null),
      ];

  for (final (int x, int y, String name, String url, int color, String kind, String? appKey)
      in page0) {
    put(0, x, y, item(name, url: url, color: color, kind: ItemKind.values.byName(kind), appKey: appKey));
  }

  put(
    0,
    1,
    2,
    item(
      '开发',
      color: 0xFF64D2FF,
      kind: ItemKind.folder,
      children: <DesktopItem>[
        item('GitHub', url: 'https://github.com', color: 0xFF8B949E),
        item('Notion', url: 'https://notion.so', color: 0xFFB4BCC8),
        item('Figma', url: 'https://figma.com', color: 0xFFF97316),
      ],
    ),
  );

  widget(0, 8, 0, 2, 1, WidgetType.clock);
  widget(0, 10, 0, 2, 1, WidgetType.weather, config: <String, String>{'city': '上海'});
  widget(0, 8, 2, 2, 2, WidgetType.calendar);
  note(
    0,
    0.03,
    0.76,
    0.22,
    0.095,
    title: 'NAS 固件维护',
    text: '本周六 22:00 停机升级\n· 备份配置\n· 校验媒体库',
    colorIndex: 0,
    fontSize: 13,
    z: 1,
  );

  // 第 2 页：8 个图标 + 1 张卡片 + 1 张便签。
  const List<(String, String, int)> page1 = <(String, String, int)>[
    ('百度网盘', 'https://pan.baidu.com', 0xFF06A7FF),
    ('阿里云盘', 'https://aliyundrive.com', 0xFF7B61FF),
    ('网易云音乐', 'https://music.163.com', 0xFFE60026),
    ('淘宝', 'https://taobao.com', 0xFFFF5000),
    ('京东', 'https://jd.com', 0xFFE1251B),
    ('豆瓣', 'https://douban.com', 0xFF2E963B),
    ('微博', 'https://weibo.com', 0xFFE6162D),
    ('小红书', 'https://xiaohongshu.com', 0xFFFF2442),
  ];

  for (int i = 0; i < page1.length; i++) {
    final (String name, String url, int color) = page1[i];
    put(1, i, 0, item(name, url: url, color: color));
  }
  widget(1, 8, 0, 2, 1, WidgetType.weather, config: <String, String>{'city': '杭州'});
  note(
    1,
    0.10,
    0.62,
    0.24,
    0.18,
    title: '周末待办',
    text: '· 备份 NAS 相册\n· 整理书架',
    colorIndex: 2,
    fontSize: 15,
    z: 2,
  );

  return repo;
}
