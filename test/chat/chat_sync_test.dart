import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:family_lists/chat/chat_sync.dart';
import 'package:family_lists/db/database_helper.dart';

void main() {
  sqfliteFfiInit();

  setUp(() {
    DatabaseHelper.testFactory = databaseFactoryFfi;
    DatabaseHelper.testPath = inMemoryDatabasePath;
  });

  tearDown(() async {
    await DatabaseHelper.resetForTests();
  });

  test('enqueue кладёт сообщение локально со статусом pending', () async {
    final id = await ChatSync.enqueue(
      text: 'Привет',
      authorName: 'Я',
      authorSyncId: 'me',
    );

    final db = await DatabaseHelper.instance.database;
    final row = (await db.query(
      'messages',
      where: 'id = ?',
      whereArgs: <Object?>[id],
    ))
        .first;

    expect(row['text'], 'Привет');
    expect(row['status'], 'pending');
    expect(row['sync_state'], 'new');
    expect(row['attempts'], 0);
    expect((row['sync_id'] as String?)?.isNotEmpty, isTrue);
    expect(await ChatSync.pendingCount(), 1);
    expect(await ChatSync.failedCount(), 0);
  });

  test('без входа в аккаунт очередь не уходит, но и не теряется', () async {
    await ChatSync.enqueue(
      text: 'Офлайн',
      authorName: 'Я',
      authorSyncId: 'me',
    );

    final result = await ChatSync.flush();

    expect(result.sent, 0);
    expect(result.remaining, 1);

    final db = await DatabaseHelper.instance.database;
    final row = (await db.query('messages')).first;
    expect(row['status'], 'pending', reason: 'ждёт сети и аккаунта');
    expect(row['attempts'], 0, reason: 'попытки не тратятся без сети');
  });

  test('сообщение с фото тоже попадает в очередь', () async {
    await ChatSync.enqueue(
      text: '📷 Фото',
      photoPath: '/нет/такого/файла.jpg',
      kind: 'photo',
      authorName: 'Я',
      authorSyncId: 'me',
    );

    final db = await DatabaseHelper.instance.database;
    final row = (await db.query('messages')).first;
    expect(row['kind'], 'photo');
    expect(row['photo_path'], '/нет/такого/файла.jpg');
    expect(row['status'], 'pending');
  });
}
