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
