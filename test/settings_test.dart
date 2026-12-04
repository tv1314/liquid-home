import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/data/settings.dart';

class _RecordingApi implements SettingsApi {
  AppSettings? saved;
  AppSettings? initial;

  @override
  Future<AppSettings?> load() async => initial;

  @override
  Future<void> save(AppSettings settings) async => saved = settings;
}

void main() {
  test('设置可以序列化并原样反序列化', () {
    const AppSettings s = AppSettings(
      lightMode: true,
      showDatePill: false,
      wallpaperIndex: 2,
      customWallpaperUrl: 'https://example.com/a.jpg',
      wallpaperFit: WallpaperFit.tile,
      wallpaperBlur: 8,
      nickname: '阿飞',
      avatarIndex: 3,
      avatarImage: 'data:image/png;base64,AAAA',
      searchEngine: 'baidu',
    );

    final AppSettings back = AppSettings.fromJson(s.toJson());
    expect(back.lightMode, isTrue);
    expect(back.showDatePill, isFalse);
    expect(back.wallpaperIndex, 2);
    expect(back.customWallpaperUrl, 'https://example.com/a.jpg');
    expect(back.wallpaperFit, WallpaperFit.tile);
    expect(back.wallpaperBlur, 8);
    expect(back.nickname, '阿飞');
    expect(back.avatarIndex, 3);
    expect(back.avatarImage, 'data:image/png;base64,AAAA');
    expect(back.searchEngine, 'baidu');
  });

  test('SettingsStore 加载远端值并防抖保存', () async {
    final _RecordingApi api = _RecordingApi()
      ..initial = const AppSettings(lightMode: true);
    final SettingsStore store = SettingsStore(api: api);

    await store.load();
    expect(store.value.lightMode, isTrue);

    store.update(store.value.copyWith(showDatePill: false));
    expect(store.value.showDatePill, isFalse);

    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(api.saved?.showDatePill, isFalse);

    store.dispose();
  });
}
