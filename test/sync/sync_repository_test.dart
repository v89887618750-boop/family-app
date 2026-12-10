import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:family_lists/sync/sync_repository.dart';

/// Минимальная схема, повторяющая нужные колонки реальной базы.
/// Тесты гоняются на настоящем SQLite (in-memory), поэтому проверяется
/// именно тот SQL, который выполняется на телефоне.
const List<String> _schema = <String>[
  '''
  CREATE TABLE tasks (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    title TEXT,
    category TEXT,
    periodicity TEXT,
    isCompleted INTEGER DEFAULT 0,
    due_date TEXT,
    due_time TEXT,
    reading_value TEXT,
    room_id TEXT,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE categories (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT UNIQUE,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE birthdays (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT,
    date TEXT,
    category TEXT,
    remind_days INTEGER DEFAULT 1,
    photo_path TEXT,
    death_date TEXT,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE family_members (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    name TEXT,
    relation TEXT,
    photo_path TEXT,
    birthday_id INTEGER,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE relations (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    a_id INTEGER,
    b_id INTEGER,
    type TEXT,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0,
    UNIQUE(a_id, b_id, type)
  )
  ''',
  '''
  CREATE TABLE families (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    partner_a_id INTEGER,
    partner_b_id INTEGER,
    type TEXT,
    start_date TEXT,
    end_date TEXT,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE family_children (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    family_id INTEGER NOT NULL,
    child_id INTEGER NOT NULL,
    relation_type TEXT DEFAULT 'birth',
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE messages (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    author_name TEXT,
    author_sync_id TEXT,
    text TEXT NOT NULL,
    created_at TEXT,
    kind TEXT DEFAULT 'text',
    photo_url TEXT,
    photo_path TEXT,
    status TEXT DEFAULT 'sent',
    sync_state TEXT DEFAULT 'synced',
    sent_at TEXT,
    attempts INTEGER DEFAULT 0,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE meter_readings (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    task_id INTEGER,
    reading_value TEXT,
    date TEXT,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE notes (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    title TEXT,
    content TEXT,
    date TEXT,
    color INTEGER DEFAULT 0,
    category TEXT,
    photo_path TEXT,
    room_id TEXT,
    shared INTEGER DEFAULT 0,
    sync_id TEXT,
    updated_at INTEGER DEFAULT 0
  )
  ''',
  '''
  CREATE TABLE sync_tombstones (
    sync_id TEXT PRIMARY KEY,
    table_name TEXT NOT NULL,
    deleted_at INTEGER NOT NULL
  )
  ''',
];

Future<Database> _openDb() async {
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
  for (final statement in _schema) {
    await db.execute(statement);
  }
  return db;
}

Map<String, dynamic> _taskRow({
  String syncId = 'task-sync-1',
  String roomId = 'room-A',
  int updatedAt = 100,
  String title = 'Купить хлеб',
  bool deleted = false,
}) {
  return <String, dynamic>{
    'sync_id': syncId,
    'table_name': 'tasks',
    'updated_at': updatedAt,
    'deleted': deleted,
    'payload': <String, dynamic>{
      'title': title,
      'category': 'Дом',
      'periodicity': 'Один раз',
      'isCompleted': 0,
      'room_id': roomId,
    },
  };
}

