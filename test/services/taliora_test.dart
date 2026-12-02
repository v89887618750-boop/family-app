import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/services/taliora_service.dart';

void main() {
  group('TalioraService.parse', () {
    test('достаёт позиции арканов и ссылку на источник', () {
      const body = '''
      {
        "matrix": {
          "personal": {"arcana": 15, "name": "Дьявол", "keyword": "Материя и страсть", "emoji": "🔥"},
          "center": {"arcana": 8, "name": "Справедливость", "keyword": "Карма и баланс", "emoji": "⚖️"}
        },
        "suggested_citation": "Матрица судьбы рассчитана сервисом Taliora.ru (CC-BY 4.0).",
        "source_url": "https://taliora.ru/matritsa-sudby"
      }
      ''';

      final matrix = TalioraService.parse(body);

      expect(matrix, isNotNull);
      expect(matrix!.positions, hasLength(2));
      expect(matrix.positions['personal']!.arcana, 15);
      expect(matrix.positions['personal']!.name, 'Дьявол');
      expect(matrix.positions['center']!.keyword, 'Карма и баланс');
      expect(matrix.sourceUrl, 'https://taliora.ru/matritsa-sudby');
      expect(matrix.citation, contains('Taliora'));
    });

    test('пропускает позиции без аркана или названия', () {
      const body = '''
      {
        "matrix": {
          "bad1": {"name": "Без аркана"},
          "bad2": {"arcana": 5},
          "good": {"arcana": 5, "name": "Иерофант"}
        }
      }
      ''';

      final matrix = TalioraService.parse(body);
      expect(matrix, isNotNull);
      expect(matrix!.positions.keys, <String>['good']);
    });

    test('без валидных позиций возвращает null', () {
      expect(TalioraService.parse('{"matrix":{}}'), isNull);
      expect(TalioraService.parse('{"matrix":{"x":{"name":"y"}}}'), isNull);
    });

    test('не падает на мусоре', () {
      expect(TalioraService.parse(''), isNull);
      expect(TalioraService.parse('<html></html>'), isNull);
      expect(TalioraService.parse('[]'), isNull);
      expect(TalioraService.parse('null'), isNull);
    });
  });
}
