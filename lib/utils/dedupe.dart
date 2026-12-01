import '../db/database_helper.dart';
import '../sync/sync_db.dart';
import 'app_settings.dart';
import 'person_utils.dart';

/// Группа одинаковых людей в древе: одно имя и одна дата рождения.
class DuplicateGroup {
  const DuplicateGroup({
    required this.name,
    required this.birthDate,
    required this.members,
  });

  final String name;
  final String? birthDate;
  final List<Map<String, dynamic>> members;

  int get count => members.length;
}

/// Нормализованное имя: регистр и лишние пробелы не должны мешать.
String _nameKey(String name) =>
    name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Группирует строки в дубли.
///
/// Ключ — имя, а не «имя + дата рождения». У дублей, созданных регистрацией
/// на новом телефоне, дата часто отсутствует, и по строгому ключу такие пары
/// не находились вовсе. При этом тёзок не трогаем: если у людей с одинаковым
/// именем есть две РАЗНЫЕ непустые даты рождения — это разные люди.
List<DuplicateGroup> groupDuplicateRows(List<Map<String, dynamic>> rows) {
  final byName = <String, List<Map<String, dynamic>>>{};
  for (final row in rows) {
    final name = (row['name'] as String?) ?? '';
    if (name.trim().isEmpty) continue;
    byName.putIfAbsent(_nameKey(name), () => <Map<String, dynamic>>[]).add(row);
  }

  final result = <DuplicateGroup>[];
  for (final members in byName.values) {
    if (members.length < 2) continue;

    final dates = <String>{};
    for (final row in members) {
      final date = ((row['bday_date'] as String?) ?? '').trim();
      if (date.isNotEmpty) dates.add(date);
    }
    if (dates.length > 1) continue;

    result.add(
      DuplicateGroup(
        name: (members.first['name'] as String?) ?? '',
        birthDate: dates.isEmpty ? null : dates.first,
        members: members,
      ),
    );
  }
  return result;
}

/// Ищет людей с одинаковым именем.
///
/// Такие дубли появляются, когда на новом телефоне человек проходит
/// регистрацию, а потом синхронизация привозит его же из облака.
Future<List<DuplicateGroup>> findDuplicateMembers() async {
  final db = await DatabaseHelper.instance.database;
  final rows = await db.rawQuery('''
    SELECT fm.*, b.date AS bday_date
    FROM family_members fm
    LEFT JOIN birthdays b ON fm.birthday_id = b.id
    ORDER BY fm.id ASC
  ''');
  return groupDuplicateRows(rows);
}

/// Объединяет дубли: оставляет самую старую запись, переносит на неё связи
/// и удаляет лишние профили вместе с их записями в днях рождения.
Future<int> mergeDuplicateGroup(DuplicateGroup group) async {
  if (group.members.length < 2) return 0;

  final db = await DatabaseHelper.instance.database;
  final keep = group.members.first;
  final keepId = keep['id'] as int;
  final myId = await AppSettings.myMemberSyncId();
  var removed = 0;

  for (final duplicate in group.members.skip(1)) {
    final duplicateId = duplicate['id'] as int;

    // Если «это я на этом устройстве» указывало на удаляемый дубль —
    // переносим метку на оставшуюся запись, иначе подпись «Это вы» пропадёт.
    if (myId != null && myId.isNotEmpty && duplicate['sync_id'] == myId) {
      await AppSettings.setMyMember(
        keep['sync_id'] as String?,
        (keep['name'] as String?) ?? '',
      );
    }

    // Переносим связи древа на оставшуюся запись.
    try {
      await db.update(
        'relations',
        <String, dynamic>{'a_id': keepId},
        where: 'a_id = ?',
        whereArgs: [duplicateId],
      );
    } catch (_) {
      // связь уже существует — просто удалим дубликат связи ниже
    }
    try {
      await db.update(
        'relations',
        <String, dynamic>{'b_id': keepId},
        where: 'b_id = ?',
        whereArgs: [duplicateId],
      );
    } catch (_) {
      // аналогично
    }

    // Если у оставшегося нет дня рождения, а у дубля есть — переносим дату.
    final keepBirthday = keep['birthday_id'] as int?;
    final duplicateBirthday = duplicate['birthday_id'] as int?;
    if ((keepBirthday == null || keepBirthday == 0) &&
        duplicateBirthday != null) {
      await db.update(
        'family_members',
        <String, dynamic>{'birthday_id': duplicateBirthday},
        where: 'id = ?',
        whereArgs: [keepId],
      );
      keep['birthday_id'] = duplicateBirthday;
    } else if (duplicateBirthday != null) {
      await SyncDb.deleteRow(db, 'birthdays', duplicateBirthday);
    }

    await SyncDb.deleteRow(db, 'family_members', duplicateId);
    removed++;
  }

  // Убираем повторы связей (одна и та же пара могла прийти с двух профилей).
  await db.execute(
    'DELETE FROM relations WHERE id NOT IN '
    '(SELECT MIN(id) FROM relations GROUP BY a_id, b_id, type)',
  );

  return removed;
}

/// Короткое описание группы для интерфейса.
String duplicateGroupLabel(DuplicateGroup group) {
  final parts = <String>[group.name];
  final date = group.birthDate;
  if (date != null && date.isNotEmpty) {
    final parsed = parseFlexibleDate(date);
    parts.add(parsed == null ? date : formatShortDate(parsed));
  } else {
    parts.add('без даты');
  }
  parts.add('${group.count} записи');
  return parts.join(' · ');
}
