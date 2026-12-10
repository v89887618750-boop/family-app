import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// Что произошло при применении входящей строки — удобно и для логов,
/// и для тестов.
enum ApplyOutcome {
  /// Строки не было — вставили.
  inserted,

  /// Строка была и пришла более свежая — обновили.
  updated,

  /// Пришло удаление — локальную строку убрали.
  deleted,

  /// Пропустили: чужая комната, неизвестная таблица, битые данные.
  skipped,

  /// Категория с таким же именем уже была — ей присвоили sync_id из облака.
  adopted,

  /// Конфликт: локальная правка новее пришедшей — оставили локальную.
  ///
  /// Так работает Last Write Wins: победитель определяется по `updated_at`.
  keptLocal,
}

/// Слой доступа к локальной БД для синхронизации: сбор исходящих строк
/// (payload + внешние ключи + надгробия) и применение входящих.
///
/// Здесь нет HTTP: только SQLite. Благодаря этому слой тестируется
/// на in-memory базе без сети и без телефона.
class SyncRepository {
  SyncRepository(
    this._db, {
    Future<String?> Function()? roomIdProvider,
  }) : _roomIdProvider = roomIdProvider;

  final Database _db;

  /// Откуда брать текущую комнату устройства. В приложении — из настроек,
  /// в тестах — подставляем функцию-заглушку.
  final Future<String?> Function()? _roomIdProvider;

  /// Какие поля каждой таблицы попадают в облако.
  ///
  /// Порядок таблиц в [DatabaseHelper.syncTables] важен: сначала те,
  /// на которые ссылаются другие (birthdays → family_members → relations).
  static const Map<String, List<String>> payloadColumns =
      <String, List<String>>{
    'tasks': <String>[
      'title',
      'category',
      'periodicity',
      'isCompleted',
      'due_date',
      'due_time',
      'reading_value',
      'room_id',
    ],
    'purchases': <String>[
      'title',
      'category',
      'periodicity',
      'isCompleted',
      'note',
      'room_id',
    ],
    'rooms': <String>['name', 'family_id', 'visibility'],
    'gazette_posts': <String>[
      'room_id',
      'author_id',
      'author_name',
      'category',
      'title',
      'body',
      'attachments_json',
      'poll_json',
      'is_pinned',
      'is_important',
      'created_at',
      'deleted_at',
    ],
    'gazette_comments': <String>[
      'post_sync_id',
      'author_id',
      'author_name',
      'body',
      'created_at',
      'deleted_at',
    ],
    'gazette_reactions': <String>[
      'post_sync_id',
      'user_id',
      'reaction',
      'created_at',
    ],
    'gazette_acks': <String>['post_sync_id', 'user_id', 'acked_at'],
    'gazette_votes': <String>[
      'post_sync_id',
      'user_id',
      'option_ids_json',
      'voted_at',
    ],
    'messages': <String>[
      'author_name',
      'author_sync_id',
      'text',
      'created_at',
      'kind',
      'photo_url',
    ],
    'birthdays': <String>[
      'name',
      'date',
      'category',
      'remind_days',
      'photo_path',
      'death_date',
    ],
    'gifts': <String>[
      'title',
      'forWhom',
      'category',
      'isBought',
      'note',
      'photo_path',
      'reserved_by',
    ],
    'categories': <String>['name'],
    'notes': <String>[
      'title',
      'content',
      'date',
      'color',
      'category',
      'photo_path',
      'room_id',
      'shared',
    ],
    'family_members': <String>['name', 'relation', 'photo_path'],
    'relations': <String>['type'],
    'families': <String>['type', 'start_date', 'end_date'],
    'family_children': <String>[
      'relation_type',
      'relation_to_a',
      'relation_to_b',
    ],
    'meter_readings': <String>['reading_value', 'date'],
  };

  /// Таблицы, данные которых принадлежат только своей комнате.
  /// Заметки — особый случай: они комнатные, но могут быть общими.
  static const List<String> roomScopedTables = <String>['tasks', 'purchases'];

  /// Знает ли слой эту таблицу.
  static bool isKnownTable(String table) => payloadColumns.containsKey(table);

  // ---------------------------------------------------------------------------
  // Исходящие строки
  // ---------------------------------------------------------------------------

