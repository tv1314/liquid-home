import 'dart:typed_data';

/// 用户选中的图片：原始字节 + 文件名，交给后端上传。
class PickedImage {
  PickedImage({required this.bytes, required this.name});

  final Uint8List bytes;
  final String name;
}
