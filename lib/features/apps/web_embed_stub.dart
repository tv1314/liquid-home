import 'package:material_ui/material_ui.dart';

/// 非 Web 平台（含 widget 测试）的占位实现。
Widget buildWebEmbed(String url) {
  return Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(
            Icons.public_off_rounded,
            size: 28,
            color: Color(0x8AF6F8FF),
          ),
          const SizedBox(height: 12),
          Text(
            '当前平台不支持内嵌网页\n$url',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Color(0xC7F6F8FF),
              fontSize: 12,
              height: 1.6,
            ),
          ),
        ],
      ),
    ),
  );
}
