import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/services/holiday_service.dart';

void main() {
  group('HolidayService.parse', () {
    test('собирает даты и русские названия', () {
      const body = '''
      [
        {"date":"2026-01-01","localName":"Новый год","name":"New Year's Day","countryCode":"RU"},
        {"date":"2026-01-07","localName":"Рождество Христово","name":"Christmas Day","countryCode":"RU"}
      ]
      ''';

      final holidays = HolidayService.parse(body);

      expect(holidays, hasLength(2));
      expect(holidays['2026-01-01'], 'Новый год');
      expect(holidays['2026-01-07'], 'Рождество Христово');
    });

    test('падает обратно на английское название, если русского нет', () {
      const body = '[{"date":"2026-05-01","name":"Labour Day"}]';

      expect(HolidayService.parse(body)['2026-05-01'], 'Labour Day');
    });

    test('пропускает записи без даты или названия', () {
      const body = '''
      [
        {"date":"","localName":"Пустая дата"},
        {"date":"2026-06-12"},
        {"localName":"Без даты"}
      ]
      ''';

      expect(HolidayService.parse(body), isEmpty);
    });

    test('не падает на мусоре и пустом ответе', () {
      expect(HolidayService.parse(''), isEmpty);
      expect(HolidayService.parse('<html>error</html>'), isEmpty);
      expect(HolidayService.parse('{}'), isEmpty);
      expect(HolidayService.parse('null'), isEmpty);
    });
  });
}
