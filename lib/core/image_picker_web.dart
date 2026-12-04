import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'picked_image.dart';

/// 弹系统文件选择器，读成字节返回；取消则返回 null。
Future<PickedImage?> pickImage() {
  final Completer<PickedImage?> completer = Completer<PickedImage?>();
  final web.HTMLInputElement input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/png,image/jpeg,image/webp';

  void finish(PickedImage? value) {
    input.remove();
    if (!completer.isCompleted) completer.complete(value);
  }

  input.addEventListener(
    'change',
    ((web.Event _) {
      final web.FileList? files = input.files;
      if (files == null || files.length == 0) {
        finish(null);
        return;
      }
      final web.File file = files.item(0)!;
      final web.FileReader reader = web.FileReader();
      reader.addEventListener(
        'loadend',
        ((web.Event _) {
          final JSAny? result = reader.result;
          if (result == null || !result.isA<JSString>()) {
            finish(null);
            return;
          }
          final String dataUrl = (result as JSString).toDart;
          final int comma = dataUrl.indexOf(',');
          if (comma < 0) {
            finish(null);
            return;
          }
          try {
            finish(
              PickedImage(
                bytes: base64Decode(dataUrl.substring(comma + 1)),
                name: file.name.isEmpty ? 'upload.png' : file.name,
              ),
            );
          } catch (_) {
            finish(null);
          }
        }).toJS,
      );
      reader.readAsDataURL(file);
    }).toJS,
  );

  // 部分浏览器要求 input 挂在 DOM 上才能弹出选择器。
  final web.HTMLElement? body = web.document.body;
  body?.appendChild(input);
  input.click();
  return completer.future;
}
