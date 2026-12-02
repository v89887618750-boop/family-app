import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../sync/sync_service.dart';
import '../utils/app_events.dart';

/// Результат проталкивания очереди.
class ChatFlushResult {
  const ChatFlushResult({
    required this.sent,
    required this.failed,
    required this.remaining,
  });

  final int sent;
  final int failed;

  /// Сколько сообщений всё ещё не в облаке (включая упавшие).
  final int remaining;

  bool get hasFailed => failed > 0;
}

/// Очередь отправки чата поверх существующей синхронизации `family_data`.
///
/// Отдельной таблицы в Supabase нет: сообщение — обычная строка `messages`,
/// которая уезжает тем же путём, что и остальные данные, с теми же
/// надгробиями и Last Write Wins. Локально добавляются статус, счётчик
/// попыток и время фактической отправки — именно их не хватало, чтобы
/// «пропавшее» сообщение было видно и его можно было отправить снова.
class ChatSync {
  const ChatSync._();

  /// После стольких неудач сообщение помечается как `failed`
  /// и ждёт ручного повтора.
  static const int maxAttempts = 5;

  /// Пауза перед следующей попыткой: 10 с, 20, 40, 80, но не больше 5 минут.
  ///
  /// Экспоненциальная задержка нужна, чтобы при долгом отсутствии сети
  /// приложение не долбило сервер каждые 15 секунд одним и тем же сообщением.
  static Duration backoffFor(int attempts) {
    if (attempts <= 0) return Duration.zero;
    final seconds = 10 * (1 << (attempts - 1));
    return Duration(seconds: seconds > 300 ? 300 : seconds);
  }

  /// Кладёт сообщение в локальную базу сразу, до всякой сети.
  /// UI показывает его мгновенно со статусом «часики».
  static Future<int> enqueue({
    required String text,
    String? photoPath,
    String kind = 'text',
    String? authorName,
    String? authorSyncId,
  }) async {
    final db = await DatabaseHelper.instance.database;
    final id = await db.insert('messages', <String, dynamic>{
      'author_name': (authorName == null || authorName.isEmpty)
          ? 'Я'
          : authorName,
      'author_sync_id': authorSyncId,
      'text': text,
      'created_at': DateTime.now().toIso8601String(),
      'kind': kind,
      'photo_path': photoPath,
      'status': 'pending',
      'sync_state': 'new',
      'attempts': 0,
    });
    AppEvents.dataChanged();
    return id;
  }

  /// Проталкивает очередь: сначала фото в Storage, затем строка в облако.
  ///
  /// [includeFailed] — для кнопки «Повторить»: берём и упавшие тоже.
  static Future<ChatFlushResult> flush({bool includeFailed = false}) async {
    final db = await DatabaseHelper.instance.database;
    final where = includeFailed
        ? "status IN ('pending', 'failed')"
        : "status = 'pending'";
    final rows = await db.query(
      'messages',
      where: where,
      orderBy: 'created_at ASC',
    );

    if (rows.isEmpty) {
      return const ChatFlushResult(sent: 0, failed: 0, remaining: 0);
    }

    // Без аккаунта отправлять некуда: сообщения остаются в очереди.
    if (!SyncService.isSignedIn) {
      return ChatFlushResult(sent: 0, failed: 0, remaining: rows.length);
    }

    var sent = 0;
    var failed = 0;
    final now = DateTime.now().millisecondsSinceEpoch;

    for (final row in rows) {
      // Экспоненциальная пауза: только что упавшее сообщение не отправляем
      // снова на каждом цикле опроса. Ручной повтор («Повторить») её обходит.
      final attempts = (row['attempts'] as int?) ?? 0;
      if (!includeFailed && attempts > 0) {
        final lastAttempt = (row['updated_at'] as int?) ?? 0;
        final wait = backoffFor(attempts).inMilliseconds;
        if (lastAttempt > 0 && now - lastAttempt < wait) continue;
      }

      if (await _pushOne(db, row)) {
        sent++;
      } else {
        failed++;
      }
    }

    if (sent > 0) AppEvents.dataChanged();
    return ChatFlushResult(
      sent: sent,
      failed: failed,
      remaining: await pendingCount(),
    );
  }

  static Future<bool> _pushOne(Database db, Map<String, Object?> row) async {
    final attempts = ((row['attempts'] as int?) ?? 0) + 1;
    var url = ((row['photo_url'] as String?) ?? '').trim();
    final photoPath = (row['photo_path'] as String?)?.trim();

    // Сначала файл: без него получатель увидит пустое сообщение.
    if (url.isEmpty && photoPath != null && photoPath.isNotEmpty) {
      final file = File(photoPath);
      if (file.existsSync()) {
        final uploaded = await SyncService.uploadChatFile(file);
        if (uploaded == null || uploaded.isEmpty) {
          await _bumpAttempt(db, row, attempts);
          return false;
        }
        url = uploaded;
      }
    }

    try {
      await SyncService.supabaseClient.upsertRows(
        '/rest/v1/family_data',
        <Map<String, dynamic>>[
          <String, dynamic>{
            'sync_id': row['sync_id'],
            'table_name': 'messages',
            'updated_at': DateTime.now().millisecondsSinceEpoch,
            'deleted': false,
            'payload': <String, dynamic>{
              'author_name': row['author_name'],
              'author_sync_id': row['author_sync_id'],
              'text': row['text'],
              'created_at': row['created_at'],
              'kind': row['kind'],
              'photo_url': url,
            },
          },
        ],
      );

      await db.update(
        'messages',
        <String, dynamic>{
          'status': 'sent',
          'sync_state': 'synced',
          'sent_at': DateTime.now().toIso8601String(),
          'photo_url': url.isEmpty ? null : url,
          'attempts': attempts,
        },
        where: 'id = ?',
        whereArgs: <Object?>[row['id']],
      );
      return true;
    } catch (_) {
      await _bumpAttempt(db, row, attempts);
      return false;
    }
  }

  static Future<void> _bumpAttempt(
    Database db,
    Map<String, Object?> row,
    int attempts,
  ) async {
    await db.update(
      'messages',
      <String, dynamic>{
        'attempts': attempts,
        'status': attempts >= maxAttempts ? 'failed' : 'pending',
        'sync_state': 'new',
      },
      where: 'id = ?',
      whereArgs: <Object?>[row['id']],
    );
  }

  /// Сколько сообщений ещё не в облаке.
  static Future<int> pendingCount() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(
      "SELECT COUNT(*) AS c FROM messages WHERE status != 'sent'",
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  /// Сколько сообщений ждут ручного повтора.
  static Future<int> failedCount() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(
      "SELECT COUNT(*) AS c FROM messages WHERE status = 'failed'",
    );
    return (rows.first['c'] as int?) ?? 0;
  }
}
