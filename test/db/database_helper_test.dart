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
      version: 4,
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

/// База версии 20 со старыми связями: отец, мать, второй (бывший) муж
/// матери и двое общих детей. Нужна для проверки переезда на модель союзов.
Future<String> _createV20Database(String path) async {
  await databaseFactoryFfi.deleteDatabase(path);
  final old = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 20,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE family_members (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT,
            relation TEXT,
            photo_path TEXT,
            birthday_id INTEGER
          )
        ''');
        await db.execute('''
          CREATE TABLE relations (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            a_id INTEGER,
            b_id INTEGER,
            type TEXT
          )
        ''');

        final father = await db.insert('family_members', <String, dynamic>{
          'name': 'Отец',
        });
        final mother = await db.insert('family_members', <String, dynamic>{
          'name': 'Мать',
        });
        final stepfather = await db.insert('family_members', <String, dynamic>{
          'name': 'Отчим',
        });
        final son = await db.insert('family_members', <String, dynamic>{
          'name': 'Сын',
        });
        final daughter = await db.insert('family_members', <String, dynamic>{
          'name': 'Дочь',
        });

        await db.insert('relations', <String, dynamic>{
          'a_id': father,
          'b_id': son,
          'type': 'father',
        });
        await db.insert('relations', <String, dynamic>{
          'a_id': mother,
          'b_id': son,
          'type': 'mother',
        });
        await db.insert('relations', <String, dynamic>{
          'a_id': father,
          'b_id': daughter,
          'type': 'father',
        });
        await db.insert('relations', <String, dynamic>{
          'a_id': mother,
          'b_id': daughter,
          'type': 'mother',
        });
        await db.insert('relations', <String, dynamic>{
          'a_id': father,
          'b_id': mother,
          'type': 'spouse',
        });
        await db.insert('relations', <String, dynamic>{
          'a_id': mother,
          'b_id': stepfather,
          'type': 'ex_spouse',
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
      expect(await db.getVersion(), 24);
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

    test('у комнаты есть код и автор', () async {
      final db = await DatabaseHelper.instance.database;
      final columns = await db.rawQuery('PRAGMA table_info(rooms)');
      final names = columns.map((c) => c['name']).toSet();

      expect(names, containsAll(<String>['pin', 'created_by', 'sync_id']));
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

    test('у сообщений есть поля статуса отправки (v22)', () async {
      final db = await DatabaseHelper.instance.database;
      final columns = await db.rawQuery('PRAGMA table_info(messages)');
      final names = columns.map((c) => c['name']).toSet();

      expect(
        names,
        containsAll(<String>['status', 'sync_state', 'sent_at', 'attempts']),
      );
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
    test('старая база v4 доводится до v24 и данные сохраняются', () async {
      final dir = await Directory.systemTemp.createTemp('family_db_test');
      final path = '${dir.path}/family_lists.db';
      await _createOldDatabase(path);

      DatabaseHelper.testPath = path;

      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), 24);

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

    test('v20 → v21 переносит родителей и брак в семьи', () async {
      final dir = await Directory.systemTemp.createTemp('family_db_test');
      final path = '${dir.path}/family_lists.db';
      await _createV20Database(path);

      DatabaseHelper.testPath = path;

      final db = await DatabaseHelper.instance.database;
      expect(await db.getVersion(), 24);

      final members = await db.query('family_members');
      final byName = <String, int>{
        for (final row in members) row['name'] as String: row['id'] as int,
      };

      final families = await db.query('families');
      // Первый брак (отец + мать) и второй, расторгнутый (мать + отчим).
      expect(families, hasLength(2));
      expect(families.any((f) => f['type'] == 'divorced'), isTrue);

      // Дети одной пары родителей попали в одну семью, а не в две.
      final links = await db.query('family_children');
      expect(links, hasLength(2), reason: 'сын и дочь, без дублей');
      expect(
        links.map((l) => l['relation_type']).toSet(),
        <String>{'birth'},
      );
      expect(
        links.map((l) => l['family_id']).toSet(),
        hasLength(1),
        reason: 'братья и сёстры в одной семье',
      );

      final parentsFamily = families.firstWhere(
        (f) =>
            (f['partner_a_id'] == byName['Отец'] &&
                f['partner_b_id'] == byName['Мать']) ||
            (f['partner_a_id'] == byName['Мать'] &&
                f['partner_b_id'] == byName['Отец']),
      );
      expect(links.first['family_id'], parentsFamily['id']);
      expect(parentsFamily['type'], 'married');

      // Синхронизация: у новых строк есть sync_id и updated_at.
      for (final row in families) {
        expect((row['sync_id'] as String?)?.isNotEmpty, isTrue);
        expect(row['updated_at'] as int, greaterThan(0));
      }

      await DatabaseHelper.resetForTests();
      await dir.delete(recursive: true);
    });

    test('повторная миграция не размножает союзы и детей', () async {
      final dir = await Directory.systemTemp.createTemp('family_db_test');
      final path = '${dir.path}/family_lists.db';
      await _createV20Database(path);

      DatabaseHelper.testPath = path;
      var db = await DatabaseHelper.instance.database;

      final familiesBefore = await db.query('families');
      final linksBefore = await db.query('family_children');

      // Имитируем повторный апдейт: ту же базу снова открывают как v20.
      await db.execute('PRAGMA user_version = 20');
      await DatabaseHelper.resetForTests();
      DatabaseHelper.testFactory = databaseFactoryFfi;
      DatabaseHelper.testPath = path;

      db = await DatabaseHelper.instance.database;

      final familiesAfter = await db.query('families');
      final linksAfter = await db.query('family_children');

      expect(familiesAfter.length, familiesBefore.length);
      expect(linksAfter.length, linksBefore.length);
      expect(
        linksAfter.map((l) => '${l['family_id']}:${l['child_id']}').toSet().length,
        linksAfter.length,
        reason: 'нет дублей связей',
      );

      await DatabaseHelper.resetForTests();
      await dir.delete(recursive: true);
    });

    test('CHECK не пропускает мусорные значения и пустой союз', () async {
      final db = await DatabaseHelper.instance.database;
      final aId = await db.insert('family_members', <String, dynamic>{
        'name': 'A',
        'relation': '',
      });
      final bId = await db.insert('family_members', <String, dynamic>{
        'name': 'B',
        'relation': '',
      });

      await expectLater(
        db.insert('families', <String, dynamic>{
          'partner_a_id': aId,
          'partner_b_id': bId,
          'type': 'любовь',
        }),
        throwsA(isA<DatabaseException>()),
      );

      await expectLater(
        db.insert('families', <String, dynamic>{'type': 'married'}),
        throwsA(isA<DatabaseException>()),
        reason: 'союз без партнёров запрещён',
      );

      final familyId = await db.insert('families', <String, dynamic>{
        'partner_a_id': aId,
        'type': 'married',
      });

      await expectLater(
        db.insert('family_children', <String, dynamic>{
          'family_id': familyId,
          'child_id': bId,
          'relation_type': 'чужой',
        }),
        throwsA(isA<DatabaseException>()),
      );
    });
  });
}

