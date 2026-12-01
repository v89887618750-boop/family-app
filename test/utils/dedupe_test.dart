import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/utils/dedupe.dart';

Map<String, dynamic> row(int id, String name, [String? date]) =>
    <String, dynamic>{'id': id, 'name': name, 'bday_date': date};

void main() {
  group('groupDuplicateRows', () {
    test('находит дубли, у одного из которых нет даты рождения', () {
      final groups = groupDuplicateRows(<Map<String, dynamic>>[
        row(1, 'Волков Владимир Николаевич', '18-01-1991'),
        row(2, 'Волков Владимир Николаевич'),
        row(3, 'Волков Владимир Николаевич'),
      ]);

      expect(groups, hasLength(1));
      expect(groups.first.count, 3);
      expect(groups.first.birthDate, '18-01-1991');
    });

    test('не путает регистр и лишние пробелы', () {
      final groups = groupDuplicateRows(<Map<String, dynamic>>[
        row(1, 'Волков  Владимир'),
        row(2, ' волков владимир '),
      ]);

      expect(groups, hasLength(1));
    });

    test('не трогает тёзок с разными датами рождения', () {
      final groups = groupDuplicateRows(<Map<String, dynamic>>[
        row(1, 'Волков Владимир', '01-01-1950'),
        row(2, 'Волков Владимир', '02-02-1990'),
      ]);

      expect(groups, isEmpty);
    });

    test('одинаковая дата у тёзок — это дубль', () {
      final groups = groupDuplicateRows(<Map<String, dynamic>>[
        row(1, 'Волков Владимир', '01-01-1990'),
        row(2, 'Волков Владимир', '01-01-1990'),
      ]);

      expect(groups, hasLength(1));
    });

    test('одиночные записи и пустые имена игнорируются', () {
      final groups = groupDuplicateRows(<Map<String, dynamic>>[
        row(1, 'Иванов Иван'),
        row(2, ''),
        row(3, '   '),
      ]);

      expect(groups, isEmpty);
    });
  });
}