void main() {
  sqfliteFfiInit();

  late Database db;
  late SyncRepository repo;

  setUp(() async {
    db = await _openDb();
    repo = SyncRepository(db, roomIdProvider: () async => 'room-A');
  });

  tearDown(() async {
    await db.close();
  });

  group('applyRemote: вставка и обновление', () {
    test('новая строка вставляется с sync_id и updated_at', () async {
      final outcome = await repo.applyRemote(_taskRow());

      expect(outcome, ApplyOutcome.inserted);
      final rows = await db.query('tasks');
      expect(rows, hasLength(1));
      expect(rows.first['title'], 'Купить хлеб');
      expect(rows.first['sync_id'], 'task-sync-1');
      expect(rows.first['updated_at'], 100);
    });

    test('более свежая строка обновляет локальную', () async {
      await repo.applyRemote(_taskRow(updatedAt: 100));
      final outcome = await repo.applyRemote(
        _taskRow(updatedAt: 200, title: 'Купить молоко'),
      );

      expect(outcome, ApplyOutcome.updated);
      final rows = await db.query('tasks');
      expect(rows, hasLength(1));
      expect(rows.first['title'], 'Купить молоко');
      expect(rows.first['updated_at'], 200);
    });

    test('старая строка не перетирает более новую (last-write-wins)', () async {
      await repo.applyRemote(_taskRow(updatedAt: 300, title: 'Свежая'));
      final outcome = await repo.applyRemote(
        _taskRow(updatedAt: 100, title: 'Устаревшая'),
      );

      expect(outcome, ApplyOutcome.keptLocal);
      final rows = await db.query('tasks');
      expect(rows.first['title'], 'Свежая');
      expect(rows.first['updated_at'], 300);
    });

    test('равное updated_at ничего не меняет', () async {
      await repo.applyRemote(_taskRow(updatedAt: 300, title: 'Первая'));
      final outcome = await repo.applyRemote(
        _taskRow(updatedAt: 300, title: 'Вторая'),
      );

      expect(outcome, ApplyOutcome.skipped);
      expect((await db.query('tasks')).first['title'], 'Первая');
    });

    test('дубли с одинаковым sync_id схлопываются в одну строку', () async {
      await db.insert('tasks', <String, dynamic>{
        'title': 'Старый дубль',
        'sync_id': 'task-sync-1',
        'updated_at': 50,
      });
      await db.insert('tasks', <String, dynamic>{
        'title': 'Второй дубль',
        'sync_id': 'task-sync-1',
        'updated_at': 60,
      });
      expect(await db.query('tasks'), hasLength(2));

      await repo.applyRemote(_taskRow(updatedAt: 400));

      final rows = await db.query('tasks');
      expect(rows, hasLength(1));
      expect(rows.first['title'], 'Купить хлеб');
    });
  });

  group('applyRemote: удаление и фильтры', () {
    test('deleted=true удаляет локальную строку', () async {
      await repo.applyRemote(_taskRow());

      final outcome = await repo.applyRemote(
        <String, dynamic>{
          'sync_id': 'task-sync-1',
          'table_name': 'tasks',
          'updated_at': 500,
          'deleted': true,
          'payload': <String, dynamic>{},
        },
      );

      expect(outcome, ApplyOutcome.deleted);
      expect(await db.query('tasks'), isEmpty);
    });

    test('удаление старше локальной правки не теряет данные', () async {
      await repo.applyRemote(
        _taskRow(updatedAt: 500, title: 'Правка после удаления'),
      );

      final outcome = await repo.applyRemote(<String, dynamic>{
        'sync_id': 'task-sync-1',
        'table_name': 'tasks',
        'updated_at': 100, // удаление случилось раньше локальной правки
        'deleted': true,
        'payload': <String, dynamic>{},
      });

      expect(outcome, ApplyOutcome.keptLocal);
      final rows = await db.query('tasks');
      expect(rows, hasLength(1));
      expect(rows.first['title'], 'Правка после удаления');
      // updated_at поднят, чтобы строка ушла обратно в облако и победила.
      expect(rows.first['updated_at'], greaterThan(500));
    });

    test('строка чужой комнаты не применяется', () async {
      final outcome = await repo.applyRemote(_taskRow(roomId: 'room-B'));

      expect(outcome, ApplyOutcome.skipped);
      expect(await db.query('tasks'), isEmpty);
    });

    test('общая заметка из чужой комнаты применяется (shared=1)', () async {
      final outcome = await repo.applyRemote(<String, dynamic>{
        'sync_id': 'note-sync-1',
        'table_name': 'notes',
        'updated_at': 100,
        'deleted': false,
        'payload': <String, dynamic>{
          'title': 'Борщ',
          'content': 'Рецепт',
          'room_id': 'room-B',
          'shared': 1,
        },
      });

      expect(outcome, ApplyOutcome.inserted);
      final rows = await db.query('notes');
      expect(rows, hasLength(1));
      expect(rows.first['title'], 'Борщ');
    });

    test('неизвестная таблица пропускается', () async {
      final outcome = await repo.applyRemote(<String, dynamic>{
        'sync_id': 'x',
        'table_name': 'unknown_table',
        'updated_at': 1,
        'deleted': false,
        'payload': <String, dynamic>{},
      });

      expect(outcome, ApplyOutcome.skipped);
    });
  });

  group('applyRemote: особые случаи', () {
    test('категория с тем же именем получает sync_id из облака', () async {
      await db.insert('categories', <String, dynamic>{
        'name': 'Дом',
        'sync_id': 'cat-local',
        'updated_at': 10,
      });

      final outcome = await repo.applyRemote(<String, dynamic>{
        'sync_id': 'cat-cloud',
        'table_name': 'categories',
        'updated_at': 200,
        'deleted': false,
        'payload': <String, dynamic>{'name': 'Дом'},
      });

      expect(outcome, ApplyOutcome.adopted);
      final rows = await db.query('categories');
      expect(rows, hasLength(1));
      expect(rows.first['sync_id'], 'cat-cloud');
      expect(rows.first['updated_at'], 200);
    });

    test('связь родства переводит sync_id в локальные id', () async {
      final fatherId = await db.insert('family_members', <String, dynamic>{
        'name': 'Отец',
        'sync_id': 'member-father',
        'updated_at': 1,
      });
      final childId = await db.insert('family_members', <String, dynamic>{
        'name': 'Сын',
        'sync_id': 'member-child',
        'updated_at': 1,
      });

      final outcome = await repo.applyRemote(<String, dynamic>{
        'sync_id': 'rel-1',
        'table_name': 'relations',
        'updated_at': 100,
        'deleted': false,
        'payload': <String, dynamic>{
          'type': 'father',
          'a_sync_id': 'member-father',
          'b_sync_id': 'member-child',
        },
      });

      expect(outcome, ApplyOutcome.inserted);
      final rows = await db.query('relations');
      expect(rows, hasLength(1));
      expect(rows.first['a_id'], fatherId);
      expect(rows.first['b_id'], childId);
      expect(rows.first['type'], 'father');
    });

    test('показание без задачи пропускается', () async {
      final outcome = await repo.applyRemote(<String, dynamic>{
        'sync_id': 'meter-1',
        'table_name': 'meter_readings',
        'updated_at': 100,
        'deleted': false,
        'payload': <String, dynamic>{
          'reading_value': '1234',
          'task_sync_id': 'no-such-task',
        },
      });

      expect(outcome, ApplyOutcome.skipped);
      expect(await db.query('meter_readings'), isEmpty);
    });

    test('член семьи получает локальный birthday_id', () async {
      final birthdayId = await db.insert('birthdays', <String, dynamic>{
        'name': 'День рождения',
        'date': '1990-01-01',
        'category': 'Я',
        'sync_id': 'bday-1',
        'updated_at': 1,
      });

      await repo.applyRemote(<String, dynamic>{
        'sync_id': 'member-1',
        'table_name': 'family_members',
        'updated_at': 100,
        'deleted': false,
        'payload': <String, dynamic>{
          'name': 'Владимир',
          'relation': 'Я',
          'birthday_sync_id': 'bday-1',
        },
      });

      final rows = await db.query('family_members');
      expect(rows.first['birthday_id'], birthdayId);
    });
  });

test('семейная запись чужой комнаты не отбрасывается', () async {
      final familyRow = <String, dynamic>{
        'room_id': 'room-B',
        'visibility': 'family',
      };
      final privateRow = <String, dynamic>{
        'room_id': 'room-B',
        'visibility': 'private',
      };

      expect(await repo.belongsToMyRoom('tasks', familyRow), isTrue);
      expect(await repo.belongsToMyRoom('tasks', privateRow), isFalse);
    });

  group('collectChanges и collectTombstones', () {
    test('в отправку попадают только строки новее since', () async {
      await db.insert('tasks', <String, dynamic>{
        'title': 'Старая',
        'sync_id': 'task-old',
        'updated_at': 10,
        'room_id': 'room-A',
      });
      await db.insert('tasks', <String, dynamic>{
        'title': 'Новая',
        'sync_id': 'task-new',
        'updated_at': 100,
        'room_id': 'room-A',
      });

      final changes = await repo.collectChanges('tasks', 50);

      expect(changes, hasLength(1));
      expect(changes.first['sync_id'], 'task-new');
      expect(changes.first['deleted'], isFalse);
      expect((changes.first['payload'] as Map)['title'], 'Новая');
    });

    test('строки чужой комнаты не уходят в облако', () async {
      await db.insert('tasks', <String, dynamic>{
        'title': 'Чужая',
        'sync_id': 'task-other',
        'updated_at': 100,
        'room_id': 'room-B',
      });

      final changes = await repo.collectChanges('tasks', 0);
      expect(changes, isEmpty);
    });

    test('внешний ключ дня рождения передаётся как sync_id', () async {
      final birthdayId = await db.insert('birthdays', <String, dynamic>{
        'name': 'День рождения',
        'date': '1990-01-01',
        'category': 'Я',
        'sync_id': 'bday-9',
        'updated_at': 5,
      });
      await db.insert('family_members', <String, dynamic>{
        'name': 'Владимир',
        'relation': 'Я',
        'birthday_id': birthdayId,
        'sync_id': 'member-9',
        'updated_at': 100,
      });

      final changes = await repo.collectChanges('family_members', 50);
      expect(changes, hasLength(1));
      expect(
        (changes.first['payload'] as Map)['birthday_sync_id'],
        'bday-9',
      );
    });

    test('надгробия уходят как deleted=true', () async {
      await db.insert('sync_tombstones', <String, dynamic>{
        'sync_id': 'task-dead',
        'table_name': 'tasks',
        'deleted_at': 300,
      });

      final tombstones = await repo.collectTombstones(100);

      expect(tombstones, hasLength(1));
      expect(tombstones.first['sync_id'], 'task-dead');
      expect(tombstones.first['deleted'], isTrue);
      expect(tombstones.first['updated_at'], 300);
    });

    test('надгробия старше since не отправляются', () async {
      await db.insert('sync_tombstones', <String, dynamic>{
        'sync_id': 'old-dead',
        'table_name': 'tasks',
        'deleted_at': 10,
      });

      expect(await repo.collectTombstones(100), isEmpty);
    });

    test('countPending считает изменённые строки и надгробия', () async {
      await db.insert('tasks', <String, dynamic>{
        'title': 'Старая',
        'sync_id': 'p-old',
        'updated_at': 10,
        'room_id': 'room-A',
      });
      await db.insert('tasks', <String, dynamic>{
        'title': 'Новая',
        'sync_id': 'p-new',
        'updated_at': 100,
        'room_id': 'room-A',
      });
      await db.insert('sync_tombstones', <String, dynamic>{
        'sync_id': 'p-dead',
        'table_name': 'tasks',
        'deleted_at': 300,
      });

      expect(await repo.countPending(50), 2);
      expect(await repo.countPending(0), 3);
      expect(await repo.countPending(1000), 0);
    });
  });

  group('messages: очередь чата и общая синхронизация', () {
    test('pending не уходит общей синхронизацией, sent уходит', () async {
      await db.insert('messages', <String, dynamic>{
        'author_name': 'Я',
        'text': 'в очереди',
        'created_at': '2026-01-01T10:00:00',
        'kind': 'text',
        'status': 'pending',
        'sync_id': 'm-pending',
        'updated_at': 10,
      });
      await db.insert('messages', <String, dynamic>{
        'author_name': 'Я',
        'text': 'отправлено',
        'created_at': '2026-01-01T10:01:00',
        'kind': 'text',
        'status': 'sent',
        'sync_id': 'm-sent',
        'updated_at': 11,
      });

      final changes = await repo.collectChanges('messages', 0);

      expect(changes, hasLength(1));
      expect(changes.first['sync_id'], 'm-sent');
    });
  });

  group('families: ссылки через sync_id', () {
    test('исходящий союз передаёт партнёров по sync_id', () async {
      final aId = await db.insert('family_members', <String, dynamic>{
        'name': 'Отец',
        'sync_id': 'p-a',
        'updated_at': 1,
      });
      final bId = await db.insert('family_members', <String, dynamic>{
        'name': 'Мать',
        'sync_id': 'p-b',
        'updated_at': 1,
      });
      await db.insert('families', <String, dynamic>{
        'partner_a_id': aId,
        'partner_b_id': bId,
        'type': 'married',
        'sync_id': 'fam-1',
        'updated_at': 5,
      });

      final changes = await repo.collectChanges('families', 0);

      expect(changes, hasLength(1));
      final payload = changes.first['payload'] as Map<String, dynamic>;
      expect(payload['partner_a_sync_id'], 'p-a');
      expect(payload['partner_b_sync_id'], 'p-b');
      expect(payload['type'], 'married');
    });

    test('входящий союз находит партнёров по sync_id', () async {
      final aId = await db.insert('family_members', <String, dynamic>{
        'name': 'Отец',
        'sync_id': 'p-a',
        'updated_at': 1,
      });
      final bId = await db.insert('family_members', <String, dynamic>{
        'name': 'Мать',
        'sync_id': 'p-b',
        'updated_at': 1,
      });

      final outcome = await repo.applyRemote(<String, dynamic>{
        'sync_id': 'fam-remote',
        'table_name': 'families',
        'updated_at': 10,
        'deleted': false,
        'payload': <String, dynamic>{
          'type': 'divorced',
          'partner_a_sync_id': 'p-a',
          'partner_b_sync_id': 'p-b',
        },
      });

      expect(outcome, ApplyOutcome.inserted);
      final row = (await db.query('families')).first;
      expect(row['partner_a_id'], aId);
      expect(row['partner_b_id'], bId);
      expect(row['type'], 'divorced');
    });

    test('союз без известных партнёров пропускается', () async {
      final outcome = await repo.applyRemote(<String, dynamic>{
        'sync_id': 'fam-orphan',
        'table_name': 'families',
        'updated_at': 10,
        'deleted': false,
        'payload': <String, dynamic>{
          'type': 'married',
          'partner_a_sync_id': 'нет-такого',
          'partner_b_sync_id': null,
        },
      });

      expect(outcome, ApplyOutcome.skipped);
      expect(await db.query('families'), isEmpty);
    });
  });
}
