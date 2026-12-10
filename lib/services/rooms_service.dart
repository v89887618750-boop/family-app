import '../db/database_helper.dart';
import '../sync/sync_db.dart';

/// Комнаты («папки») внутри семьи.
///
/// Паролей здесь больше нет: доступ к данным защищает аккаунт семьи и RLS
/// в Supabase. Комната — только метка, по которой раскладываются дела,
/// покупки и заметки.
class RoomsService {
  RoomsService._();

  static Future<Map<String, dynamic>?> bySyncId(String? syncId) async {
    if (syncId == null || syncId.isEmpty) return null;
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'rooms',
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first;
  }

  /// Привязывает локальные пространства к семье (однократно, при первом входе).
  ///
  /// Если привязка произошла впервые — «трогаем» пространства и записи,
  /// чтобы синхронизация переотправила их уже с family_id (иначе в облаке
  /// останутся строки с NULL и родные их не увидят).
  static Future<void> attachToFamily(String familyId) async {
    if (familyId.isEmpty) return;
    try {
      final db = await DatabaseHelper.instance.database;
      final pending = await db.query(
        'rooms',
        where: "family_id IS NULL OR family_id = ''",
        columns: <String>['id'],
      );
      if (pending.isEmpty) return;

      await db.update(
        'rooms',
        <String, dynamic>{'family_id': familyId},
        where: "family_id IS NULL OR family_id = ''",
      );

      final now = DateTime.now().millisecondsSinceEpoch;
      await db.update('rooms', <String, dynamic>{'updated_at': now});
      for (final table in const <String>['tasks', 'purchases', 'notes']) {
        try {
          await db.update(
            table,
            <String, dynamic>{'updated_at': now},
            where: 'room_id IN (SELECT sync_id FROM rooms)',
          );
        } catch (_) {
          // таблицы может не быть в старой/тестовой схеме
        }
      }
    } catch (_) {
      // не критично: привяжем при следующем открытии базы
    }
  }

  /// Создаёт локальное пространство «Общее», если его ещё нет.
  ///
  /// Сервер при создании семьи уже заводит такое пространство; здесь мы
  /// повторяем его локально, чтобы дела/покупки можно было сразу шарить.
  static Future<void> ensureSharedSpace(String familyId) async {
    if (familyId.isEmpty) return;
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        'rooms',
        where: "visibility = 'family'",
        limit: 1,
      );
      if (rows.isNotEmpty) return;

      await db.insert('rooms', <String, dynamic>{
        'name': 'Общее',
        'family_id': familyId,
        'visibility': 'family',
      });
    } catch (_) {
      // локальная база ещё не готова — создадим при следующем входе
    }
  }

  /// Принудительно переотправляет пространства и их записи с family_id.
  ///
  /// Нужно после первого подключения к семье: строки в облаке могли быть
  /// созданы раньше с family_id = NULL, и без «касания» они не обновятся.
  static Future<int> republishToFamily(String familyId) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().millisecondsSinceEpoch;

    final rooms = await db.update(
      'rooms',
      <String, dynamic>{'family_id': familyId, 'updated_at': now},
    );

    for (final table in const <String>['tasks', 'purchases', 'notes']) {
      try {
        await db.update(
          table,
          <String, dynamic>{'updated_at': now},
          where: 'room_id IN (SELECT sync_id FROM rooms)',
        );
      } catch (_) {
        // таблицы может не быть в старой/тестовой схеме
      }
    }
    return rooms;
  }

  /// «Личное» (`private`) или «Общее» (`family`).
  static Future<void> setVisibility(String syncId, String visibility) async {
    final db = await DatabaseHelper.instance.database;
    await db.update(
      'rooms',
      <String, dynamic>{'visibility': visibility},
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
    );
  }

  /// Сколько записей привязано к комнате (дела, покупки, заметки).
  static Future<int> itemsCount(String syncId) async {
    final db = await DatabaseHelper.instance.database;
    var total = 0;
    for (final table in const <String>['tasks', 'purchases', 'notes']) {
      final rows = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM $table WHERE room_id = ?',
        <Object?>[syncId],
      );
      total += (rows.first['c'] as int?) ?? 0;
    }
    return total;
  }

  /// Удаляет комнату, если она пуста. Возвращает `false`, если в ней есть данные.
  static Future<bool> deleteIfEmpty(String syncId) async {
    if (await itemsCount(syncId) > 0) return false;

    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'rooms',
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
      limit: 1,
    );
    if (rows.isEmpty) return true;

    await SyncDb.deleteRow(db, 'rooms', rows.first['id']);
    return true;
  }
}
