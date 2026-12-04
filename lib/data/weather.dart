import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

/// 某个小时段的天气。
class WeatherHour {
  const WeatherHour({
    required this.time,
    required this.temperature,
    required this.code,
  });

  final DateTime time;
  final double temperature;
  final int code;
}

/// 当前城市天气快照（Open-Meteo）。
class WeatherData {
  const WeatherData({
    required this.city,
    required this.temperature,
    required this.code,
    required this.isDay,
    required this.high,
    required this.low,
    required this.hourly,
  });

  final String city;
  final double temperature;
  final int code;
  final bool isDay;
  final double? high;
  final double? low;
  final List<WeatherHour> hourly;
}

/// Open-Meteo 天气：先按城市名做地理编码，再取当前天气与逐小时预报。
///
/// 无需 API key，结果缓存 10 分钟；断网时返回上次成功的数据（如果有）。
class WeatherService {
  static const Duration _ttl = Duration(minutes: 10);
  static const Duration _timeout = Duration(seconds: 8);

  static final Map<String, _CacheEntry> _cache = <String, _CacheEntry>{};
  static final Map<String, Future<WeatherData?>> _pending =
      <String, Future<WeatherData?>>{};

  static WeatherData? cached(String city) {
    final _CacheEntry? entry = _cache[city.trim()];
    if (entry == null) return null;
    if (DateTime.now().difference(entry.at) > _ttl) return entry.data;
    return entry.data;
  }

  static Future<WeatherData?> load(String city, {http.Client? client}) {
    final String key = city.trim();
    if (key.isEmpty) return Future<WeatherData?>.value(null);
    final _CacheEntry? entry = _cache[key];
    if (entry != null && DateTime.now().difference(entry.at) <= _ttl) {
      return Future<WeatherData?>.value(entry.data);
    }
    final Future<WeatherData?>? pending = _pending[key];
    if (pending != null) return pending;

    final Future<WeatherData?> future = _fetch(key, client).whenComplete(() {
      _pending.remove(key);
    });
    _pending[key] = future;
    return future;
  }

  static Future<WeatherData?> _fetch(String city, http.Client? client) async {
    final http.Client httpClient = client ?? http.Client();
    try {
      final Uri geoUri = Uri.https('geocoding-api.open-meteo.com', '/v1/search', <String, String>{
        'name': city,
        'count': '1',
        'language': 'zh',
        'format': 'json',
      });
      final http.Response geo = await httpClient.get(geoUri).timeout(_timeout);
      if (geo.statusCode != 200) return _stale(city);
      final Object? geoJson = jsonDecode(utf8.decode(geo.bodyBytes));
      if (geoJson is! Map) return _stale(city);
      final Object? results = geoJson['results'];
      if (results is! List || results.isEmpty) return _stale(city);
      final Map<Object?, Object?> place = results.first as Map<Object?, Object?>;
      final Object? lat = place['latitude'];
      final Object? lon = place['longitude'];
      if (lat is! num || lon is! num) return _stale(city);

      final Uri forecastUri = Uri.https('api.open-meteo.com', '/v1/forecast', <String, String>{
        'latitude': '${lat.toDouble()}',
        'longitude': '${lon.toDouble()}',
        'current': 'temperature_2m,weather_code,is_day',
        'daily': 'temperature_2m_max,temperature_2m_min',
        'hourly': 'temperature_2m,weather_code',
        'forecast_days': '2',
        'timezone': 'auto',
      });
      final http.Response response =
          await httpClient.get(forecastUri).timeout(_timeout);
      if (response.statusCode != 200) return _stale(city);
      final Object? json = jsonDecode(utf8.decode(response.bodyBytes));
      if (json is! Map) return _stale(city);

      final Map<Object?, Object?> current =
          (json['current'] as Map?)?.cast<Object?, Object?>() ??
              const <Object?, Object?>{};
      final Object? temp = current['temperature_2m'];
      final Object? code = current['weather_code'];
      if (temp is! num || code is! num) return _stale(city);

      final Map<Object?, Object?> daily =
          (json['daily'] as Map?)?.cast<Object?, Object?>() ??
              const <Object?, Object?>{};
      final List<Object?> highs =
          (daily['temperature_2m_max'] as List<Object?>?) ?? const <Object?>[];
      final List<Object?> lows =
          (daily['temperature_2m_min'] as List<Object?>?) ?? const <Object?>[];

      final Map<Object?, Object?> hourly =
          (json['hourly'] as Map?)?.cast<Object?, Object?>() ??
              const <Object?, Object?>{};
      final List<Object?> times =
          (hourly['time'] as List<Object?>?) ?? const <Object?>[];
      final List<Object?> temps =
          (hourly['temperature_2m'] as List<Object?>?) ?? const <Object?>[];
      final List<Object?> codes =
          (hourly['weather_code'] as List<Object?>?) ?? const <Object?>[];

      final DateTime now = DateTime.now();
      final DateTime currentHour =
          DateTime(now.year, now.month, now.day, now.hour);
      int start = 0;
      for (int i = 0; i < times.length; i++) {
        final DateTime? time =
            times[i] is String ? DateTime.tryParse(times[i]! as String) : null;
        if (time != null && !time.isBefore(currentHour)) {
          start = i;
          break;
        }
      }

      final List<WeatherHour> hours = <WeatherHour>[];
      for (int i = start; i < times.length && hours.length < 3; i++) {
        final DateTime? time =
            times[i] is String ? DateTime.tryParse(times[i]! as String) : null;
        final Object? value = i < temps.length ? temps[i] : null;
        final Object? hourCode = i < codes.length ? codes[i] : null;
        if (time == null || value is! num || hourCode is! num) continue;
        hours.add(
          WeatherHour(
            time: time,
            temperature: value.toDouble(),
            code: hourCode.toInt(),
          ),
        );
      }

      final WeatherData data = WeatherData(
        city: city,
        temperature: temp.toDouble(),
        code: code.toInt(),
        isDay: current['is_day'] != 0,
        high: highs.isNotEmpty && highs.first is num
            ? (highs.first! as num).toDouble()
            : null,
        low: lows.isNotEmpty && lows.first is num
            ? (lows.first! as num).toDouble()
            : null,
        hourly: hours,
      );
      _cache[city] = _CacheEntry(data, DateTime.now());
      return data;
    } catch (_) {
      return _stale(city);
    } finally {
      if (client == null) httpClient.close();
    }
  }

