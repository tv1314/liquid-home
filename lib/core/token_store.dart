// 登录 token 的本地存储：Web 用 localStorage，其它平台退回内存（退出 App 即失效）。
export 'token_store_stub.dart'
    if (dart.library.js_interop) 'token_store_web.dart';
