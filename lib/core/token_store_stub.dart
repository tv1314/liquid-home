/// 非 Web 平台：token 只保存在内存里，重启 App 需要重新登录。
class TokenStore {
  static String? _token;

  static Future<String?> read() async => _token;

  static Future<void> write(String token) async => _token = token;

  static Future<void> clear() async => _token = null;
}
