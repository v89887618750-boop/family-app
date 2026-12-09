import '../db/database_helper.dart';
import '../sync/sync_db.dart';

/// Комнаты («квартиры») и их код-пароль.
///
/// Пароль хранится в самой комнате и синхронизируется через облако, поэтому
/// новый телефон, вошедший в семью, обязан ввести код — локальная копия
/// настроек тут больше не помогает.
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

  /// Код комнаты или `null`, если не задан.
  static Future<String?> pinFor(String? syncId) async {
    final room = await bySyncId(syncId);
    final pin = room?['pin'] as String?;
    if (pin == null || pin.trim().isEmpty) return null;
    return pin.trim();
  }

  /// Кто создал комнату (sync_id члена семьи). Пусто — неизвестно.
  static Future<String?> creatorOf(String? syncId) async {
    final room = await bySyncId(syncId);
    final createdBy = room?['created_by'] as String?;
    if (createdBy == null || createdBy.isEmpty) return null;
    return createdBy;
  }

  static Future<void> setPin(
    String syncId,
    String? pin, {
    String? createdBy,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final values = <String, dynamic>{
      'pin': (pin == null || pin.isEmpty) ? null : pin,
    };
    if (createdBy != null && createdBy.isNotEmpty) {
      values['created_by'] = createdBy;
    }
    await db.update(
      'rooms',
      values,
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
    );
  }

  static Future<void> setCreator(String syncId, String memberSyncId) async {
    final db = await DatabaseHelper.instance.database;
    await db.update(
      'rooms',
      <String, dynamic>{'created_by': memberSyncId},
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
