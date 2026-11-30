import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:family_lists/db/database_helper.dart';
import 'package:family_lists/sync/sync_db.dart';

/// Создаёт «старую» базу (версия 5) на диске: одна таблица tasks без
/// половины колонок. Нужна для проверки миграций.
Future<String> _createOldDatabase(String path) async {
  await databaseFactoryFfi.deleteDatabase(path);
  final old = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 5,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE tasks (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            title TEXT NOT NULL,
            category TEXT NOT NULL,
            periodicity TEXT NOT NULL,
            isCompleted INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.insert('tasks', <String, dynamic>{
          'title': 'Старое дело',
          'category': 'Дом',
          'periodicity': 'Один раз',
          'isCompleted': 0,
        });
      },
    ),
  );
  await old.close();
  return path;
}

void main() {
  sqfliteFfiInit();

  setUp(() {
    DatabaseHelper.testFactory = databaseFactoryFfi;
    DatabaseHelper.testPath = inMemoryDatabasePath;
  });

  tearDown(() async {
    await DatabaseHelper.resetForTests();
  });

  group('схема и создание базы', () {
    test('открывается актуальная версия схемы', () async {
      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), 19);
    });

    test('базовые категории засеяны', () async {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('categories', orderBy: 'name ASC');
      final names = rows.map((r) => r['name'] as String).toList();

      expect(names, contains('Общее'));
      expect(names, contains('Дом'));
      expect(names, contains('Семья'));
      expect(names.toSet().length, names.length, reason: 'без дублей');
    });

    test('создаётся комната по умолчанию', () async {
      final db = await DatabaseHelper.instance.database;
      final rooms = await db.query('rooms');

      expect(rooms, hasLength(1));
      expect((rooms.first['sync_id'] as String?)?.isNotEmpty, isTrue);
    });

    test('внешние ключи включены', () async {
      final db = await DatabaseHelper.instance.database;
      final result = await db.rawQuery('PRAGMA foreign_keys');
      expect(result.first.values.first, 1);
    });

    test('таблица надгробий и метаданных синхронизации есть', () async {
      final db = await DatabaseHelper.instance.database;
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table'",
      );
      final names = tables.map((t) => t['name']).toSet();

      expect(names, contains('sync_tombstones'));
      expect(names, contains('sync_meta'));
      expect(names, contains('rooms'));
      expect(names, contains('messages'));
    });
  });

  group('CRUD и триггеры синхронизации', () {
    test('insert задачи заполняет sync_id и updated_at', () async {
      final db = await DatabaseHelper.instance.database;
      final id = await db.insert('tasks', <String, dynamic>{
        'title': 'Полить цветы',
        'category': 'Дом',
        'periodicity': 'Один раз',
      });

      final row = (await db.query('tasks', where: 'id = ?', whereArgs: [id])).first;

      expect(row['title'], 'Полить цветы');
      expect((row['sync_id'] as String?)?.length, greaterThan(10));
      expect(row['updated_at'] as int, greaterThan(0));
    });

    test('update поднимает updated_at', () async {
      final db = await DatabaseHelper.instance.database;
      final id = await db.insert('tasks', <String, dynamic>{
        'title': 'Черновик',
        'category': 'Дом',
        'periodicity': 'Один раз',
      });
      final before = (await db.query('tasks', where: 'id = ?', whereArgs: [id]))
          .first['updated_at'] as int;

      await Future<void>.delayed(const Duration(milliseconds: 5));
      await db.update(
        'tasks',
        <String, dynamic>{'title': 'Готово'},
        where: 'id = ?',
        whereArgs: [id],
      );
      final after = (await db.query('tasks', where: 'id = ?', whereArgs: [id]))
          .first['updated_at'] as int;

      expect(after, greaterThan(before));
    });

    test('SyncDb.deleteRow удаляет строку и пишет надгробие', () async {
      final db = await DatabaseHelper.instance.database;
      final id = await db.insert('tasks', <String, dynamic>{
        'title': 'Удалить меня',
        'category': 'Дом',
        'periodicity': 'Один раз',
      });
      final syncId = (await db.query('tasks', where: 'id = ?', whereArgs: [id]))
          .first['sync_id'] as String;

      await SyncDb.deleteRow(db, 'tasks', id);

      expect(await db.query('tasks', where: 'id = ?', whereArgs: [id]), isEmpty);
      final tombstones = await db.query(
        'sync_tombstones',
        where: 'sync_id = ?',
        whereArgs: [syncId],
      );
      expect(tombstones, hasLength(1));
      expect(tombstones.first['table_name'], 'tasks');
    });

    test('удаление члена семьи не ломает связи (CASCADE)', () async {
      final db = await DatabaseHelper.instance.database;
      final birthdayId = await db.insert('birthdays', <String, dynamic>{
        'name': 'ДР',
        'date': '01-01-1990',
        'category': 'Я',
      });
      final memberId = await db.insert('family_members', <String, dynamic>{
        'name': 'Владимир',
        'relation': 'Я',
        'birthday_id': birthdayId,
      });
      await db.insert('relations', <String, dynamic>{
        'a_id': memberId,
        'b_id': memberId,
        'type': 'spouse',
      });

      await db.delete('family_members', where: 'id = ?', whereArgs: [memberId]);

      expect(await db.query('relations'), isEmpty);
    });
  });

  group('миграции', () {
    test('старая база v5 доводится до v19 и данные сохраняются', () async {
      final dir = await Directory.systemTemp.createTemp('family_db_test');
      final path = '${dir.path}/family_lists.db';
      await _createOldDatabase(path);

      DatabaseHelper.testPath = path;

      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), 19);

      // Колонки, которых не было в v5, появились.
      final columns = await db.rawQuery('PRAGMA table_info(tasks)');
      final names = columns.map((c) => c['name']).toSet();
      expect(names, containsAll(<String>['due_date', 'due_time', 'room_id', 'sync_id', 'updated_at']));

      // Старая строка не потерялась и получила sync_id.
      final tasks = await db.query('tasks');
      expect(tasks, hasLength(1));
      expect(tasks.first['title'], 'Старое дело');
      expect((tasks.first['sync_id'] as String?)?.isNotEmpty, isTrue);

      // Комната создана, и старая запись к ней привязана.
      final rooms = await db.query('rooms');
      expect(rooms, hasLength(1));
      expect(tasks.first['room_id'], rooms.first['sync_id']);

      await DatabaseHelper.resetForTests();
      await dir.delete(recursive: true);
    });
  });
}