  static WeatherData? _stale(String city) => _cache[city]?.data;
}

class _CacheEntry {
  const _CacheEntry(this.data, this.at);

  final WeatherData data;
  final DateTime at;
}

/// WMO 天气代码 → 中文描述 / 图标 / 颜色。
({String label, IconData icon, Color color}) weatherVisual(
  int code,
  bool isDay,
) {
  if (code == 0) {
    return (
      label: '晴',
      icon: isDay ? Icons.wb_sunny_rounded : Icons.nights_stay_rounded,
      color: const Color(0xFFFFD86B),
    );
  }
  if (code == 1) {
    return (
      label: '晴间多云',
      icon: isDay ? Icons.wb_sunny_rounded : Icons.nights_stay_rounded,
      color: const Color(0xFFFFD86B),
    );
  }
  if (code == 2) {
    return (
      label: '多云',
      icon: Icons.wb_cloudy_rounded,
      color: const Color(0xFFD8E2FF),
    );
  }
  if (code == 3) {
    return (
      label: '阴',
      icon: Icons.cloud_rounded,
      color: const Color(0xFFB9C3D6),
    );
  }
  if (code == 45 || code == 48) {
    return (
      label: '雾',
      icon: Icons.blur_on_rounded,
      color: const Color(0xFFB9C3D6),
    );
  }
  if (code >= 51 && code <= 57) {
    return (
      label: '毛毛雨',
      icon: Icons.grain_rounded,
      color: const Color(0xFF8FD3FF),
    );
  }
  if (code >= 61 && code <= 67) {
    return (
      label: '雨',
      icon: Icons.water_drop_rounded,
      color: const Color(0xFF8FD3FF),
    );
  }
  if (code >= 71 && code <= 77) {
    return (
      label: '雪',
      icon: Icons.ac_unit_rounded,
      color: const Color(0xFFD9F0FF),
    );
  }
  if (code >= 80 && code <= 82) {
    return (
      label: '阵雨',
      icon: Icons.umbrella_rounded,
      color: const Color(0xFF8FD3FF),
    );
  }
  if (code == 85 || code == 86) {
    return (
      label: '阵雪',
      icon: Icons.ac_unit_rounded,
      color: const Color(0xFFD9F0FF),
    );
  }
  if (code >= 95) {
    return (
      label: '雷阵雨',
      icon: Icons.bolt_rounded,
      color: const Color(0xFFFFD86B),
    );
  }
  return (
    label: '多云',
    icon: Icons.wb_cloudy_rounded,
    color: const Color(0xFFD8E2FF),
  );
}
