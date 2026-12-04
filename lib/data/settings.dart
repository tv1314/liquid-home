// 桌面设置：数据模型、服务端接口占位、内存实现。
//
// 后端就绪后把 [SettingsApi] 换成 [HttpSettingsApi] 即可，UI 不用改。
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// 老数据里带域名的 /media/... 压成相对路径，反代/换端口时不会失效。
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

/// 自定义壁纸的缩放方式。
enum WallpaperFit { fill, cover, contain, tile }

extension WallpaperFitLabel on WallpaperFit {
  String get label => switch (this) {
    WallpaperFit.fill => '拉伸',
    WallpaperFit.cover => '覆盖',
    WallpaperFit.contain => '适应',
    WallpaperFit.tile => '平铺',
  };
}

/// 可选头像的渐变配色。
const List<List<Color>> avatarGradients = <List<Color>>[
  <Color>[Color(0xFF7DD3FC), Color(0xFF6366F1)],
  <Color>[Color(0xFFF9A8D4), Color(0xFFF43F5E)],
  <Color>[Color(0xFFFDE68A), Color(0xFFF59E0B)],
  <Color>[Color(0xFF86EFAC), Color(0xFF10B981)],
  <Color>[Color(0xFFC4B5FD), Color(0xFF8B5CF6)],
  <Color>[Color(0xFFCBD5E1), Color(0xFF64748B)],
];

class AppSettings {
  const AppSettings({
    this.lightMode = false,
    this.showDatePill = true,
    this.showSearch = true,
    this.wallpaperIndex = 0,
    this.customWallpaperUrl,
    this.wallpaperFit = WallpaperFit.cover,
    this.wallpaperBlur = 0,
    this.nickname = '管理员',
    this.avatarIndex = 0,
    this.avatarImage,
    this.searchEngine = 'bing',
  });

  final bool lightMode;
  final bool showDatePill;

  /// 顶栏搜索框开关。
  final bool showSearch;
  final int wallpaperIndex;

  /// 自定义壁纸：http(s) 链接或 data URL（本地上传）。
  final String? customWallpaperUrl;
  final WallpaperFit wallpaperFit;
  final double wallpaperBlur;
  final String nickname;
  final int avatarIndex;

  /// 自定义头像：http(s) 链接或 data URL（本地上传）。
  final String? avatarImage;

  /// 搜索出手的引擎：bing / baidu / google。
  final String searchEngine;

  AppSettings copyWith({
    bool? lightMode,
    bool? showDatePill,
    bool? showSearch,
    int? wallpaperIndex,
    String? customWallpaperUrl,
    bool clearCustomWallpaper = false,
    WallpaperFit? wallpaperFit,
    double? wallpaperBlur,
    String? nickname,
    int? avatarIndex,
    String? avatarImage,
    bool clearAvatarImage = false,
    String? searchEngine,
  }) {
    return AppSettings(
      lightMode: lightMode ?? this.lightMode,
      showDatePill: showDatePill ?? this.showDatePill,
      showSearch: showSearch ?? this.showSearch,
      wallpaperIndex: wallpaperIndex ?? this.wallpaperIndex,
      customWallpaperUrl: clearCustomWallpaper
          ? null
          : (customWallpaperUrl ?? this.customWallpaperUrl),
      wallpaperFit: wallpaperFit ?? this.wallpaperFit,
      wallpaperBlur: wallpaperBlur ?? this.wallpaperBlur,
      nickname: nickname ?? this.nickname,
      avatarIndex: avatarIndex ?? this.avatarIndex,
      avatarImage: clearAvatarImage ? null : (avatarImage ?? this.avatarImage),
      searchEngine: searchEngine ?? this.searchEngine,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'light_mode': lightMode,
    'show_date_pill': showDatePill,
    'show_search': showSearch,
    'wallpaper_index': wallpaperIndex,
    'custom_wallpaper_url': customWallpaperUrl,
    'wallpaper_fit': wallpaperFit.name,
    'wallpaper_blur': wallpaperBlur,
    'nickname': nickname,
    'avatar_index': avatarIndex,
    'avatar_image': avatarImage,
    'search_engine': searchEngine,
  };

  static AppSettings fromJson(Map<String, dynamic> json) {
    return AppSettings(
      lightMode: json['light_mode'] as bool? ?? false,
      showDatePill: json['show_date_pill'] as bool? ?? true,
      showSearch: json['show_search'] as bool? ?? true,
      wallpaperIndex: (json['wallpaper_index'] as num?)?.toInt() ?? 0,
      customWallpaperUrl: _relativeMedia(
        json['custom_wallpaper_url'] as String?,
      ),
      wallpaperFit: WallpaperFit.values.firstWhere(
        (WallpaperFit f) => f.name == json['wallpaper_fit'],
        orElse: () => WallpaperFit.cover,
      ),
      wallpaperBlur: (json['wallpaper_blur'] as num?)?.toDouble() ?? 0,
      nickname: json['nickname'] as String? ?? '管理员',
      avatarIndex: (json['avatar_index'] as num?)?.toInt() ?? 0,
      avatarImage: _relativeMedia(json['avatar_image'] as String?),
      searchEngine: json['search_engine'] as String? ?? 'bing',
    );
  }
}

/// 设置的服务端接口（预留）。
///
/// 约定的接口：
/// - `GET  {baseUrl}/settings?user_id={id}` → `AppSettings.toJson()`
/// - `PUT  {baseUrl}/settings`，body 为 `AppSettings.toJson()`
/// - 未登录（公共桌面）时 `user_id` 为空，服务端按全局默认设置返回。
abstract class SettingsApi {
  Future<AppSettings?> load();
  Future<void> save(AppSettings settings);
}

/// 设置仓库：UI 订阅它，改动后自动保存（合并 300ms 内的连续修改）。
class SettingsStore extends ChangeNotifier {
  SettingsStore({required this.api});

  final SettingsApi api;
  AppSettings _value = const AppSettings();
  Timer? _saveTimer;

  AppSettings get value => _value;

  Future<void> load() async {
    try {
      final AppSettings? remote = await api.load();
      if (remote != null) _value = remote;
    } finally {
      notifyListeners();
    }
  }

  void update(AppSettings next) {
    _value = next;
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 300), () {
      api.save(_value).catchError((Object _) {});
    });
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    super.dispose();
  }
}

/// 把 `data:image/...;base64,xxx` 解成字节；非法或非 data URL 返回 null。
Uint8List? decodeDataUrl(String value) {
  if (!value.startsWith('data:')) return null;
  try {
    final int comma = value.indexOf(',');
    if (comma < 0) return null;
    return base64Decode(value.substring(comma + 1));
  } catch (_) {
    return null;
  }
}