  /// Строки таблицы, изменённые после [since], в виде строк для облака.
  Future<List<Map<String, dynamic>>> collectChanges(
    String table,
    int since,
  ) async {
    if (!isKnownTable(table)) return <Map<String, dynamic>>[];

    final rows = await _db.query(
      table,
      where: 'updated_at > ?',
      whereArgs: <Object?>[since],
    );

    final out = <Map<String, dynamic>>[];
    for (final row in rows) {
      final syncId = row['sync_id'];
      if (syncId is! String || syncId.isEmpty) continue;

      final payload = <String, dynamic>{};
      for (final column in payloadColumns[table]!) {
        payload[column] = row[column];
      }

      // Сообщения отправляет очередь чата: она сначала грузит фото и лишь
      // потом ставит `sent`. Иначе общая синхронизация утащила бы фото-строку
      // без ссылки на файл, и получатель увидел бы пустое сообщение.
      if (table == 'messages' && row['status'] != 'sent') continue;

      // Внешние ключи передаём как sync_id связанной записи: локальные
      // INTEGER id на разных телефонах разные, а sync_id — общий.
      if (table == 'family_members') {
        payload['birthday_sync_id'] =
            await _syncIdFor('birthdays', row['birthday_id']);
      } else if (table == 'meter_readings') {
        payload['task_sync_id'] = await _syncIdFor('tasks', row['task_id']);
      } else if (table == 'relations') {
        payload['a_sync_id'] =
            await _syncIdFor('family_members', row['a_id']);
        payload['b_sync_id'] =
            await _syncIdFor('family_members', row['b_id']);
      } else if (table == 'families') {
        // Партнёры тоже передаются по sync_id: локальные id разные.
        payload['partner_a_sync_id'] =
            await _syncIdFor('family_members', row['partner_a_id']);
        payload['partner_b_sync_id'] =
            await _syncIdFor('family_members', row['partner_b_id']);
      } else if (table == 'family_children') {
        payload['family_sync_id'] =
            await _syncIdFor('families', row['family_id']);
        payload['child_sync_id'] =
            await _syncIdFor('family_members', row['child_id']);
      }

      // Отправляем только «своё»: записи своей комнаты и общие данные.
      // Дела, покупки и заметки наследуют семью и видимость от пространства.
      if (table == 'tasks' || table == 'purchases' || table == 'notes') {
        final room = await _roomBySyncId(row['room_id']);
        payload['family_id'] = room?['family_id'];
        final vis = room?['visibility'] as String?;
        payload['visibility'] = (vis == null || vis.isEmpty) ? 'private' : vis;
      }
      // Если в строке нет семьи, берём её из настроек: иначе в облаке
      // останется family_id = NULL и родные эту запись не увидят.
      if (payload['family_id'] == null) {
        payload['family_id'] = await _cachedFamilyId();
      }
      // Газета — семейная хроника: всегда видима всей семье.
      if (table.startsWith('gazette_')) {
        payload['visibility'] = 'family';
        try {
          final fam = await _db.query(
            'rooms',
            columns: <String>['family_id'],
            where: 'family_id IS NOT NULL',
            limit: 1,
          );
          payload['family_id'] = fam.isEmpty ? null : fam.first['family_id'];
        } catch (_) {
          payload['family_id'] = null;
        }
      }
      if (!await belongsToMyRoom(table, payload)) continue;

      out.add(<String, dynamic>{
        'sync_id': syncId,
        'table_name': table,
        'updated_at': row['updated_at'],
        'deleted': false,
        'payload': payload,
      });
    }
    return out;
  }

