import 'dart:async';

import 'api.dart';
import 'desktop_codec.dart';
import 'repository.dart';

/// 桌面持久化：加载远端快照 + 变更后防抖提交整份桌面。
///
/// 界面上所有改动（拖拽、改名、便签、页）最终都会走到 [DesktopRepository]，
/// 这里监听仓库变化后把整份快照 `PUT /api/desktop`，避免逐条接口的时序问题；
/// 服务端按“最后一次写入为准”覆盖保存。
class DesktopSync {
  DesktopSync({required this.api, required this.repo, this.onError});

  final ApiClient api;
  final DesktopRepository repo;
  final void Function(Object error)? onError;

  Timer? _timer;
  bool _applying = false;
  bool _dirty = false;
  int _revision = 0;

  /// 串行保存队列：同一时间只允许一个 PUT 在途，避免多笔改动拿到同一个
  /// base_revision 互相覆盖（图标批量迁移时尤其容易触发）。
  Future<void> _chain = Future<void>.value();

  /// 仓库每次 notify 后调用；400ms 内的连续操作合并成一次提交。
  void schedule() {
    if (_applying) return;
    _dirty = true;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 400), _flush);
  }

  /// 立即提交待保存的改动（切换桌面 / 退出登录前调用）。
  Future<void> flushNow() async {
    _timer?.cancel();
    _timer = null;
    await _flush();
    await _chain;
  }

  /// 拉取并替换指定作用域的桌面。
  Future<void> load(String scope) async {
    _timer?.cancel();
    _timer = null;
    _dirty = false;
    _applying = true;
    try {
      final Map<String, dynamic> json = await api.getJson(
        '/api/desktop',
        query: <String, String>{'scope': scope},
      );
      final RemoteDesktop remote = RemoteDesktop.fromJson(json);
      _revision = remote.revision;
      repo.replaceAll(
        pageCount: remote.pageCount,
        blocks: remote.blocks,
        notes: remote.notes,
        columns: remote.columns,
      );
    } finally {
      _applying = false;
    }
  }

  Future<void> _flush() {
    if (_applying) return Future<void>.value();
    final Future<void> next = _chain.then((_) async {
      if (!_dirty) return;
      _dirty = false;
      await _send();
    });
    _chain = next;
    return next;
  }

  Future<void> _send() async {
    final Map<String, dynamic> payload = <String, dynamic>{
      'columns': repo.columns,
      'pages': <Map<String, int>>[
        for (int i = 0; i < repo.pageCount; i++) <String, int>{'index': i},
      ],
      'blocks': <Map<String, dynamic>>[
        for (final block in repo.blocks) blockToJson(block),
      ],
      'notes': <Map<String, dynamic>>[
        for (final note in repo.notes) noteToJson(note),
      ],
      'base_revision': _revision,
    };
    try {
      final Map<String, dynamic> saved = await api.putJson(
        '/api/desktop',
        payload,
        query: <String, String>{'scope': api.scope},
      );
      final int? next = (saved['revision'] as num?)?.toInt();
      if (next != null) _revision = next;
    } catch (error) {
      onError?.call(error);
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
