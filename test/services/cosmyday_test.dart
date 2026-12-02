import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/services/cosmyday_service.dart';

void main() {
  group('CosmyDayService.parse', () {
    test('достаёт текст, светила и ретрограды', () {
      const body = '''
      {
        "date":"2026-12-02",
        "sign":"Leo",
        "content":"✨ Сегодня спокойный день",
        "sky":{
          "sun":{"sign":"Sagittarius"},
          "moon":{"sign":"Virgo","phase":"last_quarter","illumination":36.8},
          "saturn":{"sign":"Aries","retrograde":true},
          "venus":{"sign":"Libra","retrograde":false}
        }
      }
      ''';

      final day = CosmyDayService.parse(body);

      expect(day, isNotNull);
      expect(day!.text, '✨ Сегодня спокойный день');
      expect(day.sunSign, 'Sagittarius');
      expect(day.moonSign, 'Virgo');
      expect(day.moonPhase, 'last_quarter');
      expect(day.moonIllumination, 36.8);
      expect(day.retrogradePlanets, <String>['saturn']);
    });

    test('без текста возвращает null', () {
      expect(CosmyDayService.parse('{"sky":{}}'), isNull);
      expect(CosmyDayService.parse('{"content":"   "}'), isNull);
    });

    test('не падает на мусоре', () {
      expect(CosmyDayService.parse(''), isNull);
      expect(CosmyDayService.parse('<html></html>'), isNull);
      expect(CosmyDayService.parse('[]'), isNull);
    });

    test('работает без блока sky', () {
      final day = CosmyDayService.parse('{"content":"text"}');
      expect(day, isNotNull);
      expect(day!.moonSign, isEmpty);
      expect(day.retrogradePlanets, isEmpty);
    });

    test('годится и без текста, если есть небо', () {
      final day = CosmyDayService.parse(
        '{"sky":{"sun":{"sign":"Leo"},"moon":{"sign":"Virgo","phase":"full_moon"}}}',
      );

      expect(day, isNotNull);
      expect(day!.text, isEmpty);
      expect(day.sunSign, 'Leo');
      expect(day.moonSign, 'Virgo');
      expect(day.moonPhase, 'full_moon');
    });
  });
}
