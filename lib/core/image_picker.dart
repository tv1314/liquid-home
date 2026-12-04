// 选择图片（Web 用文件选择器；其它平台暂不支持）。
export 'picked_image.dart';
export 'image_picker_stub.dart'
    if (dart.library.js_interop) 'image_picker_web.dart';
