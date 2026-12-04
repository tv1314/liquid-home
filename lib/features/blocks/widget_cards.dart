import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/glass.dart';
import '../../data/api.dart';
import '../../data/models.dart';
import '../../data/weather.dart';

/// 卡片按格数自适应的版式（对齐 iOS 小组件的紧凑层级）。
enum CardFit { tiny, wide, square, large }

CardFit cardFit(int w, int h) {
  if (w <= 1 && h <= 1) return CardFit.tiny;
  if (h <= 1) return CardFit.wide;
  if (w >= 4 || h >= 3) return CardFit.large;
  return CardFit.square;
}

/// 卡片分发。
class WidgetCardView extends StatelessWidget {
  const WidgetCardView({
    super.key,
    required this.block,
    required this.scale,
    required this.allItems,
    required this.onOpen,
  });

  final WidgetBlock block;
  final double scale;
  final List<DesktopItem> allItems;
  final void Function(DesktopItem item) onOpen;

  @override
  Widget build(BuildContext context) {
    final CardFit fit = cardFit(block.w, block.h);
    final Widget child = switch (block.type) {
      WidgetType.clock => ClockCard(scale: scale, fit: fit),
      WidgetType.weather => WeatherCard(
        scale: scale,
        fit: fit,
        city: block.config['city'] ?? '上海',
      ),
      WidgetType.calendar => CalendarCard(
        scale: scale,
        fit: fit,
        tall: block.h >= 3,
      ),
      WidgetType.news => _PlaceholderCard(
        scale: scale,
        icon: Icons.newspaper_rounded,
        title: '新闻热点',
        subtitle: '后期接入',
      ),
    };

    // 1×1 留白要更小，不然内容被挤没。
    final double inset = (fit == CardFit.tiny ? 7 : 12) * scale;
    return GlassPanel(
      radius: fit == CardFit.tiny ? 22 : 28,
      // 试探效果：去掉毛玻璃、透明底、无边框无阴影，只留内容。
      blur: 0,
      tint: Colors.transparent,
      border: false,
      shadow: false,
      padding: EdgeInsets.all(inset.clamp(8.0, 22.0)),
      child: child,
    );
  }
}

class _PlaceholderCard extends StatelessWidget {
  const _PlaceholderCard({
    required this.scale,
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final double scale;
  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, color: AppColors.inkFaint, size: 22 * scale),
          const SizedBox(height: 6),
          Text(
            title,
            style: TextStyle(
              color: AppColors.inkSoft,
              fontSize: 13 * scale,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            subtitle,
            style: TextStyle(color: AppColors.inkFaint, fontSize: 10 * scale),
          ),
        ],
      ),
    );
  }
}

const List<String> _weekdays = <String>[
  '星期一',
  '星期二',
  '星期三',
  '星期四',
  '星期五',
  '星期六',
  '星期日',
];

class ClockCard extends StatefulWidget {
  const ClockCard({super.key, required this.scale, required this.fit});

  final double scale;
  final CardFit fit;

  @override
  State<ClockCard> createState() => _ClockCardState();
}

