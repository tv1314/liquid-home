import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:http/http.dart' as http;

import '../core/token_store.dart';
import 'settings.dart';

/// 后端返回的错误：`{"error": {"code": "...", "message": "..."}}`。
class ApiException implements Exception {
  ApiException(this.status, this.code, this.message);

  final int status;
  final String code;
  final String message;

  bool get isUnauthorized => status == 401;
  bool get isForbidden => status == 403;

  factory ApiException.fromResponse(int status, String body) {
    try {
      final Object? decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is Map) {
        final Map<Object?, Object?> error = decoded['error'] as Map<Object?, Object?>;
        return ApiException(
          status,
          '${error['code'] ?? 'error'}',
          '${error['message'] ?? '请求失败'}',
        );
      }
    } catch (_) {
      // 非 JSON 响应走下面的兜底。
    }
    return ApiException(status, 'error', body.isEmpty ? 'HTTP $status' : body);
  }

  @override
  String toString() => message;
}

/// 与后端通信的入口：登录态、当前桌面作用域、JSON 请求与图片上传。
///
/// 默认情况下 Web 端直接访问同源的 `/api`（后端同时托管 `build/web`）。
/// 用 `flutter run` / 非 Web 平台调试时可用编译参数指定后端：
/// `--dart-define=LIQUID_API_BASE=http://127.0.0.1:8123`
class ApiClient {
  ApiClient({
    http.Client? client,
    String? token,
    this.user,
    this.baseUrl,
  }) : _client = client ?? http.Client(),
       _token = token {
    if (token != null) scope = 'user';
  }

  static const Duration _timeout = Duration(seconds: 20);

  final http.Client _client;

  /// 为空时按平台取默认地址（Web 同源，其它平台本机 8000）。
  final String? baseUrl;

  final Completer<void> _ready = Completer<void>();

  String? _token;

  /// 当前登录用户（未登录为 null），字段同 `GET /api/auth/me`。
  Map<String, dynamic>? user;

  /// `user` 或 `public`：由界面上的「公共桌面 / 用户桌面」切换决定。
  String scope = 'public';

  /// 启动时读取本地 token 并校验，`DesktopScreen` 等它完成后才开始拉数据。
  Future<void> get ready => _ready.future;

  bool get loggedIn => _token != null;

  bool get isAdmin => user?['role'] == 'admin';

  Future<void> init() async {
    try {
      final String? saved = await TokenStore.read();
      if (saved != null && saved.isNotEmpty) {
        _token = saved;
        try {
          user = await getJson('/api/auth/me');
          scope = 'user';
        } catch (_) {
          await _clearSession();
        }
      }
    } finally {
      if (!_ready.isCompleted) _ready.complete();
    }
  }

  Future<Map<String, dynamic>> login(String username, String password) async {
    final Map<String, dynamic> result = await postJson(
      '/api/auth/login',
      <String, dynamic>{'username': username, 'password': password},
    );
    _token = result['token'] as String?;
    final Object? rawUser = result['user'];
    user = rawUser is Map ? Map<String, dynamic>.from(rawUser) : null;
    scope = 'user';
    if (_token != null) await TokenStore.write(_token!);
    return result;
  }

  /// 修改登录账号 / 密码（需要当前密码），成功后更新本地 user。
  Future<Map<String, dynamic>> updateAccount({
    String? username,
    String? password,
    required String currentPassword,
  }) async {
    final Map<String, dynamic> result = await putJson(
      '/api/auth/account',
      <String, dynamic>{
        'username': ?username,
        'password': ?password,
        'current_password': currentPassword,
      },
    );
    user = result;
    return result;
  }

  Future<void> logout() async {
    if (_token != null) {
      try {
        await postJson('/api/auth/logout', const <String, dynamic>{});
      } catch (_) {
        // 网络失败也要让本地退出，服务端会话过期后自动失效。
      }
    }
    await _clearSession();
  }

