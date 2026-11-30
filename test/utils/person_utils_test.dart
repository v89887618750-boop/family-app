import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/utils/person_utils.dart';

void main() {
  group('parseFlexibleDate', () {
    test('понимает ISO и русский формат', () {
      expect(parseFlexibleDate('1990-05-17')?.year, 1990);
      expect(parseFlexibleDate('17.05.1990')?.month, 5);
      expect(parseFlexibleDate('17.05.1990')?.day, 17);
      expect(parseFlexibleDate('17/05/1990')?.year, 1990);
    });

    test('возвращает null на пустом и мусоре', () {
      expect(parseFlexibleDate(null), isNull);
      expect(parseFlexibleDate(''), isNull);
      expect(parseFlexibleDate('не дата'), isNull);
    });

    test('не падает на несуществующей дате', () {
      expect(parseFlexibleDate('31.02.2000'), isNull);
    });
  });

  group('pluralize', () {
    test('русские склонения', () {
      expect(pluralize(1, 'год', 'года', 'лет'), 'год');
      expect(pluralize(2, 'год', 'года', 'лет'), 'года');
      expect(pluralize(5, 'год', 'года', 'лет'), 'лет');
      expect(pluralize(11, 'год', 'года', 'лет'), 'лет');
      expect(pluralize(21, 'год', 'года', 'лет'), 'год');
      expect(pluralize(112, 'год', 'года', 'лет'), 'лет');
    });
  });

  group('ageText', () {
    test('считает полные годы', () {
      final now = DateTime.now();
      final birth = DateTime(now.year - 30, now.month, now.day);
      expect(ageText(_iso(birth)), contains('30'));
    });

    test('пустая строка без даты или для будущего', () {
      expect(ageText(null), '');
      expect(ageText(''), '');
      final future = DateTime.now().add(const Duration(days: 400));
      expect(ageText(_iso(future)), '');
    });
  });

  group('lifespanText', () {
    test('без даты смерти — пусто', () {
      expect(lifespanText('1990-01-01', null), '');
    });

    test('показывает дату смерти и прожитые годы', () {
      final text = lifespanText('1950-01-01', '2020-01-01');
      expect(text, startsWith('†'));
      expect(text, contains('70'));
    });
  });

  group('formatShortDate и storageDate', () {
    test('форматирование даты', () {
      final date = DateTime(1990, 5, 17);
      expect(formatShortDate(date), contains('17'));
      expect(formatShortDate(date), contains('1990'));
    });

    test('storageDate даёт формат ДД-ММ-ГГГГ', () {
      expect(storageDate(DateTime(1990, 5, 17)), '17-05-1990');
      expect(parseFlexibleDate(storageDate(DateTime(1990, 5, 17)))?.day, 17);
    });
  });

  group('имена', () {
    test('splitFullName разбирает ФИО', () {
      final parts = splitFullName('Волков Владимир Николаевич');
      expect(parts['surname'], 'Волков');
      expect(parts['name'], 'Владимир');
    });

    test('shortName оставляет имя', () {
      expect(shortName('Волков Владимир Николаевич'), 'Владимир');
      expect(shortName(null), '');
    });

    test('memberLabel соединяет имя и родство', () {
      expect(memberLabel('Волков Владимир', 'Сын'), contains('Владимир'));
      expect(memberLabel(null, 'Сын'), contains('Сын'));
    });
  });

  group('родство и пол', () {
    test('maleRelations содержит отца, femaleRelations — мать', () {
      expect(maleRelations, contains('Отец'));
      expect(femaleRelations, contains('Мать'));
    });

    test('genderOfRelation определяет пол', () {
      expect(genderOfRelation('Отец'), 'm');
      expect(genderOfRelation('Мать'), 'f');
      expect(genderOfRelation('Сын'), 'm');
      expect(genderOfRelation('Дочь'), 'f');
    });
  });
}

String _iso(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}
