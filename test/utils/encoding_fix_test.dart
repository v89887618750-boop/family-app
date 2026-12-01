import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/utils/encoding_fix.dart';

/// Образцы испорченного текста: те же байты, что у нормального слова в UTF-8,
/// но прочитанные как Windows-1251. Коды символов получены реальным
/// преобразованием, а не набраны вручную, — так тест не зависит от того,
/// как редактор сохранит нечитаемые символы.
const Map<String, List<int>> _samples = <String, List<int>>{
  'Семья': <int>[1056, 1038, 1056, 181, 1056, 1112, 1057, 1034, 1057, 1039],
  'Моя семья': <int>[
    1056, 1114, 1056, 1109, 1057, 1039, 32, //
    1057, 1027, 1056, 181, 1056, 1112, 1057, 1034, 1057, 1039,
  ],
  'Настройки': <int>[
    1056, 1116, 1056, 176, 1057, 1027, 1057, 8218, //
    1057, 1026, 1056, 1109, 1056, 8470, 1056, 1108, 1056, 1105,
  ],
};

String _mojibake(String word) => String.fromCharCodes(_samples[word]!);

/// «Семья», испорченная дважды: старые записи успели пройти перекодировку
/// два раза, и одного прохода им не хватает.
const List<int> _doubleMojibake = <int>[
  1056, 160, 1056, 1035, 1056, 160, 1042, 181, //
  1056, 160, 1057, 152, 1056, 1038, 1056, 1033,
  1056, 1038, 1056, 1039,
];

void main() {
  group('EncodingFix.repair', () {
    test('возвращает читаемый текст', () {
      expect(EncodingFix.repair(_mojibake('Семья')), 'Семья');
      expect(EncodingFix.repair(_mojibake('Моя семья')), 'Моя семья');
      expect(EncodingFix.repair(_mojibake('Настройки')), 'Настройки');
    });

    test('исправляет двойное искажение', () {
      expect(
        EncodingFix.repair(String.fromCharCodes(_doubleMojibake)),
        'Семья',
      );
    });

    test('не трогает нормальные слова', () {
      for (final word in <String>[
        'Общее',
        'Дом',
        'Семья',
        'Личное',
        'Работа',
        'Праздник',
        'Ремонт',
        'Ребёнок',
      ]) {
        expect(EncodingFix.repair(word), isNull, reason: word);
      }
    });

    test('не трогает латиницу, цифры и пустые строки', () {
      expect(EncodingFix.repair(''), isNull);
      expect(EncodingFix.repair('Work'), isNull);
      expect(EncodingFix.repair('2026'), isNull);
      expect(EncodingFix.repair('Семья 2'), isNull);
    });

    test('не падает на символах вне Windows-1251', () {
      expect(EncodingFix.repair('Семья 🎉'), isNull);
      expect(EncodingFix.repair('${_mojibake('Семья')} 🎉'), isNull);
    });
  });
}