class _ClockCardState extends State<ClockCard> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final DateTime now = DateTime.now();
    final String hh = now.hour.toString().padLeft(2, '0');
    final String mm = now.minute.toString().padLeft(2, '0');
    final String ss = now.second.toString().padLeft(2, '0');
    final String weekday = _weekdays[now.weekday - 1];
    final bool tiny = widget.fit == CardFit.tiny;
    final bool wide = widget.fit == CardFit.wide;
    final bool large = widget.fit == CardFit.large;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        // 字号直接吃满可用空间，避免小卡里一大片留白。
        // 字号跟着格子尺寸等比放大：2K / 4K 下不能被固定上限卡住。
        final double timeSize = tiny
            ? (c.maxWidth * 0.42).clamp(16.0, 110.0)
            : wide
            ? (c.maxHeight * 0.62).clamp(18.0, 96.0)
            : (c.maxWidth * 0.4).clamp(26.0, 110.0);
        final double subSize = tiny
            ? (timeSize * 0.32).clamp(8.0, 34.0)
            : wide
            ? (c.maxHeight * 0.2).clamp(9.0, 40.0)
            : (timeSize * 0.29).clamp(9.0, 42.0);

        final Widget time = Text(
          '$hh:$mm',
          maxLines: 1,
          style: TextStyle(
            color: AppColors.ink,
            fontSize: timeSize,
            fontWeight: FontWeight.w600,
            letterSpacing: -1.2,
            height: 1,
            fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
          ),
        );
        final Widget date = Text(
          tiny ? '12/31' : '12月31日',
          maxLines: 1,
          style: TextStyle(
            color: AppColors.inkFaint,
            fontSize: subSize,
            letterSpacing: 0.2,
          ),
        );

        final Widget content;
        if (tiny) {
          content = Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[time, const SizedBox(height: 2), date],
          );
        } else if (wide) {
          final bool short = c.maxHeight < 56;
          content = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: <Widget>[
                      time,
                      const SizedBox(width: 5),
                      Text(
                        ss,
                        style: TextStyle(
                          color: AppColors.inkFaint,
                          fontSize: timeSize * 0.32,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (short)
                    Text(
                      '12/31 ${weekday.substring(1)}',
                      maxLines: 1,
                      style: TextStyle(
                        color: AppColors.inkFaint,
                        fontSize: subSize,
                      ),
                    )
                  else ...<Widget>[
                    date,
                    const SizedBox(height: 4),
                    Text(
                      weekday,
                      maxLines: 1,
                      style: TextStyle(
                        color: AppColors.inkSoft,
                        fontSize: subSize,
                      ),
                    ),
                  ],
                ],
              ),
            ],
          );
        } else {
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: large
                ? MainAxisAlignment.center
                : MainAxisAlignment.center,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: <Widget>[
                  time,
                  const SizedBox(width: 6),
                  Text(
                    ss,
                    style: TextStyle(
                      color: AppColors.inkFaint,
                      fontSize: timeSize * 0.32,
                      fontWeight: FontWeight.w500,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '$weekday · 12月31日',
                maxLines: 1,
                style: TextStyle(
                  color: AppColors.inkFaint,
                  fontSize: subSize * 1.15,
                ),
              ),
              if (large) ...<Widget>[
                const SizedBox(height: 10),
                SizedBox(
                  width: c.maxWidth * 0.6,
                  child: Divider(color: AppColors.stroke, height: 1),
                ),
                const SizedBox(height: 10),
                Text(
                  '今天是 ${now.year} 年的第 ${_dayOfYear(now)} 天',
                  maxLines: 1,
                  style: TextStyle(
                    color: AppColors.inkSoft,
                    fontSize: subSize * 1.05,
                  ),
                ),
              ],
            ],
          );
        }

        // wide 分支里有 Flexible，必须直接给有限宽度，不能塞进 FittedBox。
        if (wide) return content;
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: tiny ? Alignment.center : Alignment.centerLeft,
          child: content,
        );
      },
    );
  }
}

int _dayOfYear(DateTime d) {
  int n = d.day;
  for (int m = 1; m < d.month; m++) {
    n += DateUtils.getDaysInMonth(d.year, m);
  }
  return n;
}

class WeatherCard extends StatefulWidget {
  const WeatherCard({
    super.key,
    required this.scale,
    required this.city,
    required this.fit,
  });

  final double scale;
  final String city;
  final CardFit fit;

  @override
  State<WeatherCard> createState() => _WeatherCardState();
}

