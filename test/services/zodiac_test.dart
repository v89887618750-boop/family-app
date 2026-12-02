import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/services/zodiac.dart';

void main() {
  group('signForDate', () {
    test('границы знаков', () {
      expect(signForDate(DateTime(1991, 3, 21))?.key, 'aries');
      expect(signForDate(DateTime(1991, 3, 20))?.key, 'pisces');
      expect(signForDate(DateTime(1991, 4, 19))?.key, 'aries');
      expect(signForDate(DateTime(1991, 4, 20))?.key, 'taurus');
      expect(signForDate(DateTime(1991, 7, 22))?.key, 'cancer');
      expect(signForDate(DateTime(1991, 7, 23))?.key, 'leo');
      expect(signForDate(DateTime(1991, 12, 21))?.key, 'sagittarius');
      expect(signForDate(DateTime(1991, 12, 22))?.key, 'capricorn');
    });

    test('январь: до и после Водолея', () {
      expect(signForDate(DateTime(1991, 1, 1))?.key, 'capricorn');
      expect(signForDate(DateTime(1991, 1, 19))?.key, 'capricorn');
      expect(signForDate(DateTime(1991, 1, 20))?.key, 'aquarius');
      expect(signForDate(DateTime(1991, 1, 31))?.key, 'aquarius');
    });

    test('29 февраля — Рыбы', () {
      expect(signForDate(DateTime(1992, 2, 29))?.key, 'pisces');
    });

    test('без даты — null', () {
      expect(signForDate(null), isNull);
    });
  });

  test('русские названия из ключей API', () {
    expect(signRu('Leo'), 'Лев');
    expect(signRu('cancer'), 'Рак');
    expect(signRu('Unknown'), 'Unknown');
    expect(planetRu('saturn'), 'Сатурн');
    expect(moonPhaseRu('last_quarter'), 'Последняя четверть');
    expect(moonPhaseRu(null), '');
  });
}