  Future<void> _clearSession() async {
    _token = null;
    user = null;
    scope = 'public';
    await TokenStore.clear();
  }

  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, String>? query,
  }) async {
    final http.Response response = await _client
        .get(_uri(path, query), headers: _headers)
        .timeout(_timeout);
    return _decode(response);
  }

  Future<Map<String, dynamic>> postJson(
    String path,
    Object? body, {
    Map<String, String>? query,
  }) async {
    final http.Response response = await _client
        .post(
          _uri(path, query),
          headers: <String, String>{
            ..._headers,
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: jsonEncode(body),
        )
        .timeout(_timeout);
    return _decode(response);
  }

  Future<Map<String, dynamic>> deleteJson(
    String path, {
    Map<String, String>? query,
  }) async {
    final http.Response response = await _client
        .delete(_uri(path, query), headers: _headers)
        .timeout(_timeout);
    return _decode(response);
  }

  Future<Map<String, dynamic>> putJson(
    String path,
    Object? body, {
    Map<String, String>? query,
  }) async {
    final http.Response response = await _client
        .put(
          _uri(path, query),
          headers: <String, String>{
            ..._headers,
            'Content-Type': 'application/json; charset=utf-8',
          },
          body: jsonEncode(body),
        )
        .timeout(_timeout);
    return _decode(response);
  }

  /// 当前登录账号的搜索记录（按最近使用排序）。
  Future<List<SearchHistoryEntry>> searchHistory({int limit = 10}) async {
    final Map<String, dynamic> json = await getJson(
      '/api/search-history',
      query: <String, String>{'limit': '$limit'},
    );
    final List<Object?> raw =
        (json['items'] as List<Object?>?) ?? const <Object?>[];
    return <SearchHistoryEntry>[
      for (final Object? item in raw)
        if (item is Map) SearchHistoryEntry.fromJson(item),
    ];
  }

  Future<void> addSearchHistory(String query) async {
    await postJson('/api/search-history', <String, dynamic>{'query': query});
  }

  Future<void> deleteSearchHistory(String query) async {
    await deleteJson(
      '/api/search-history',
      query: <String, String>{'query': query},
    );
  }

  Future<void> clearSearchHistory() async {
    await deleteJson('/api/search-history');
  }

  /// 让后端抓取网站 favicon 并保存到 upload 目录，返回本地 URL。
  Future<Map<String, dynamic>> fetchIcon(String url) {
    return postJson('/api/icons', <String, dynamic>{'url': url});
  }

  /// 上传头像 / 壁纸，返回 `{url, width, height}`。
  Future<Map<String, dynamic>> upload({
    required String purpose,
    required Uint8List bytes,
    required String filename,
  }) async {
    final http.MultipartRequest request = http.MultipartRequest(
      'POST',
      _uri('/api/uploads'),
    );
    request.headers.addAll(_headers);
    request.fields['purpose'] = purpose;
    request.fields['scope'] = scope;
    request.files.add(
      http.MultipartFile.fromBytes('file', bytes, filename: filename),
    );
    final http.StreamedResponse streamed = await request
        .send()
        .timeout(const Duration(seconds: 60));
    final http.Response response = await http.Response.fromStream(streamed);
    return _decode(response);
  }

  Map<String, String> get _headers => <String, String>{
    'Accept': 'application/json',
    if (_token != null) 'Authorization': 'Bearer $_token',
  };

  Uri _uri(String path, [Map<String, String>? query]) {
    const String override = String.fromEnvironment('LIQUID_API_BASE');
    final Uri base = baseUrl != null
        ? Uri.parse(baseUrl!)
        : override.isNotEmpty
        ? Uri.parse(override)
        : (kIsWeb ? Uri.base : Uri.parse('http://127.0.0.1:8000'));
    final Uri uri = base.resolve(path);
    if (query == null || query.isEmpty) return uri;
    return uri.replace(
      queryParameters: <String, String>{...uri.queryParameters, ...query},
    );
  }

  Map<String, dynamic> _decode(http.Response response) {
    final String body = response.bodyBytes.isEmpty
        ? ''
        : utf8.decode(response.bodyBytes, allowMalformed: true);
    if (response.statusCode >= 400) {
      throw ApiException.fromResponse(response.statusCode, body);
    }
    if (body.isEmpty) return <String, dynamic>{};
    final Object? decoded = jsonDecode(body);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
    return <String, dynamic>{'data': decoded};
  }
}

/// `SettingsApi` 的 HTTP 实现：读写当前作用域的设置。
class HttpSettingsApi implements SettingsApi {
  HttpSettingsApi(this.api);

  final ApiClient api;

  @override
  Future<AppSettings?> load() async {
    try {
      final Map<String, dynamic> json = await api.getJson(
        '/api/settings',
        query: <String, String>{'scope': api.loggedIn ? api.scope : 'public'},
      );
      return AppSettings.fromJson(json);
    } catch (_) {
      // 后端不可用/未登录时保持本地默认值，界面仍然可用。
      return null;
    }
  }

  @override
  Future<void> save(AppSettings settings) async {
    if (!api.loggedIn) return;
    try {
      await api.putJson(
        '/api/settings',
        settings.toJson(),
        query: <String, String>{'scope': api.scope},
      );
    } catch (_) {
      // 设置保存在后台静默失败：下一次改动会再次提交。
    }
  }
}


/// 一条搜索记录（按登录账号存）。
class SearchHistoryEntry {
  const SearchHistoryEntry({
    required this.query,
    required this.hits,
    required this.lastUsedAt,
  });

  final String query;
  final int hits;
  final String lastUsedAt;

  static SearchHistoryEntry fromJson(Map<dynamic, dynamic> json) {
    return SearchHistoryEntry(
      query: '${json['query'] ?? ''}',
      hits: (json['hits'] as num?)?.toInt() ?? 1,
      lastUsedAt: '${json['last_used_at'] ?? ''}',
    );
  }
}