class _WeatherCardState extends State<WeatherCard> {
  WeatherData? _data;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _data = WeatherService.cached(widget.city);
    _refresh();
    _timer = Timer.periodic(
      const Duration(minutes: 10),
      (_) => _refresh(),
    );
  }

  @override
  void didUpdateWidget(covariant WeatherCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.city != widget.city) {
      _data = WeatherService.cached(widget.city);
      _refresh();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    final WeatherData? data = await WeatherService.load(widget.city);
    if (!mounted || data == null) return;
    setState(() => _data = data);
  }

  @override
  Widget build(BuildContext context) {
    final bool tiny = widget.fit == CardFit.tiny;
    final bool wide = widget.fit == CardFit.wide;
    final bool large = widget.fit == CardFit.large;

    final WeatherData? data = _data;
    final ({String label, IconData icon, Color color}) visual = weatherVisual(
      data?.code ?? 3,
      data?.isDay ?? true,
    );
    final List<WeatherHour> hours = data?.hourly ?? const <WeatherHour>[];
    final String tempText = data == null ? '--' : '${data.temperature.round()}';
    final String conditionText = data == null
        ? '正在获取天气…'
        : '${visual.label} · 最高 ${data.high?.round() ?? '--'}° '
              '最低 ${data.low?.round() ?? '--'}°';

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        final double tempSize = tiny
            ? (c.maxWidth * 0.54).clamp(18.0, 110.0)
            : wide
            ? (c.maxHeight * 0.62).clamp(20.0, 88.0)
            : large
            ? (c.maxHeight * 0.44).clamp(28.0, 88.0)
            : (c.maxWidth * 0.34).clamp(24.0, 96.0);
        final double iconSize = (tempSize * 0.76).clamp(16.0, 72.0);
        final double sub = tiny
            ? (tempSize * 0.22).clamp(7.0, 24.0)
            : (tempSize * 0.3).clamp(9.0, 34.0);

        final Widget icon = Icon(
          visual.icon,
          key: const ValueKey<String>('weather-icon'),
          color: visual.color,
          size: iconSize,
        );
        final Widget temp = Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              tempText,
              key: const ValueKey<String>('weather-temp'),
              style: TextStyle(
                color: AppColors.ink,
                fontSize: tempSize,
                fontWeight: FontWeight.w300,
                height: 1,
                letterSpacing: -2,
              ),
            ),
            Text(
              '°',
              style: TextStyle(
                color: AppColors.inkSoft,
                fontSize: tempSize * 0.5,
              ),
            ),
          ],
        );
        final Widget cityRow = Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.location_on_rounded,
              size: sub,
              color: AppColors.inkFaint,
            ),
            const SizedBox(width: 2),
            Text(
              widget.city,
              style: TextStyle(color: AppColors.inkFaint, fontSize: sub),
            ),
          ],
        );
        final Widget condition = Text(
          conditionText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: AppColors.inkFaint, fontSize: sub),
        );

        final Widget content;
        if (tiny) {
          content = SizedBox(
            width: c.maxWidth,
            height: c.maxHeight,
            child: Stack(
              children: <Widget>[
                Align(alignment: Alignment.topLeft, child: cityRow),
                Align(
                  alignment: Alignment.topRight,
                  child: Transform.translate(
                    offset: Offset(0, -iconSize * 0.08),
                    child: icon,
                  ),
                ),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: temp,
                  ),
                ),
              ],
            ),
          );
        } else if (wide) {
          content = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              icon,
              const SizedBox(width: 6),
              temp,
              const SizedBox(width: 6),
              Expanded(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      cityRow,
                      const SizedBox(height: 3),
                      condition,
                    ],
                  ),
                ),
              ),
            ],
          );
        } else if (large) {
          content = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    cityRow,
                    const SizedBox(height: 8),
                    temp,
                    const SizedBox(height: 8),
                    condition,
                  ],
                ),
              ),
              SizedBox(
                height: c.maxHeight * 0.7,
                child: VerticalDivider(color: AppColors.stroke, width: 1),
              ),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (int i = 0; i < 3; i++)
                      Padding(
                        padding: EdgeInsets.symmetric(vertical: sub * 0.35),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            SizedBox(
                              width: sub * 3,
                              child: Text(
                                i == 0
                                    ? '现在'
                                    : i < hours.length
                                    ? '${hours[i].time.hour}时'
                                    : '--',
                                style: TextStyle(
                                  color: AppColors.inkFaint,
                                  fontSize: sub,
                                ),
                              ),
                            ),
                            Icon(
                              i < hours.length
                                  ? weatherVisual(
                                      hours[i].code,
                                      data?.isDay ?? true,
                                    ).icon
                                  : visual.icon,
                              size: sub * 1.4,
                              color: i < hours.length
                                  ? weatherVisual(
                                      hours[i].code,
                                      data?.isDay ?? true,
                                    ).color
                                  : visual.color,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              i < hours.length
                                  ? '${hours[i].temperature.round()}°'
                                  : '--',
                              style: TextStyle(
                                color: AppColors.inkSoft,
                                fontSize: sub * 1.15,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          );
        } else {
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              cityRow,
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[temp, const SizedBox(width: 12), icon],
              ),
              const SizedBox(height: 10),
              condition,
            ],
          );
        }

        // wide / large 里有 Expanded，必须用 LayoutBuilder 给的有限宽度直接布局。
        if (wide || large) return content;
        return FittedBox(
          fit: BoxFit.scaleDown,
          alignment: tiny ? Alignment.topLeft : Alignment.centerLeft,
          child: content,
        );
      },
    );
  }
}

