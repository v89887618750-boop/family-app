import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../sync/sync_db.dart';
import 'gazette_models.dart';

/// Запись «Семейной газеты».
class GazettePost {
  const GazettePost({
    required this.id,
    required this.syncId,
    required this.roomId,
    required this.authorId,
    required this.authorName,
    required this.category,
    required this.createdAt,
    this.title,
    this.body,
    this.attachments = const <Map<String, dynamic>>[],
    this.poll,
    this.isPinned = false,
    this.isImportant = false,
    this.syncStatus = 'local',
  });

  final int id;
  final String syncId;
  final String roomId;
  final String authorId;
  final String authorName;
  final GazetteCategory category;
  final int createdAt;
  final String? title;
  final String? body;
  final List<Map<String, dynamic>> attachments;
  final Map<String, dynamic>? poll;
  final bool isPinned;
  final bool isImportant;
  final String syncStatus;

  bool get isPending => syncStatus != 'synced';

  String get preview {
    final text = (body ?? '').trim();
    if (text.isEmpty) {
      if (attachments.isNotEmpty) return 'Вложение';
      if (poll != null) return 'Опрос';
      return '';
    }
    return text;
  }

  static GazettePost fromMap(Map<String, dynamic> row) {
    List<Map<String, dynamic>> attachments = <Map<String, dynamic>>[];
    final rawAttachments = row['attachments_json'];
    if (rawAttachments is String && rawAttachments.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAttachments);
        if (decoded is List) {
          attachments = decoded
              .whereType<Map>()
              .map((item) => item.map((k, v) => MapEntry('$k', v)))
              .toList();
        }
      } catch (_) {
        // битый JSON не должен ломать ленту
      }
    }

    Map<String, dynamic>? poll;
    final rawPoll = row['poll_json'];
    if (rawPoll is String && rawPoll.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPoll);
        if (decoded is Map) {
          poll = decoded.map((k, v) => MapEntry('$k', v));
        }
      } catch (_) {
        // опрос мог быть удалён/испорчен — показываем без него
      }
    }

    return GazettePost(
      id: (row['id'] as int?) ?? 0,
      syncId: (row['sync_id'] as String?) ?? '',
      roomId: (row['room_id'] as String?) ?? '',
      authorId: (row['author_id'] as String?) ?? '',
      authorName: (row['author_name'] as String?) ?? 'Кто-то из семьи',
      category: GazetteCategory.byCode(row['category'] as String?),
      createdAt: (row['created_at'] as int?) ?? 0,
      title: row['title'] as String?,
      body: row['body'] as String?,
      attachments: attachments,
      poll: poll,
      isPinned: (row['is_pinned'] as int? ?? 0) == 1,
      isImportant: (row['is_important'] as int? ?? 0) == 1,
      syncStatus: (row['sync_status'] as String?) ?? 'synced',
    );
  }
}

/// Комментарий к записи (один уровень).
class GazetteComment {
  const GazetteComment({
    required this.syncId,
    required this.postSyncId,
    required this.authorName,
    required this.body,
    required this.createdAt,
  });

  final String syncId;
  final String postSyncId;
  final String authorName;
  final String body;
  final int createdAt;
}

/// Данные для создания записи.
class GazetteDraft {
  const GazetteDraft({
    required this.roomId,
    required this.authorId,
    required this.authorName,
    required this.category,
    this.title,
    this.body,
    this.attachments = const <Map<String, dynamic>>[],
    this.poll,
    this.isImportant = false,
    this.isPinned = false,
  });

  final String roomId;
  final String authorId;
  final String authorName;
  final GazetteCategory category;
  final String? title;
  final String? body;
  final List<Map<String, dynamic>> attachments;
  final Map<String, dynamic>? poll;
  final bool isImportant;
  final bool isPinned;

  /// Минимум одно из полей должно быть заполнено.
  bool get isValid =>
      (body ?? '').trim().isNotEmpty ||
      attachments.isNotEmpty ||
      poll != null;
}

/// Чтение и запись газеты. Все операции — локальные и мгновенные;
/// в облако уходят штатной синхронизацией (sync_id/updated_at/LWW).
class GazetteRepository {
  GazetteRepository({DatabaseHelper? helper}) : _helper = helper;

  final DatabaseHelper? _helper;

  /// Максимум закреплённых записей в комнате.
  static const int maxPinned = 3;

