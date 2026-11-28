import '../db/database_helper.dart';
import '../utils/person_utils.dart';

/// Человек для нумерологических экранов: имя и дата рождения.
class NumerologyPerson {
  const NumerologyPerson({
    required this.memberId,
    required this.name,
    this.birthDate,
  });

  final int memberId;
  final String name;
  final DateTime? birthDate;

  bool get hasDate => birthDate != null;
}

/// Загружает членов семьи вместе с датами рождения.
Future<List<NumerologyPerson>> loadNumerologyPeople() async {
  final db = await DatabaseHelper.instance.database;

  final rows = await db.rawQuery('''
    SELECT fm.id AS member_id, fm.name AS member_name, b.date AS birth_date
    FROM family_members fm
    LEFT JOIN birthdays b ON fm.birthday_id = b.id
    ORDER BY fm.name ASC
  ''');

  final people = <NumerologyPerson>[];
  for (final row in rows) {
    final id = row['member_id'] as int?;
    if (id == null) continue;
    final name = (row['member_name'] as String?) ?? '';
    final rawDate = row['birth_date'] as String?;
    people.add(
      NumerologyPerson(
        memberId: id,
        name: name,
        birthDate: rawDate == null ? null : parseFlexibleDate(rawDate),
      ),
    );
  }
  return people;
}