class CalendarCard extends StatefulWidget {
  const CalendarCard({
    super.key,
    required this.scale,
    required this.fit,
    required this.tall,
  });

  final double scale;
  final CardFit fit;
  final bool tall;

  @override
  State<CalendarCard> createState() => _CalendarCardState();
}

class _CalendarCardState extends State<CalendarCard> {
  late DateTime _month = DateTime(2026, 12);

  @override
  Widget build(BuildContext context) {
    final DateTime today = DateTime(2026, 12, 31);
    final int days = DateUtils.getDaysInMonth(_month.year, _month.month);
    final int leading = DateTime(_month.year, _month.month, 1).weekday - 1;
    final List<DateTime?> cells = <DateTime?>[
      for (int i = 0; i < leading; i++) null,
      for (int d = 1; d <= days; d++) DateTime(_month.year, _month.month, d),
    ];
    final bool tiny = widget.fit == CardFit.tiny;
    final bool wide = widget.fit == CardFit.wide;
    final bool large = widget.fit == CardFit.large;

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints c) {
        if (tiny) {
          final double number = (c.maxWidth * 0.62).clamp(26.0, 120.0);
          return FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '${today.day}',
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: number,
                    fontWeight: FontWeight.w600,
                    height: 1,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '${today.month}月 ${_weekdays[today.weekday - 1]}',
                  maxLines: 1,
                  style: TextStyle(
                    color: AppColors.inkFaint,
                    fontSize: (number * 0.26).clamp(8.0, 34.0),
                  ),
                ),
              ],
            ),
          );
        }

        if (wide) {
          final double number = (c.maxHeight * 0.72).clamp(26.0, 104.0);
          final double sub = (c.maxHeight * 0.26).clamp(10.0, 40.0);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Text(
                '${today.day}',
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: number,
                  fontWeight: FontWeight.w600,
                  height: 1,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                // 缩放而不是省略，保证「星期」完整可读。
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '${today.month} 月 · ${_weekdays[today.weekday - 1]}',
                        maxLines: 1,
                        style: TextStyle(
                          color: AppColors.inkSoft,
                          fontSize: sub,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '今天',
                        style: TextStyle(
                          color: AppColors.accent,
                          fontSize: sub * 0.85,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                // 用 Align 把年份/月份真正贴到右边缘。
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '${today.year}',
                          style: TextStyle(
                            color: AppColors.inkFaint,
                            fontSize: sub * 0.9,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${today.month} 月',
                          style: TextStyle(
                            color: AppColors.inkSoft,
                            fontSize: sub,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        final bool showEvents = large && widget.tall && c.maxHeight > 210;
        // 月历标题也跟着卡片尺寸走，2K 下不会被 11px 卡住。
        final double labelSize = (c.maxWidth * 0.06).clamp(7.5, 22.0);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.calendar_month_rounded,
                  size: labelSize + 2,
                  color: AppColors.inkSoft,
                ),
                const SizedBox(width: 6),
                Expanded(
                  // 缩放而不是省略，保证「X 月」完整显示。
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '${_month.year} 年 ${_month.month} 月',
                      maxLines: 1,
                      style: TextStyle(
                        color: AppColors.ink,
                        fontSize: labelSize + 2,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                _MonthStep(
                  icon: Icons.chevron_left_rounded,
                  onTap: () => setState(() {
                    _month = DateTime(_month.year, _month.month - 1);
                  }),
                ),
                _MonthStep(
                  icon: Icons.chevron_right_rounded,
                  onTap: () => setState(() {
                    _month = DateTime(_month.year, _month.month + 1);
                  }),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: <String>['一', '二', '三', '四', '五', '六', '日']
                  .map(
                    (String d) => Expanded(
                      child: Center(
                        child: Text(
                          d,
                          style: TextStyle(
                            color: AppColors.inkFaint,
                            fontSize: labelSize,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 2),
            Expanded(
              // 按实际周数把网格铺满剩余高度，不再固定在 6 行 × 固定行高。
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints gc) {
                  final int weeks = ((cells.length + 6) ~/ 7);
                  final double rowH = (gc.maxHeight / weeks).clamp(8.0, 240.0);
                  final double cellW = gc.maxWidth / 7;
                  final double dot = math.min(rowH * 0.8, cellW * 0.9);
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      for (int r = 0; r < weeks; r++)
                        SizedBox(
                          height: rowH,
                          child: Row(
                            children: <Widget>[
                              for (int col = 0; col < 7; col++)
                                Expanded(
                                  child: () {
                                    final int index = r * 7 + col;
                                    final DateTime? date = index < cells.length
                                        ? cells[index]
                                        : null;
                                    if (date == null) {
                                      return const SizedBox.shrink();
                                    }
                                    final bool isToday = DateUtils.isSameDay(
                                      date,
                                      today,
                                    );
                                    return Center(
                                      child: Container(
                                        width: dot,
                                        height: dot,
                                        alignment: Alignment.center,
                                        decoration: isToday
                                            ? const BoxDecoration(
                                                color: AppColors.accent,
                                                shape: BoxShape.circle,
                                              )
                                            : null,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            '${date.day}',
                                            style: TextStyle(
                                              color: isToday
                                                  ? Colors.white
                                                  : (date.weekday >= 6
                                                        ? AppColors.inkFaint
                                                        : AppColors.inkSoft),
                                              fontSize: rowH * 0.42,
                                              fontWeight: isToday
                                                  ? FontWeight.w600
                                                  : FontWeight.w400,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }(),
                                ),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            if (showEvents) ...<Widget>[
              const SizedBox(height: 4),
              _EventRow(
                color: const Color(0xFF5B6CFF),
                time: '10:00',
                title: '例会 · 项目同步',
                scale: widget.scale,
              ),
              const SizedBox(height: 3),
              _EventRow(
                color: const Color(0xFFFF9F0A),
                time: '15:30',
                title: '体检预约',
                scale: widget.scale,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _MonthStep extends StatelessWidget {
  const _MonthStep({required this.icon, required this.onTap});

  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Icon(icon, size: 16, color: AppColors.inkFaint),
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  const _EventRow({
    required this.color,
    required this.time,
    required this.title,
    required this.scale,
  });

  final Color color;
  final String time;
  final String title;
  final double scale;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Container(
          width: 3,
          height: 12 * scale,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(
          time,
          style: TextStyle(color: AppColors.inkFaint, fontSize: 10 * scale),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: AppColors.inkSoft, fontSize: 10.5 * scale),
          ),
        ),
      ],
    );
  }
}

/// 顶栏正中的搜索胶囊：高度和管理员按钮一致（38px）。
///
/// 输入时优先匹配桌面图标，没匹配到就用默认搜索引擎打开。
class SearchPill extends StatefulWidget {
  const SearchPill({
    super.key,
    required this.items,
    required this.onOpen,
    this.engine = 'bing',
    this.width = 300,
    this.compact = false,
    this.api,
  });

  final List<DesktopItem> items;
  final void Function(DesktopItem item) onOpen;
  final String engine;
  final double width;
  final bool compact;

  /// 登录后传入；为 null 时不显示搜索记录，也不落库。
  final ApiClient? api;

  @override
  State<SearchPill> createState() => _SearchPillState();
}

class _SearchPillState extends State<SearchPill> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  OverlayEntry? _entry;
  String _query = '';
  List<SearchHistoryEntry> _history = const <SearchHistoryEntry>[];
  int _historyLoadId = 0;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() {
    if (_focus.hasFocus &&
        _controller.text.trim().isEmpty &&
        widget.api != null) {
      _loadHistory(show: true);
    }
  }

  @override
  void dispose() {
    _hideOverlay();
    _focus.removeListener(_onFocus);
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _hideOverlay() {
    _entry?.remove();
    _entry = null;
  }

  List<DesktopItem> get _results {
    if (_query.trim().isEmpty) return const <DesktopItem>[];
    final String q = _query.trim().toLowerCase();
    return widget.items
        .where((DesktopItem i) => i.name.toLowerCase().contains(q))
        .take(6)
        .toList();
  }

  void _onChanged(String value) {
    setState(() => _query = value);
    _hideOverlay();
    if (value.trim().isEmpty) {
      _loadHistory(show: true);
      return;
    }
    _showResults();
  }

  Future<void> _loadHistory({bool show = false}) async {
    final ApiClient? api = widget.api;
    if (api == null) return;
    final int id = ++_historyLoadId;
    try {
      final List<SearchHistoryEntry> items = await api.searchHistory();
      if (!mounted || id != _historyLoadId) return;
      setState(() => _history = items);
      if (show &&
          _focus.hasFocus &&
          _controller.text.trim().isEmpty &&
          items.isNotEmpty) {
        _showHistoryPanel();
      }
    } catch (_) {
      // 历史加载失败不影响正常搜索。
    }
  }

  void _showResults() {
    final List<DesktopItem> results = _results;
    if (results.isEmpty) return;
    _insertPanel(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: results.map((DesktopItem item) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              _hideOverlay();
              _controller.clear();
              setState(() => _query = '');
              widget.onOpen(item);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 9,
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      color: item.tint,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(item.icon, size: 15, color: Colors.white),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      item.name,
                      style: TextStyle(color: AppColors.ink, fontSize: 13),
                    ),
                  ),
                  Text(
                    item.kind == ItemKind.app ? '应用' : '打开',
                    style: TextStyle(
                      color: AppColors.inkFaint,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  void _showHistoryPanel() {
    if (_history.isEmpty) {
      _hideOverlay();
      return;
    }
    _insertPanel(
      Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 2, 10, 4),
            child: Row(
              children: <Widget>[
                Text(
                  '最近搜索',
                  style: TextStyle(
                    color: AppColors.inkFaint,
                    fontSize: 11,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _clearHistory,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Text(
                      '清空',
                      style: TextStyle(
                        color: AppColors.inkFaint,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          for (final SearchHistoryEntry entry in _history)
            Row(
              children: <Widget>[
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _searchFromHistory(entry.query),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 9, 8, 9),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.history_rounded,
                            size: 15,
                            color: AppColors.inkFaint,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              entry.query,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: AppColors.ink,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                GestureDetector(
                  key: ValueKey<String>(
                    'search-history-delete-${entry.query}',
                  ),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _deleteHistory(entry.query),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 10,
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 13,
                      color: AppColors.inkFaint,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  void _insertPanel(Widget content) {
    _hideOverlay();
    final RenderBox? box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final Offset origin = box.localToGlobal(Offset.zero);
    final double panelWidth = widget.compact ? 240 : 320;
    final double screenWidth = MediaQuery.sizeOf(context).width;
    final double left = (origin.dx + box.size.width / 2 - panelWidth / 2)
        .clamp(8.0, math.max(8.0, screenWidth - panelWidth - 8));
    final double top = origin.dy + box.size.height + 6;

    _entry = OverlayEntry(
      builder: (BuildContext context) {
        // Overlay 直接挂在根部，必须套 GlassScope，否则文字会继承
        // WidgetsApp 的错误样式，出现黄绿色双下划线。
        return Positioned.fill(
          child: GlassScope(
            child: Stack(
              children: <Widget>[
                // 点击空白关闭浮层；不要用 CompositedTransformFollower，
                // 它在 Overlay 里会「画得出来但点不到」。
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _hideOverlay,
                  ),
                ),
                Positioned(
                  left: left,
                  top: top,
                  width: panelWidth,
                  child: GlassPanel(
                    radius: 22,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: content,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    Overlay.of(context).insert(_entry!);
  }

  void _searchFromHistory(String query) {
    _controller.text = query;
    _controller.selection = TextSelection.collapsed(offset: query.length);
    setState(() => _query = query);
    _hideOverlay();
    _searchWeb(query);
  }

  Future<void> _deleteHistory(String query) async {
    final ApiClient? api = widget.api;
    if (api == null) return;
    try {
      await api.deleteSearchHistory(query);
      if (!mounted) return;
      setState(() {
        _history = _history
            .where((SearchHistoryEntry item) => item.query != query)
            .toList();
      });
      if (_history.isEmpty) {
        _hideOverlay();
      } else {
        _showHistoryPanel();
      }
    } catch (_) {
      // 删除失败保持原样，等下次聚焦重试。
    }
  }

  Future<void> _clearHistory() async {
    final ApiClient? api = widget.api;
    if (api == null) return;
    try {
      await api.clearSearchHistory();
      if (!mounted) return;
      setState(() => _history = const <SearchHistoryEntry>[]);
      _hideOverlay();
    } catch (_) {
      // 清空失败保持原样。
    }
  }

  Future<void> _submit() async {
    final String q = _controller.text.trim();
    if (q.isEmpty) return;
    // 回车 / 搜索按钮始终交给当前搜索引擎；本地快捷方式结果只在点击时打开。
    _hideOverlay();
    await _searchWeb(q);
  }

  Future<void> _searchWeb(String query) async {
    // 跳转搜索页/历史项后清空输入框，回来时不残留上一次关键词。
    _controller.clear();
    if (mounted) setState(() => _query = '');
    _hideOverlay();

    final ApiClient? api = widget.api;
    if (api != null) {
      // 只记录真正发起的网页搜索，不记录点击桌面图标。
      unawaited(api.addSearchHistory(query).catchError((Object _) {}));
    }
    const Map<String, String> engines = <String, String>{
      'baidu': 'https://www.baidu.com/s?wd=',
      'bing': 'https://www.bing.com/search?q=',
      'google': 'https://www.google.com/search?q=',
    };
    final String base = engines[widget.engine] ?? engines['bing']!;
    final Uri uri = Uri.parse('$base${Uri.encodeQueryComponent(query)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.width,
        child: GlassPill(
          height: 38,
          padding: EdgeInsets.symmetric(horizontal: widget.compact ? 9 : 12),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.search_rounded,
                size: widget.compact ? 16 : 17,
                color: AppColors.isLight
                    ? AppColors.inkSoft
                    : AppColors.inkFaint,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  onChanged: _onChanged,
                  onSubmitted: (_) => _submit(),
                  textInputAction: TextInputAction.search,
                  cursorColor: AppColors.accent,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 13,
                    // 浅色下小字加一点字重，避免发虚。
                    fontWeight: AppColors.isLight
                        ? FontWeight.w500
                        : FontWeight.w400,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: widget.compact ? '搜索' : '搜索图标，或直接搜索…',
                    hintStyle: TextStyle(
                      // 浅色下提示色再深一档，避免白底上看不清。
                      color: AppColors.isLight
                          ? AppColors.inkSoft
                          : AppColors.inkFaint,
                      fontSize: 12.5,
                    ),
                  ),
                ),
              ),
              if (!widget.compact)
                Pressable(
                  onTap: _submit,
                  child: Icon(
                    Icons.arrow_forward_rounded,
                    size: 15,
                    color: AppColors.inkFaint,
                  ),
                ),
            ],
          ),
        ),
    );
  }
}