  /// Удаления, зафиксированные после [since], в виде строк для облака.
  Future<String?> _cachedFamilyId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString('family_id');
      return (id == null || id.isEmpty) ? null : id;
    } catch (_) {
      return null;
    }
  }
  Future<Map<String, dynamic>?> _roomBySyncId(Object? syncId) async {
    if (syncId is! String || syncId.isEmpty) return null;
    try {
      final rows = await _db.query(
        'rooms',
        where: 'sync_id = ?',
        whereArgs: <Object?>[syncId],
        limit: 1,
      );
      return rows.isEmpty ? null : rows.first;
    } catch (_) {
      // В минимальной схеме (тесты) таблицы rooms может не быть.
      return null;
    }
  }
  Future<List<Map<String, dynamic>>> collectTombstones(int since) async {
    final rows = await _db.query(
      'sync_tombstones',
      where: 'deleted_at > ?',
      whereArgs: <Object?>[since],
    );

    final out = <Map<String, dynamic>>[];
    for (final row in rows) {
      final syncId = row['sync_id'];
      if (syncId is! String || syncId.isEmpty) continue;
      final tableName = row['table_name'];

      out.add(<String, dynamic>{
        'sync_id': syncId,
        'table_name': tableName is String ? tableName : '',
        'updated_at': row['deleted_at'],
        'deleted': true,
        'payload': <String, dynamic>{},
      });
    }
    return out;
  }

  // ---------------------------------------------------------------------------
  // Входящие строки
  // ---------------------------------------------------------------------------

  Future<ApplyOutcome> applyRemote(Map<String, dynamic> remoteRow) async {
    final table = remoteRow['table_name'];
    final syncId = remoteRow['sync_id'];
    if (table is! String || syncId is! String || syncId.isEmpty) {
      return ApplyOutcome.skipped;
    }
    if (!isKnownTable(table)) return ApplyOutcome.skipped;

    var local = await _findLocalBySyncId(table, syncId);

    // Чистим локальные копии с тем же sync_id (появлялись после старых
    // сборок): иначе одна и та же строка приезжает дважды и ломает отправку.
    if (local != null) {
      await _db.delete(
        table,
        where: 'sync_id = ? AND id != ?',
        whereArgs: <Object?>[syncId, local['id']],
      );
    }

    // Удаление с другого устройства. Удаление — такое же изменение,
    // поэтому сравниваем его время с локальным (Last Write Wins).
    if (remoteRow['deleted'] == true) {
      if (local == null) return ApplyOutcome.skipped;

      final deletionAt = asInt(remoteRow['updated_at']);
      final localTime = asInt(local['updated_at']);
      if (localTime > deletionAt) {
        // Локальная правка новее удаления: оставляем строку и поднимаем
        // её updated_at, чтобы она снова ушла в облако и победила.
        await _touch(table, local['id']);
        return ApplyOutcome.keptLocal;
      }

      await _db.delete(table, where: 'id = ?', whereArgs: <Object?>[local['id']]);
      return ApplyOutcome.deleted;
    }

    final timestamp = asInt(remoteRow['updated_at']);
    final payloadRaw = remoteRow['payload'];
    final payload = payloadRaw is Map<String, dynamic>
        ? payloadRaw
        : (payloadRaw is Map
            ? Map<String, dynamic>.from(payloadRaw)
            : const <String, dynamic>{});

    // Записи чужих комнат к нам не применяем — они не для этого устройства.
    if (!await belongsToMyRoom(table, payload)) return ApplyOutcome.skipped;

    final values = <String, dynamic>{};
    for (final column in payloadColumns[table]!) {
      if (payload.containsKey(column)) {
        values[column] = payload[column];
      }
    }

    // Внешние ключи: sync_id → локальный id.
    if (table == 'family_members') {
      values['birthday_id'] =
          await _localIdFor('birthdays', payload['birthday_sync_id']);
    } else if (table == 'meter_readings') {
      final taskId = await _localIdFor('tasks', payload['task_sync_id']);
      if (taskId == null) return ApplyOutcome.skipped; // без задачи нет смысла
      values['task_id'] = taskId;
    } else if (table == 'relations') {
      final aId = await _localIdFor('family_members', payload['a_sync_id']);
      final bId = await _localIdFor('family_members', payload['b_sync_id']);
      if (aId == null || bId == null) return ApplyOutcome.skipped;
      values['a_id'] = aId;
      values['b_id'] = bId;
    } else if (table == 'families') {
      final aId =
          await _localIdFor('family_members', payload['partner_a_sync_id']);
      final bId =
          await _localIdFor('family_members', payload['partner_b_sync_id']);
      // Союз без партнёров бессмыслен: ждём, пока приедут люди.
      if (aId == null && bId == null) return ApplyOutcome.skipped;
      values['partner_a_id'] = aId;
      values['partner_b_id'] = bId;
    } else if (table == 'family_children') {
      final familyId = await _localIdFor('families', payload['family_sync_id']);
      final childId =
          await _localIdFor('family_members', payload['child_sync_id']);
      if (familyId == null || childId == null) return ApplyOutcome.skipped;
      values['family_id'] = familyId;
      values['child_id'] = childId;
    }

    if (local == null) {
      values['sync_id'] = syncId;
      values['updated_at'] = timestamp > 0 ? timestamp : 1;

      // У категорий уникально имя: на разных устройствах одна и та же
      // категория имеет разные sync_id. Ищем совпадение по имени, иначе
      // INSERT упадёт на UNIQUE constraint.
      if (table == 'categories') {
        final name = values['name'];
        if (name is String && name.isNotEmpty) {
          final byName = await _db.query(
            'categories',
            where: 'name = ?',
            whereArgs: <Object?>[name],
            limit: 1,
          );
          if (byName.isNotEmpty) {
            await _db.update(
              'categories',
              <String, dynamic>{
                'sync_id': syncId,
                'updated_at': timestamp > 0 ? timestamp : 1,
              },
              where: 'id = ?',
              whereArgs: <Object?>[byName.first['id']],
            );
            return ApplyOutcome.adopted;
          }
        }
      }

      // REPLACE, а не INSERT: у связей уникальна тройка «кто-кому-тип».
      await _db.insert(
        table,
        values,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return ApplyOutcome.inserted;
    }

    final localTimestamp = asInt(local['updated_at']);
    // Last Write Wins: побеждает запись с большим updated_at.
    if (timestamp < localTimestamp) return ApplyOutcome.keptLocal;
    if (timestamp == localTimestamp) return ApplyOutcome.skipped;

    // updated_at передаём явно — триггер сохранит его как есть.
    values['updated_at'] = timestamp;
    await _db.update(
      table,
      values,
      where: 'id = ?',
      whereArgs: <Object?>[local['id']],
    );
    return ApplyOutcome.updated;
  }

  /// Относится ли строка к текущей комнате устройства.
  /// Древо, дни рождения, вишлист, категории, комнаты и чат — общие.
  Future<bool> belongsToMyRoom(
    String table,
    Map<String, dynamic> payload,
  ) async {
    final isScoped = roomScopedTables.contains(table);
    if (!isScoped && table != 'notes') return true;

    final myRoom = await (_roomIdProvider?.call() ?? Future<String?>.value());
    // Комната ещё не выбрана — показываем всё, чтобы не потерять данные.
    if (myRoom == null || myRoom.isEmpty) return true;

    // Семейные и расшаренные записи сервер уже проверил по RLS:
    // они принадлежат семье, а не конкретной комнате устройства.
    final visibility = payload['visibility'] as String?;
    if (visibility == 'family' || visibility == 'custom') return true;

    if (table == 'notes') {
      final shared = payload['shared'] == 1 || payload['shared'] == true;
      if (shared) return true;
    }

    return payload['room_id'] == myRoom;
  }

  // ---------------------------------------------------------------------------
  // Вспомогательные запросы
  // ---------------------------------------------------------------------------

  /// Сколько строк ждёт отправки (изменено после [since] + надгробия).
  Future<int> countPending(int since) async {
    var total = 0;
    for (final table in payloadColumns.keys) {
      try {
        final rows = await _db.rawQuery(
          'SELECT COUNT(*) AS c FROM $table WHERE updated_at > ?',
          <Object?>[since],
        );
        total += Sqflite.firstIntValue(rows) ?? 0;
      } catch (_) {
        // таблицы может не быть в очень старой или тестовой базе
      }
    }

    try {
      final tombstones = await _db.rawQuery(
        'SELECT COUNT(*) AS c FROM sync_tombstones WHERE deleted_at > ?',
        <Object?>[since],
      );
      total += Sqflite.firstIntValue(tombstones) ?? 0;
    } catch (_) {
      // нет таблицы надгробий — считаем, что удалений в очереди нет
    }
    return total;
  }

  /// Поднимает `updated_at` строки, чтобы она попала в следующую отправку.
  Future<void> _touch(String table, Object? id) async {
    await _db.update(
      table,
      <String, dynamic>{
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  Future<Map<String, dynamic>?> _findLocalBySyncId(
    String table,
    String syncId,
  ) async {
    final rows = await _db.query(
      table,
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first;
  }

  Future<String?> _syncIdFor(String table, Object? localId) async {
    if (localId == null) return null;
    final rows = await _db.query(
      table,
      columns: <String>['sync_id'],
      where: 'id = ?',
      whereArgs: <Object?>[localId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['sync_id'];
    if (value is String && value.isNotEmpty) return value;
    return null;
  }

  Future<int?> _localIdFor(String table, Object? syncId) async {
    if (syncId is! String || syncId.isEmpty) return null;
    final rows = await _db.query(
      table,
      columns: <String>['id'],
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['id'] as int?;
  }

  /// Приводит значение из JSON к int (сервер может прислать double/строку).
  static int asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }
}
