import 'package:web/web.dart' as web;

/// Web：token 存在 localStorage，刷新页面后保持登录。
class TokenStore {
  static const String _key = 'liquid.token';

  static Future<String?> read() async {
    try {
      return web.window.localStorage.getItem(_key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String token) async {
    try {
      web.window.localStorage.setItem(_key, token);
    } catch (_) {
      // 隐私模式禁写时忽略：本次会话内仍能正常使用。
    }
  }

  static Future<void> clear() async {
    try {
      web.window.localStorage.removeItem(_key);
    } catch (_) {
      // 同上。
    }
  }
}
