import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_lists/services/weather_service.dart';

http.Response _json(Object body, [int status = 200]) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: <String, String>{'content-type': 'application/json'},
  );
}

Map<String, dynamic> _geocodeBody() => <String, dynamic>{
      'results': <dynamic>[
        <String, dynamic>{
          'name': 'Москва',
          'country': 'Россия',
          'latitude': 55.7522,
          'longitude': 37.6156,
        },
      ],
    };

Map<String, dynamic> _forecastBody({double temp = 21.4, int code = 0}) {
  return <String, dynamic>{
    'current': <String, dynamic>{
      'temperature_2m': temp,
      'apparent_temperature': temp - 1.2,
      'weather_code': code,
      'wind_speed_10m': 3.6,
      'relative_humidity_2m': 48,
    },
  };
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    WeatherService.ttl = const Duration(minutes: 30);
  });

  tearDown(() {
    WeatherService.overrideClient = null;
    WeatherService.disposeClient();
  });

  group('geocode', () {
    test('находит город и возвращает координаты', () async {
      WeatherService.overrideClient = MockClient((request) async {
        expect(request.url.host, 'geocoding-api.open-meteo.com');
        expect(request.url.queryParameters['name'], 'Москва');
        return _json(_geocodeBody());
      });

      final place = await WeatherService.geocode('Москва');

      expect(place.name, contains('Москва'));
      expect(place.lat, closeTo(55.75, 0.01));
      expect(place.lon, closeTo(37.61, 0.01));
    });

    test('пустой город — понятная ошибка', () async {
      await expectLater(
        WeatherService.geocode('   '),
        throwsA(isA<WeatherException>()),
      );
    });

    test('город не найден', () async {
      WeatherService.overrideClient = MockClient((request) async {
        return _json(<String, dynamic>{'results': <dynamic>[]});
      });

      await expectLater(
        WeatherService.geocode('Атлантида'),
        throwsA(
          isA<WeatherException>().having(
            (e) => e.message,
            'message',
            contains('не найден'),
          ),
        ),
      );
    });

    test('нет сети', () async {
      WeatherService.overrideClient = MockClient((request) async {
        throw const SocketExceptionStub();
      });

      await expectLater(
        WeatherService.geocode('Москва'),
        throwsA(isA<WeatherException>()),
      );
    });
  });

  group('load и кэш', () {
    test('загружает погоду и кэширует её', () async {
      var requests = 0;
      WeatherService.overrideClient = MockClient((request) async {
        requests++;
        return _json(_forecastBody());
      });

      final first = await WeatherService.load(
        city: 'Москва',
        lat: 55.75,
        lon: 37.61,
      );

      expect(first.temperature, closeTo(21.4, 0.001));
      expect(first.description, 'Ясно');
      expect(first.emoji, '☀️');
      expect(first.stale, isFalse);
      expect(requests, 1);

      final cached = await WeatherService.readCache();
      expect(cached, isNotNull);
      expect(cached!.city, 'Москва');
    });

    test('в пределах TTL сеть не дёргается', () async {
      var requests = 0;
      WeatherService.overrideClient = MockClient((request) async {
        requests++;
        return _json(_forecastBody());
      });

      await WeatherService.load(city: 'Москва', lat: 55.75, lon: 37.61);
      await WeatherService.load(city: 'Москва', lat: 55.75, lon: 37.61);

      expect(requests, 1, reason: 'второй вызов взял кэш');
    });

    test('force игнорирует кэш', () async {
      var requests = 0;
      WeatherService.overrideClient = MockClient((request) async {
        requests++;
        return _json(_forecastBody(temp: 10.0 + requests));
      });

      await WeatherService.load(city: 'Москва', lat: 55.75, lon: 37.61);
      final forced = await WeatherService.load(
        city: 'Москва',
        lat: 55.75,
        lon: 37.61,
        force: true,
      );

      expect(requests, 2);
      expect(forced.temperature, closeTo(12, 0.001));
    });

    test('после истечения TTL запрос повторяется', () async {
      var requests = 0;
      WeatherService.ttl = const Duration(milliseconds: 30);
      WeatherService.overrideClient = MockClient((request) async {
        requests++;
        return _json(_forecastBody());
      });

      await WeatherService.load(city: 'Москва', lat: 55.75, lon: 37.61);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await WeatherService.load(city: 'Москва', lat: 55.75, lon: 37.61);

      expect(requests, 2);
    });

    test('нет сети, но есть кэш — отдаём устаревшие данные', () async {
      var online = true;
      WeatherService.overrideClient = MockClient((request) async {
        if (!online) throw const SocketExceptionStub();
        return _json(_forecastBody());
      });

      await WeatherService.load(city: 'Москва', lat: 55.75, lon: 37.61);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      WeatherService.ttl = const Duration(milliseconds: 10);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      online = false;

      final snapshot = await WeatherService.load(
        city: 'Москва',
        lat: 55.75,
        lon: 37.61,
      );

      expect(snapshot.stale, isTrue);
      expect(snapshot.temperature, closeTo(21.4, 0.001));
    });

    test('нет сети и нет кэша — ошибка', () async {
      WeatherService.overrideClient = MockClient((request) async {
        throw const SocketExceptionStub();
      });

      await expectLater(
        WeatherService.load(city: 'Москва', lat: 55.75, lon: 37.61),
        throwsA(isA<WeatherException>()),
      );
    });

    test('clearCache стирает кэш', () async {
      WeatherService.overrideClient = MockClient((request) async {
        return _json(_forecastBody());
      });

      await WeatherService.load(city: 'Москва', lat: 55.75, lon: 37.61);
      await WeatherService.clearCache();

      expect(await WeatherService.readCache(), isNull);
    });
  });

  group('описания погоды', () {
    WeatherSnapshot snapshot(int code) => WeatherSnapshot(
          city: 'Тест',
          temperature: 0,
          feelsLike: 0,
          code: code,
          windSpeed: 0,
          humidity: 0,
          fetchedAt: DateTime.now(),
        );

    test('коды WMO переводятся в текст', () {
      expect(snapshot(0).description, 'Ясно');
      expect(snapshot(3).description, 'Пасмурно');
      expect(snapshot(61).description, 'Дождь');
      expect(snapshot(71).description, 'Снег');
      expect(snapshot(95).description, 'Гроза');
    });

    test('температура со знаком', () {
      final warm = WeatherSnapshot(
        city: 'Тест',
        temperature: 21.4,
        feelsLike: 20.0,
        code: 0,
        windSpeed: 1,
        humidity: 40,
        fetchedAt: DateTime.now(),
      );
      expect(warm.temperatureText, '+21°');
      expect(warm.feelsLikeText, '+20°');
    });
  });
}

/// Имитация сетевой ошибки: http-клиент бросает исключение.
class SocketExceptionStub implements Exception {
  const SocketExceptionStub();
}
