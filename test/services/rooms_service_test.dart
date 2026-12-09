import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:family_lists/db/database_helper.dart';
import 'package:family_lists/services/rooms_service.dart';
import 'package:family_lists/sync/sync_repository.dart';

Future<Map<String, dynamic>> _insertRoom(
  Database db, {
  required String name,
  String? pin,
  String? createdBy,
  String roomSync = 'room-1',
}) async {
  final id = await db.insert('rooms', <String, dynamic>{
    'name': name,
    'pin': pin,
    'created_by': createdBy,
  });
  if (roomSync.isNotEmpty) {
    await db.update(
      'rooms',
      <String, dynamic>{'sync_id': roomSync},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }
  return (await db.query('rooms', where: 'id = ?', whereArgs: <Object?>[id])).first;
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

  group('код комнаты в облаке', () {
    test('pinFor возвращает код и null, если его нет', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'С кодом', pin: '4321', roomSync: 'r-pin');
      await _insertRoom(db, name: 'Без кода', roomSync: 'r-open');

      expect(await RoomsService.pinFor('r-pin'), '4321');
      expect(await RoomsService.pinFor('r-open'), isNull);
      expect(await RoomsService.pinFor('нет-такой'), isNull);
    });

    test('setPin сохраняет и снимает код', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(db, name: 'Комната', roomSync: 'r-1');

      await RoomsService.setPin('r-1', '1234', createdBy: 'member-1');
      expect(await RoomsService.pinFor('r-1'), '1234');
      expect(await RoomsService.creatorOf('r-1'), 'member-1');

      await RoomsService.setPin('r-1', null);
      expect(await RoomsService.pinFor('r-1'), isNull);
    });

    test('код уходит в облако вместе с комнатой', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertRoom(
        db,
        name: 'Комната',
        pin: '9876',
        createdBy: 'member-1',
        roomSync: 'r-sync',
      );

      final repo = SyncRepository(db, roomIdProvider: () async => null);
      final changes = await repo.collectChanges('rooms', 0);

      final ours =
          changes.where((row) => row['sync_id'] == 'r-sync').toList();

      expect(ours, hasLength(1));
      final payload = ours.first['payload'] as Map<String, dynamic>;
      expect(payload['pin'], '9876');
      expect(payload['created_by'], 'member-1');
      expect(payload['name'], 'Комната');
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
}
