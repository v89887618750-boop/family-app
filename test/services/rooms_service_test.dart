import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:family_lists/db/database_helper.dart';
import 'package:family_lists/services/rooms_service.dart';
import 'package:family_lists/sync/sync_repository.dart';

Future<Map<String, dynamic>> _insertRoom(
  Database db, {
  required String name,
  String roomSync = 'room-1',
}) async {
  final id = await db.insert('rooms', <String, dynamic>{'name': name});
  if (roomSync.isNotEmpty) {
    await db.update(
      'rooms',
      <String, dynamic>{'sync_id': roomSync},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }
  return (await db.query('rooms', where: 'id = ?', whereArgs: <Object?>[id]))
      .first;
}

void main() {
  sqfliteFfiInit();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DatabaseHelper.testFactory = databaseFactoryFfi;
    DatabaseHelper.testPath = inMemoryDatabasePath;
  });

  tearDown(() async {
    await DatabaseHelper.resetForTests();
  });

  group('комнаты как папки', () {
    test('bySyncId находит комнату', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'Квартира', roomSync: 'r-home');

      final room = await RoomsService.bySyncId('r-home');
      expect(room, isNotNull);
      expect(room!['name'], 'Квартира');
      expect(await RoomsService.bySyncId('нет-такой'), isNull);
    });

    test('в облако уходит только имя — паролей больше нет', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'Дача', roomSync: 'r-dacha');

      final repo = SyncRepository(db, roomIdProvider: () async => null);
      final changes = await repo.collectChanges('rooms', 0);
      final ours =
          changes.where((row) => row['sync_id'] == 'r-dacha').toList();

      expect(ours, hasLength(1));
      final payload = ours.first['payload'] as Map<String, dynamic>;
      expect(payload['name'], 'Дача');
      expect(payload.containsKey('pin'), isFalse);
      expect(payload.containsKey('created_by'), isFalse);
    });
  });

  group('удаление пустой комнаты', () {
    test('itemsCount считает только записи своей комнаты', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'A', roomSync: 'r-a');

      await db.insert('tasks', <String, dynamic>{
        'title': 'A1',
        'category': 'Дом',
        'periodicity': 'Один раз',
        'room_id': 'r-a',
      });
      await db.insert('purchases', <String, dynamic>{
        'title': 'A2',
        'category': 'Дом',
        'periodicity': 'Один раз',
        'room_id': 'r-a',
      });
      await db.insert('tasks', <String, dynamic>{
        'title': 'B1',
        'category': 'Дом',
        'periodicity': 'Один раз',
        'room_id': 'r-b',
      });

      expect(await RoomsService.itemsCount('r-a'), 2);
      expect(await RoomsService.itemsCount('r-b'), 1);
    });

    test('deleteIfEmpty не удаляет комнату с данными', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'A', roomSync: 'r-a');
      await db.insert('notes', <String, dynamic>{
        'title': 'Заметка',
        'content': 'Текст',
        'date': '2026-01-01',
        'room_id': 'r-a',
      });

      expect(await RoomsService.deleteIfEmpty('r-a'), isFalse);
      expect(await RoomsService.bySyncId('r-a'), isNotNull);
    });

    test('deleteIfEmpty удаляет пустую комнату и пишет надгробие', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'Пустая', roomSync: 'r-empty');

      expect(await RoomsService.deleteIfEmpty('r-empty'), isTrue);
      expect(await RoomsService.bySyncId('r-empty'), isNull);

      final tombstones = await db.query(
        'sync_tombstones',
        where: 'table_name = ?',
        whereArgs: <Object?>['rooms'],
      );
      expect(tombstones, isNotEmpty);
    });
  });

  group('видимость пространств', () {
    test('комната по умолчанию личная', () async {
      final db = await DatabaseHelper.instance.database;
      final room = await _insertRoom(db, name: 'Личное', roomSync: 'r-personal');

      expect(room['visibility'], 'private');
    });

    test('attachToFamily привязывает комнаты к семье', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'Квартира', roomSync: 'r-home');

      await RoomsService.attachToFamily('fam-1');

      final room = await RoomsService.bySyncId('r-home');
      expect(room!['family_id'], 'fam-1');
      expect(room['visibility'], 'private');
    });

    test('setVisibility переключает на общее', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'Общее', roomSync: 'r-shared');

      await RoomsService.setVisibility('r-shared', 'family');

      final room = await RoomsService.bySyncId('r-shared');
      expect(room!['visibility'], 'family');
    });

    test('задачи наследуют видимость и семью от комнаты', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'Дача', roomSync: 'r-dacha');
      await RoomsService.attachToFamily('fam-2');
      await RoomsService.setVisibility('r-dacha', 'family');

      await db.insert('tasks', <String, dynamic>{
        'title': 'Полить цветы',
        'category': 'Дом',
        'periodicity': 'Один раз',
        'room_id': 'r-dacha',
      });

      final repo = SyncRepository(db, roomIdProvider: () async => 'r-dacha');
      final changes = await repo.collectChanges('tasks', 0);

      expect(changes, isNotEmpty);
      final payload = changes.first['payload'] as Map<String, dynamic>;
      expect(payload['family_id'], 'fam-2');
      expect(payload['visibility'], 'family');
    });
  });
}
