import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/glass.dart';
import '../../data/models.dart';
import 'web_embed.dart';

/// URL 快捷方式的「弹窗打开」：应用内 iframe。
Future<void> showUrlDialog(BuildContext context, DesktopItem item) async {
  final Size screen = MediaQuery.sizeOf(context);
  final double width = math.min(1080, screen.width * 0.92);
  final double height = math.min(720, screen.height * 0.82);

  await showGlassDialog<void>(
    context: context,
    maxWidth: width,
    builder: (BuildContext context) {
      return GlassPanel(
        radius: 30,
        padding: EdgeInsets.zero,
        child: SizedBox(
          width: width,
          height: height,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 12),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            item.url,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.inkFaint,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GlassPill(
                      height: 30,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      onTap: () async {
                        final Uri uri = Uri.parse(item.url);
                        if (await canLaunchUrl(uri)) {
                          await launchUrl(
                            uri,
                            mode: LaunchMode.externalApplication,
                          );
                        }
                      },
                      child: Text(
                        '新窗口打开',
                        style: TextStyle(
                          color: AppColors.inkSoft,
                          fontSize: 11,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GlassIconButton(
                      icon: Icons.close_rounded,
                      size: 30,
                      iconSize: 14,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Container(height: 1, color: AppColors.stroke),
              Expanded(
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(30),
                  ),
                  child: Container(
                    color: const Color(0xFF0A0D18),
                    child: buildWebEmbed(item.url),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
