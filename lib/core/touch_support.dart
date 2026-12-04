// 设备是否支持触摸输入：Web 按 navigator.maxTouchPoints / 指针媒体查询判断，
// 其它平台按移动端系统判断。
export 'touch_support_stub.dart'
    if (dart.library.js_interop) 'touch_support_web.dart';
