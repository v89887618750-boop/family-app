import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';

/// Резервная копия всех данных: экспорт в JSON и восстановление обратно.
///
/// Копируются все синхронизируемые таблицы плюс «надгробия» удалений.
/// Импорт заменяет локальные данные содержимым файла — поэтому вызывать
/// его нужно только после подтверждения пользователя.
class BackupService {
  BackupService._();

  /// В каком порядке таблицы восстанавливать (родители раньше детей).
  static List<String> get _tables => <String>[
        ...DatabaseHelper.syncTables,
        'sync_tombstones',
      ];

  static Future<Map<String, dynamic>> buildBackup() async {
    final db = await DatabaseHelper.instance.database;

    final tables = <String, dynamic>{};
    for (final table in _tables) {
      tables[table] = await db.query(table);
    }

    return <String, dynamic>{
      'app': 'family_lists',
      'backup_version': 1,
      'schema': 16,
      'created_at': DateTime.now().toIso8601String(),
      'tables': tables,
    };
  }

  static Future<String> buildBackupJson() async {
    final data = await buildBackup();
    return const JsonEncoder.withIndent('  ').convert(data);
  }

  /// Собирает копию и пишет её во временный файл. Возвращает путь.
  static Future<String> writeBackupFile() async {
    final json = await buildBackupJson();
    final dir = await getTemporaryDirectory();

    final now = DateTime.now();
    final stamp = '${now.year}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}-'
        '${now.hour.toString().padLeft(2, '0')}'
        '${now.minute.toString().padLeft(2, '0')}';

    final file = File(p.join(dir.path, 'family-backup-$stamp.json'));
    await file.writeAsString(json);
    return file.path;
  }

  /// Восстанавливает данные из JSON. Возвращает число восстановленных строк.
  static Future<int> importFromJson(String raw) async {
    final dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      throw const FormatException('Это не похоже на файл резервной копии');
    }

    if (decoded is! Map) {
      throw const FormatException('Это не похоже на файл резервной копии');
    }
    final dynamic tablesRaw = decoded['tables'];
    if (tablesRaw is! Map) {
      throw const FormatException('В файле нет раздела «tables»');
    }

    final db = await DatabaseHelper.instance.database;
    var imported = 0;

    await db.transaction((txn) async {
      for (final table in _tables) {
        final dynamic rowsRaw = tablesRaw[table];
        if (rowsRaw is! List) continue;

        // Удаляем текущее содержимое таблицы через «надгробия», чтобы
        // удаление разошлось по другим устройствам, а затем заливаем копию.
        final existing = await txn.query(table, columns: ['sync_id']);
        for (final row in existing) {
          final syncId = row['sync_id'];
          if (syncId is String && syncId.isNotEmpty) {
            await txn.insert(
              'sync_tombstones',
              <String, dynamic>{
                'sync_id': syncId,
                'table_name': table,
                'deleted_at': DateTime.now().millisecondsSinceEpoch,
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
        await txn.delete(table);

        for (final row in rowsRaw) {
          if (row is! Map) continue;
          final values = <String, dynamic>{};
          row.forEach((key, value) {
            if (key is String) values[key] = value;
          });
          if (values.isEmpty) continue;

          // Для sync_tombstones конфликт по sync_id — просто пропускаем.
          await txn.insert(
            table,
            values,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          imported++;
        }
      }
    });

    return imported;
  }
}
