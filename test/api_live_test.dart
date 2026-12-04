// 真实后端联调测试（默认跳过）。
//
// 先启动后端，再执行：
//   cd server && .venv/Scripts/python run.py
//   flutter test test/api_live_test.dart --dart-define=LIQUID_LIVE=1
//
// 只做“登录 → 拉桌面 → 改名 → 整份保存 → 重新拉取”的闭环，最后恢复原名。
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_app/data/api.dart';
import 'package:flutter_app/data/models.dart';
import 'package:flutter_app/data/repository.dart';
import 'package:flutter_app/data/sync.dart';

const String _enabled = String.fromEnvironment('LIQUID_LIVE');
const String _base = String.fromEnvironment(
  'LIQUID_LIVE_BASE',
  defaultValue: 'http://127.0.0.1:8123',
);

void main() {
  test(
    '真实后端：登录、加载桌面、改名保存并重新读取',
    () async {
      final ApiClient api = ApiClient(baseUrl: _base);
      final Map<String, dynamic> login = await api.login('admin', '123456');
      expect(login['token'], isA<String>());

      final DesktopRepository repo = DesktopRepository();
      final DesktopSync sync = DesktopSync(api: api, repo: repo);
      repo.addListener(sync.schedule);
      await sync.load('user');

      // 新库可能没有内容：先补一个图标，验证“保存后再读回”。
      bool created = false;
      if (repo.blocks.whereType<IconBlock>().isEmpty) {
        final IconBlock temp = IconBlock(
          id: 'icon-live-${DateTime.now().millisecondsSinceEpoch}',
          page: 0,
          x: 0,
          y: 0,
          item: DesktopItem(
            id: 'item-live-${DateTime.now().millisecondsSinceEpoch}',
            name: '联调站点',
          ),
        );
        repo.commitDrop(0, temp, <String, GridCell>{
          temp.id: const GridCell(0, 0),
        });
        await sync.flushNow();
        created = true;
      }
      expect(repo.blocks, isNotEmpty);

      final IconBlock block = repo.blocks
          .whereType<IconBlock>()
          .first;
      final String original = block.item.name;
      final String marker = '联调-${DateTime.now().millisecondsSinceEpoch}';

      block.item.name = marker;
      repo.touch();
      await sync.flushNow();

      final DesktopRepository reloaded = DesktopRepository();
      final DesktopSync again = DesktopSync(api: api, repo: reloaded);
      reloaded.addListener(again.schedule);
      await again.load('user');
      final IconBlock saved = reloaded.blocks
          .whereType<IconBlock>()
          .firstWhere((IconBlock item) => item.id == block.id);
      expect(saved.item.name, marker);

      // 恢复现场：改回原名；如果是测试临时加的块，再删掉
      if (created) {
        reloaded.removeBlock(saved);
      } else {
        saved.item.name = original;
      }
      reloaded.touch();
      await again.flushNow();

      await api.logout();
      sync.dispose();
      again.dispose();
    },
    skip: _enabled != '1'
        ? '需要真实后端：flutter test --dart-define=LIQUID_LIVE=1'
        : false,
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
