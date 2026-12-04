import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:flutter_app/data/weather.dart';

http.Response jsonResponse(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: <String, String>{'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('按城市解析当前天气与逐小时预报', () async {
    final MockClient client = MockClient((http.Request request) async {
      if (request.url.host == 'geocoding-api.open-meteo.com') {
        return jsonResponse(<String, dynamic>{
          'results': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': '上海',
              'latitude': 31.2222,
              'longitude': 121.4581,
            },
          ],
        });
      }
      return jsonResponse(<String, dynamic>{
        'current': <String, dynamic>{
          'temperature_2m': 26.4,
          'weather_code': 61,
          'is_day': 1,
        },
        'daily': <String, dynamic>{
          'temperature_2m_max': <double>[29.2],
          'temperature_2m_min': <double>[21.1],
        },
        'hourly': <String, dynamic>{
          'time': <String>[
            '2026-12-04T10:00',
            '2026-12-04T11:00',
            '2026-12-04T12:00',
            '2026-12-04T13:00',
          ],
          'temperature_2m': <double>[25.1, 26.0, 27.2, 28.0],
          'weather_code': <int>[3, 61, 61, 2],
        },
      });
    });

    final WeatherData? data = await WeatherService.load(
      '上海',
      client: client,
    );
    expect(data, isNotNull);
    expect(data!.temperature, 26.4);
    expect(data.high, 29.2);
    expect(data.low, 21.1);
    expect(data.code, 61);
    expect(data.hourly.length, 3);
    expect(weatherVisual(data.code, data.isDay).label, '雨');
  });

  test('找不到城市时返回 null', () async {
    final MockClient client = MockClient((http.Request request) async {
      if (request.url.host == 'geocoding-api.open-meteo.com') {
        return jsonResponse(<String, dynamic>{'results': <Object>[]});
      }
      return jsonResponse(<String, dynamic>{});
    });
    expect(await WeatherService.load('不存在的城市', client: client), isNull);
  });
}
