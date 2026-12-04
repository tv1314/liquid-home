import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_app/data/api.dart';
import 'package:flutter_app/data/repository.dart';
import 'package:flutter_app/data/sync.dart';

Map<String, dynamic> desktopJson({required int revision}) => <String, dynamic>{
  'scope': 'user',
  'columns': 12,
  'revision': revision,
  'pages': <Map<String, int>>[<String, int>{'index': 0}],
  'blocks': <Map<String, dynamic>>[],
  'notes': <Map<String, dynamic>>[],
  'updated_at': '2026-12-04T00:00:00Z',
};

http.Response jsonResponse(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('保存携带 base_revision，并采用服务端返回的新版本号', () async {
    final List<Object?> baseRevisions = <Object?>[];
    int revision = 7;
    final MockClient client = MockClient((http.Request request) async {
      if (request.method == 'GET') {
        return jsonResponse(desktopJson(revision: revision));
      }
      final Map<String, dynamic> body =
          jsonDecode(request.body) as Map<String, dynamic>;
      baseRevisions.add(body['base_revision']);
      revision += 1;
      return jsonResponse(desktopJson(revision: revision));
    });

    final ApiClient api = ApiClient(
      client: client,
      token: 't',
      user: <String, dynamic>{'role': 'admin'},
      baseUrl: 'http://127.0.0.1:8000',
    );
    final DesktopRepository repo = DesktopRepository();
    final DesktopSync sync = DesktopSync(api: api, repo: repo);
    repo.addListener(sync.schedule);

    await sync.load('user');
    repo.touch();
    await sync.flushNow();
    repo.touch();
    await sync.flushNow();

    expect(baseRevisions, <Object?>[7, 8]);
    sync.dispose();
  });

  test('版本冲突时把 409 抛给界面处理', () async {
    final MockClient client = MockClient((http.Request request) async {
      if (request.method == 'GET') {
        return jsonResponse(desktopJson(revision: 3));
      }
      return jsonResponse(<String, dynamic>{
        'error': <String, String>{'code': 'conflict', 'message': '已在别处更新'},
      }, 409);
    });

    final ApiClient api = ApiClient(
      client: client,
      token: 't',
      user: <String, dynamic>{'role': 'admin'},
      baseUrl: 'http://127.0.0.1:8000',
    );
    final DesktopRepository repo = DesktopRepository();
    Object? reported;
    final DesktopSync sync = DesktopSync(
      api: api,
      repo: repo,
      onError: (Object error) => reported = error,
    );
    repo.addListener(sync.schedule);

    await sync.load('user');
    repo.touch();
    await sync.flushNow();

    expect(reported, isA<ApiException>());
    expect((reported! as ApiException).status, 409);
    sync.dispose();
  });
}
