import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:family_lists/db/database_helper.dart';
import 'package:family_lists/gazette/gazette_models.dart';
import 'package:family_lists/gazette/gazette_repository.dart';

GazetteDraft _draft({
  String room = 'room-1',
  String body = 'Текст записи',
  GazetteCategory category = GazetteCategory.news,
  bool pinned = false,
  bool important = false,
  String? title,
}) {
  return GazetteDraft(
    roomId: room,
    authorId: 'author-1',
    authorName: 'Иван',
    category: category,
    title: title,
    body: body,
    isPinned: pinned,
    isImportant: important,
  );
}

void main() {
  sqfliteFfiInit();

  late GazetteRepository repo;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DatabaseHelper.testFactory = databaseFactoryFfi;
    DatabaseHelper.testPath = inMemoryDatabasePath;
    repo = GazetteRepository();
    try {
      await DatabaseHelper.instance.database;
    } catch (e) {
      fail('Error: DB open failed: $e');
    }
  });

  tearDown(() async {
    await DatabaseHelper.resetForTests();
  });

  group('лента', () {
    test('создаёт запись и возвращает её в ленте', () async {
      GazettePost created;
      try {
        created = await repo.create(_draft(title: 'Привет'));
      } catch (e) {
        fail('Error: create failed: $e');
      }

      expect(created.title, 'Привет');
      expect(created.syncStatus, 'local');

      final feed = await repo.feed(roomId: 'room-1');
      expect(feed, hasLength(1));
      expect(feed.first.body, 'Текст записи');
    });

    test('пустой текст без вложений и опроса не создаётся', () async {
      await expectLater(
        repo.create(_draft(body: '   ')),
        throwsA(isA<GazetteException>()),
      );
    });

    test('фильтр по рубрикам', () async {
      await repo.create(_draft(body: 'Новость', category: GazetteCategory.news));
      await repo.create(_draft(body: 'Дело', category: GazetteCategory.deals));

      final deals = await repo.feed(
        roomId: 'room-1',
        categories: <GazetteCategory>{GazetteCategory.deals},
      );

      expect(deals, hasLength(1));
      expect(deals.first.body, 'Дело');
    });

    test('записи другой комнаты не попадают в ленту', () async {
      await repo.create(_draft(room: 'room-1'));
      await repo.create(_draft(room: 'room-2'));

      final feed = await repo.feed(roomId: 'room-1');
      expect(feed, hasLength(1));
      expect(feed.first.roomId, 'room-1');
    });

    test('удалённая запись исчезает из ленты', () async {
      final created = await repo.create(_draft());
      await repo.softDelete(created.syncId);

      final feed = await repo.feed(roomId: 'room-1');
      expect(feed, isEmpty);
    });
  });

  group('закрепление', () {
    test('закреплённые идут отдельным списком', () async {
      await repo.create(_draft(body: 'Обычная'));
      await repo.create(_draft(body: 'Важная', pinned: true));

      final pinned = await repo.pinned('room-1');
      expect(pinned, hasLength(1));
      expect(pinned.first.body, 'Важная');
    });

    test('лимит в 3 закреплённых открепляет самую старую', () async {
      for (var i = 0; i < 4; i++) {
        await repo.create(_draft(body: 'Запись $i', pinned: true));
      }

      final pinned = await repo.pinned('room-1');
      expect(pinned, hasLength(3));
    });
  });

  group('комментарии', () {
    test('добавляются и читаются по времени', () async {
      final post = await repo.create(_draft());
      await repo.addComment(
        postSyncId: post.syncId,
        authorId: 'u2',
        authorName: 'Анна',
        body: 'Первый',
      );
      await repo.addComment(
        postSyncId: post.syncId,
        authorId: 'u3',
        authorName: 'Пётр',
        body: 'Второй',
      );

      final comments = await repo.comments(post.syncId);
      expect(comments.map((c) => c.body).toList(), <String>['Первый', 'Второй']);
    });

    test('пустой комментарий не создаётся', () async {
      final post = await repo.create(_draft());
      await repo.addComment(
        postSyncId: post.syncId,
        authorId: 'u2',
        authorName: 'Анна',
        body: '   ',
      );
      expect(await repo.comments(post.syncId), isEmpty);
    });
  });

  group('реакции', () {
    test('повторное нажатие снимает реакцию', () async {
      final post = await repo.create(_draft());

      await repo.toggleReaction(
        postSyncId: post.syncId,
        userId: 'u2',
        reaction: GazetteReaction.like,
      );
      expect(await repo.myReaction(post.syncId, 'u2'), GazetteReaction.like);

      await repo.toggleReaction(
        postSyncId: post.syncId,
        userId: 'u2',
        reaction: GazetteReaction.like,
      );
      expect(await repo.myReaction(post.syncId, 'u2'), isNull);
    });

    test('счётчики считают по типам', () async {
      final post = await repo.create(_draft());
      await repo.toggleReaction(
        postSyncId: post.syncId,
        userId: 'u2',
        reaction: GazetteReaction.love,
      );
      await repo.toggleReaction(
        postSyncId: post.syncId,
        userId: 'u3',
        reaction: GazetteReaction.love,
      );

      final counts = await repo.reactionCounts(post.syncId);
      expect(counts[GazetteReaction.love], 2);
    });
  });

  group('ознакомление', () {
    test('создаётся только явным нажатием', () async {
      final post = await repo.create(_draft(important: true));

      expect(await repo.isAcknowledged(post.syncId, 'u2'), isFalse);

      await repo.acknowledge(post.syncId, 'u2');

      expect(await repo.isAcknowledged(post.syncId, 'u2'), isTrue);
      expect(await repo.ackCount(post.syncId), 1);
    });
  });

  group('опросы', () {
    test('голос сохраняется и может быть изменён', () async {
      final post = await repo.create(_draft(body: 'Куда поедем?'));

      await repo.vote(
        postSyncId: post.syncId,
        userId: 'u2',
        optionIds: <String>['o1'],
      );
      expect(await repo.myVote(post.syncId, 'u2'), <String>['o1']);

      await repo.vote(
        postSyncId: post.syncId,
        userId: 'u2',
        optionIds: <String>['o2'],
      );
      expect(await repo.myVote(post.syncId, 'u2'), <String>['o2']);
    });
  });

  group('непрочитанное', () {
    test('считается по метке просмотра', () async {
      await repo.create(_draft());
      await repo.markSeen('room-1');

      expect(await repo.unreadCount('room-1', 'u2'), 0);

      await repo.create(_draft(body: 'Свежая запись'));

      expect(await repo.unreadCount('room-1', 'u2'), 1);
    });
  });
}