  Future<Database> get _db async =>
      (_helper ?? DatabaseHelper.instance).database;

  static const List<String> _postColumns = <String>[
    'id',
    'sync_id',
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
    'sync_status',
  ];

  /// Запись по sync_id (для экрана просмотра).
  Future<GazettePost?> bySyncId(String syncId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_posts',
      columns: _postColumns,
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return GazettePost.fromMap(rows.first);
  }

  /// Итоги опроса: сколько голосов за каждый вариант.
  Future<Map<String, int>> pollResults(String postSyncId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_votes',
      where: 'post_sync_id = ?',
      whereArgs: <Object?>[postSyncId],
    );
    final counts = <String, int>{};
    for (final row in rows) {
      try {
        final decoded = jsonDecode((row['option_ids_json'] as String?) ?? '[]');
        if (decoded is List) {
          for (final option in decoded) {
            final id = '$option';
            counts[id] = (counts[id] ?? 0) + 1;
          }
        }
      } catch (_) {
        // битый голос пропускаем
      }
    }
    return counts;
  }

  /// Лента: без удалённых, свежие сверху.
  Future<List<GazettePost>> feed({
    required String roomId,
    Set<GazetteCategory> categories = const <GazetteCategory>{},
    int limit = 50,
  }) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_posts',
      columns: _postColumns,
      where: 'deleted_at IS NULL AND (room_id = ? OR room_id IS NULL)',
      whereArgs: <Object?>[roomId],
      orderBy: 'created_at DESC',
      limit: limit,
    );

    final posts = rows.map(GazettePost.fromMap).toList();
    if (categories.isEmpty) return posts;
    return posts.where((post) => categories.contains(post.category)).toList();
  }

  /// Закреплённые записи (отдельный блок над лентой).
  Future<List<GazettePost>> pinned(String roomId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_posts',
      columns: _postColumns,
      where: 'deleted_at IS NULL AND is_pinned = 1 AND (room_id = ? OR room_id IS NULL)',
      whereArgs: <Object?>[roomId],
      orderBy: 'created_at DESC',
      limit: maxPinned,
    );
    return rows.map(GazettePost.fromMap).toList();
  }

  Future<GazettePost> create(GazetteDraft draft) async {
    if (!draft.isValid) {
      throw const GazetteException('Заполните текст, вложение или опрос');
    }

    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await db.insert('gazette_posts', <String, dynamic>{
      'room_id': draft.roomId,
      'author_id': draft.authorId,
      'author_name': draft.authorName,
      'category': draft.category.code,
      'title': (draft.title ?? '').trim().isEmpty ? null : draft.title!.trim(),
      'body': (draft.body ?? '').trim().isEmpty ? null : draft.body!.trim(),
      'attachments_json': draft.attachments.isEmpty
          ? null
          : jsonEncode(draft.attachments),
      'poll_json': draft.poll == null ? null : jsonEncode(draft.poll),
      'is_pinned': draft.isPinned ? 1 : 0,
      'is_important': draft.isImportant ? 1 : 0,
      'created_at': now,
      'sync_status': 'local',
    });

    if (draft.isPinned) {
      await _enforcePinLimit(db, keepId: id);
    }

    final rows = await db.query('gazette_posts', where: 'id = ?', whereArgs: <Object?>[id]);
    return GazettePost.fromMap(rows.first);
  }

  Future<void> update(
    String syncId, {
    String? title,
    String? body,
    GazetteCategory? category,
    bool? isImportant,
  }) async {
    final db = await _db;
    final values = <String, dynamic>{
      'sync_status': 'pending',
      'updated_at': DateTime.now().millisecondsSinceEpoch,
    };
    if (title != null) values['title'] = title.trim().isEmpty ? null : title.trim();
    if (body != null) values['body'] = body.trim().isEmpty ? null : body.trim();
    if (category != null) values['category'] = category.code;
    if (isImportant != null) values['is_important'] = isImportant ? 1 : 0;

    await db.update('gazette_posts', values, where: 'sync_id = ?', whereArgs: <Object?>[syncId]);
  }

  /// Мягкое удаление: запись исчезает из ленты, строка остаётся для истории.
  Future<void> softDelete(String syncId) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'gazette_posts',
      <String, dynamic>{
        'deleted_at': now,
        'updated_at': now,
        'sync_status': 'pending',
      },
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
    );
  }

  /// Закрепить/открепить. При превышении лимита открепляется самая старая.
  /// Возвращает sync_id откреплённой записи (или null).
  Future<String?> togglePin(String syncId, bool pinned) async {
    final db = await _db;
    await db.update(
      'gazette_posts',
      <String, dynamic>{'is_pinned': pinned ? 1 : 0, 'sync_status': 'pending'},
      where: 'sync_id = ?',
      whereArgs: <Object?>[syncId],
    );
    if (!pinned) return null;

    final rows = await db.query('gazette_posts', where: 'is_pinned = 1', orderBy: 'created_at DESC');
    if (rows.length <= maxPinned) return null;

    final oldest = rows.last;
    await db.update(
      'gazette_posts',
      <String, dynamic>{'is_pinned': 0, 'sync_status': 'pending'},
      where: 'id = ?',
      whereArgs: <Object?>[oldest['id']],
    );
    return (oldest['sync_id'] as String?) ?? '';
  }

  Future<void> _enforcePinLimit(dynamic db, {required int keepId}) async {
    final rows = await db.query(
      'gazette_posts',
      where: 'is_pinned = 1 AND id != ?',
      whereArgs: <Object?>[keepId],
      orderBy: 'created_at DESC',
    );
    if (rows.length < maxPinned) return;
    for (final row in rows.skip(maxPinned - 1)) {
      await db.update(
        'gazette_posts',
        <String, dynamic>{'is_pinned': 0},
        where: 'id = ?',
        whereArgs: <Object?>[row['id']],
      );
    }
  }

  // --- Комментарии ---

  Future<List<GazetteComment>> comments(String postSyncId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_comments',
      where: 'post_sync_id = ? AND deleted_at IS NULL',
      whereArgs: <Object?>[postSyncId],
      orderBy: 'created_at ASC',
    );
    return rows
        .map((row) => GazetteComment(
              syncId: (row['sync_id'] as String?) ?? '',
              postSyncId: postSyncId,
              authorName: (row['author_name'] as String?) ?? 'Кто-то из семьи',
              body: (row['body'] as String?) ?? '',
              createdAt: (row['created_at'] as int?) ?? 0,
            ))
        .toList();
  }

  Future<void> addComment({
    required String postSyncId,
    required String authorId,
    required String authorName,
    required String body,
  }) async {
    final text = body.trim();
    if (text.isEmpty) return;
    if (text.length > 2000) {
      throw const GazetteException('Комментарий длиннее 2000 символов');
    }

    final db = await _db;
    await db.insert('gazette_comments', <String, dynamic>{
      'post_sync_id': postSyncId,
      'author_id': authorId,
      'author_name': authorName,
      'body': text,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'sync_status': 'local',
    });
  }

  // --- Реакции ---

  /// Одна реакция на человека: повторное нажатие снимает, другое — заменяет.
  Future<GazetteReaction?> toggleReaction({
    required String postSyncId,
    required String userId,
    required GazetteReaction reaction,
  }) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_reactions',
      where: 'post_sync_id = ? AND user_id = ?',
      whereArgs: <Object?>[postSyncId, userId],
      limit: 1,
    );

    if (rows.isEmpty) {
      await db.insert('gazette_reactions', <String, dynamic>{
        'post_sync_id': postSyncId,
        'user_id': userId,
        'reaction': reaction.code,
        'created_at': DateTime.now().millisecondsSinceEpoch,
        'sync_status': 'local',
      });
      return reaction;
    }

    if ((rows.first['reaction'] as String?) == reaction.code) {
      await SyncDb.deleteRow(db, 'gazette_reactions', rows.first['id']);
      return null;
    }

    await db.update(
      'gazette_reactions',
      <String, dynamic>{'reaction': reaction.code, 'sync_status': 'pending'},
      where: 'id = ?',
      whereArgs: <Object?>[rows.first['id']],
    );
    return reaction;
  }

  /// Счётчики реакций записи.
  Future<Map<GazetteReaction, int>> reactionCounts(String postSyncId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_reactions',
      where: 'post_sync_id = ?',
      whereArgs: <Object?>[postSyncId],
    );
    final counts = <GazetteReaction, int>{};
    for (final row in rows) {
      final reaction = GazetteReaction.byCode(row['reaction'] as String?);
      if (reaction == null) continue;
      counts[reaction] = (counts[reaction] ?? 0) + 1;
    }
    return counts;
  }

  Future<GazetteReaction?> myReaction(String postSyncId, String userId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_reactions',
      where: 'post_sync_id = ? AND user_id = ?',
      whereArgs: <Object?>[postSyncId, userId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return GazetteReaction.byCode(rows.first['reaction'] as String?);
  }

  // --- «Ознакомлен» ---

  Future<void> acknowledge(String postSyncId, String userId) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final rows = await db.query(
      'gazette_acks',
      where: 'post_sync_id = ? AND user_id = ?',
      whereArgs: <Object?>[postSyncId, userId],
      limit: 1,
    );
    if (rows.isEmpty) {
      await db.insert('gazette_acks', <String, dynamic>{
        'post_sync_id': postSyncId,
        'user_id': userId,
        'acked_at': now,
        'sync_status': 'local',
      });
    }
  }

  Future<bool> isAcknowledged(String postSyncId, String userId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_acks',
      where: 'post_sync_id = ? AND user_id = ?',
      whereArgs: <Object?>[postSyncId, userId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<int> ackCount(String postSyncId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_acks',
      where: 'post_sync_id = ?',
      whereArgs: <Object?>[postSyncId],
    );
    return rows.length;
  }

  // --- Опросы ---

  Future<void> vote({
    required String postSyncId,
    required String userId,
    required List<String> optionIds,
  }) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final payload = jsonEncode(optionIds);

    final rows = await db.query(
      'gazette_votes',
      where: 'post_sync_id = ? AND user_id = ?',
      whereArgs: <Object?>[postSyncId, userId],
      limit: 1,
    );
    if (rows.isEmpty) {
      await db.insert('gazette_votes', <String, dynamic>{
        'post_sync_id': postSyncId,
        'user_id': userId,
        'option_ids_json': payload,
        'voted_at': now,
        'sync_status': 'local',
      });
    } else {
      await db.update(
        'gazette_votes',
        <String, dynamic>{
          'option_ids_json': payload,
          'voted_at': now,
          'sync_status': 'pending',
        },
        where: 'id = ?',
        whereArgs: <Object?>[rows.first['id']],
      );
    }
  }

  Future<List<String>> myVote(String postSyncId, String userId) async {
    final db = await _db;
    final rows = await db.query(
      'gazette_votes',
      where: 'post_sync_id = ? AND user_id = ?',
      whereArgs: <Object?>[postSyncId, userId],
      limit: 1,
    );
    if (rows.isEmpty) return <String>[];
    try {
      final decoded = jsonDecode((rows.first['option_ids_json'] as String?) ?? '[]');
      if (decoded is List) return decoded.map((e) => '$e').toList();
    } catch (_) {
      // битый JSON — считаем, что голоса нет
    }
    return <String>[];
  }

  // --- Непрочитанное (локально) ---

  Future<void> markSeen(String roomId) async {
    final db = await _db;
    final now = DateTime.now().millisecondsSinceEpoch;
    final rows = await db.query(
      'gazette_seen',
      where: 'room_id = ?',
      whereArgs: <Object?>[roomId],
      limit: 1,
    );
    if (rows.isEmpty) {
      await db.insert('gazette_seen', <String, dynamic>{
        'room_id': roomId,
        'last_seen_at': now,
      });
    } else {
      await db.update(
        'gazette_seen',
        <String, dynamic>{'last_seen_at': now},
        where: 'room_id = ?',
        whereArgs: <Object?>[roomId],
      );
    }
  }

  Future<int> unreadCount(String roomId, String userId) async {
    final db = await _db;
    final seenRows = await db.query(
      'gazette_seen',
      where: 'room_id = ?',
      whereArgs: <Object?>[roomId],
      limit: 1,
    );
    final lastSeen = seenRows.isEmpty ? 0 : (seenRows.first['last_seen_at'] as int? ?? 0);

    final rows = await db.query(
      'gazette_posts',
      columns: <String>['id'],
      where:
          'deleted_at IS NULL AND created_at > ? AND author_id != ? AND (room_id = ? OR room_id IS NULL)',
      whereArgs: <Object?>[lastSeen, userId, roomId],
    );
    return rows.length;
  }
}

/// Ошибка газеты с понятным текстом.
class GazetteException implements Exception {
  const GazetteException(this.message);

  final String message;

  @override
  String toString() => message;
}
