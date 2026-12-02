import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../chat/chat_sync.dart';
import '../db/database_helper.dart';
import '../sync/sync_service.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import '../utils/person_utils.dart';

/// Общий семейный чат.
///
/// Сообщения хранятся в локальной базе и синхронизируются как обычные данные,
/// поэтому чат работает и без сети (отправится, когда появится связь).
/// Картинки загружаются в Supabase Storage (bucket «chat»), чтобы их видели
/// все участники; если облако не настроено — остаётся локальная копия.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final _picker = ImagePicker();

  List<Map<String, dynamic>> _messages = [];
  String? _myMemberSyncId;
  Timer? _timer;
  bool _sending = false;

  /// Сколько сообщений ждут отправки и сколько уже упали.
  int _pending = 0;
  int _failed = 0;

  static const List<String> _emojis = <String>[
    '😀', '😂', '🥰', '😍', '😘', '🤗', '😎', '🙃',
    '😉', '😇', '🤔', '😢', '😡', '👍', '👏', '🙏',
    '💪', '🔥', '❤️', '💚', '🎉', '🎂', '🌹', '☀️',
    '🌙', '⭐', '🍀', '🤝', '🥳', '😴',
  ];

  @override
  void initState() {
    super.initState();
    AppEvents.dataVersion.addListener(_onDataChanged);
    _load();
    // Раз в 15 секунд тихо подтягиваем сообщения из облака.
    _timer = Timer.periodic(const Duration(seconds: 15), (_) => _refresh());
  }

  @override
  void dispose() {
    _timer?.cancel();
    AppEvents.dataVersion.removeListener(_onDataChanged);
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) _load();
  }

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _load() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('messages', orderBy: 'created_at ASC');
    final myId = await AppSettings.myMemberSyncId();

    if (!mounted) return;

    var pending = 0;
    var failed = 0;
    for (final row in rows) {
      if (row['status'] == 'pending') pending++;
      if (row['status'] == 'failed') failed++;
    }

    setState(() {
      _messages = rows;
      _myMemberSyncId = myId;
      _pending = pending;
      _failed = failed;
    });
    _scrollToEnd();
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
    });
  }

  Future<void> _refresh() async {
    try {
      await SyncService.autoSync();
    } catch (_) {
      // без сети просто остаёмся на локальных сообщениях
    }
    // Опрос не только забирает чужое, но и проталкивает своё:
    // иначе статус «часики» висел бы даже после успешной отправки.
    try {
      await ChatSync.flush();
    } catch (_) {
      // очередь останется на следующий цикл
    }
    await _load();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;

    final author = await AppSettings.myMemberName();
    final authorSyncId = await AppSettings.myMemberSyncId();

    // Сначала локально: сообщение видно сразу, даже без сети.
    await ChatSync.enqueue(
      text: text,
      authorName: author,
      authorSyncId: authorSyncId,
    );

    _controller.clear();
    await _load();

    // Затем в облако — не держим интерфейс.
    unawaited(_flushQueue());
  }

  /// Проталкивает очередь и обновляет подсказку о неудачных отправках.
  Future<void> _flushQueue({bool retry = false}) async {
    try {
      await ChatSync.flush(includeFailed: retry);
    } catch (_) {
      // Без сети сообщения остаются в очереди — это нормальный режим.
    }
    await _load();
  }

  /// Меню вложений: фото из галереи, камера, гифка.
  Future<void> _showAttachMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library, color: Colors.teal),
              title: const Text('Фото из галереи'),
              onTap: () => Navigator.pop(sheetContext, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera, color: Colors.teal),
              title: const Text('Снять на камеру'),
              onTap: () => Navigator.pop(sheetContext, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.gif_box_outlined, color: Colors.teal),
              title: const Text('Гифка из галереи'),
              subtitle: const Text('Файл .gif — анимация сохранится'),
              onTap: () => Navigator.pop(sheetContext, 'gif'),
            ),
          ],
        ),
      ),
    );

    if (choice == null) return;
    await _pickAndSend(choice);
  }

  Future<void> _pickAndSend(String kind) async {
    try {
      final XFile? picked = await _picker.pickImage(
        source: kind == 'camera' ? ImageSource.camera : ImageSource.gallery,
        imageQuality: kind == 'gif' ? null : 85,
      );
      if (picked == null) return;
      await _sendFile(picked);
    } catch (e) {
      _snack('Не удалось выбрать файл: $e');
    }
  }

  Future<void> _sendFile(XFile picked) async {
    setState(() => _sending = true);
    try {
      // 1. Копируем в постоянную папку приложения, чтобы файл не пропал.
      final docs = await getApplicationDocumentsDirectory();
      final chatDir = Directory(p.join(docs.path, 'chat'));
      if (!await chatDir.exists()) {
        await chatDir.create(recursive: true);
      }
      final extension = p.extension(picked.path).isEmpty
          ? '.jpg'
          : p.extension(picked.path);
      final savedPath = p.join(
        chatDir.path,
        '${DateTime.now().millisecondsSinceEpoch}$extension',
      );
      final saved = await File(picked.path).copy(savedPath);

      // 2. Кладём в очередь: фото сначала уедет в Storage, затем сообщение
      //    в облако. Пока этого не случилось, картинка видна с телефона,
      //    а в карточке стоит статус «часики».
      final author = await AppSettings.myMemberName();
      final authorSyncId = await AppSettings.myMemberSyncId();
      final isGif = extension.toLowerCase() == '.gif';

      await ChatSync.enqueue(
        text: isGif ? '🎞 Гифка' : '📷 Фото',
        photoPath: saved.path,
        kind: isGif ? 'gif' : 'photo',
        authorName: author,
        authorSyncId: authorSyncId,
      );

      await _load();
      unawaited(_flushQueue());
    } catch (e) {
      _snack('Ошибка при добавлении файла: $e');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  String _formatTime(dynamic raw) {
    final value = raw?.toString() ?? '';
    final parsed = DateTime.tryParse(value);
    if (parsed == null) return '';
    final hour = parsed.hour.toString().padLeft(2, '0');
    final minute = parsed.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  Widget? _buildAttachment(Map<String, dynamic> row) {
    final photoUrl = (row['photo_url'] as String?)?.trim();
    final photoPath = (row['photo_path'] as String?)?.trim();

    if (photoUrl != null && photoUrl.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Image.network(
          photoUrl,
          width: 220,
          fit: BoxFit.cover,
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return const SizedBox(
              width: 220,
              height: 140,
              child: Center(child: CircularProgressIndicator()),
            );
          },
          errorBuilder: (context, error, stack) => _missingImage(),
        ),
      );
    }

    if (photoPath != null && photoPath.isNotEmpty) {
      final file = File(photoPath);
      if (file.existsSync()) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Image.file(file, width: 220, fit: BoxFit.cover),
        );
      }
    }

    return null;
  }

  Widget _missingImage() {
    return Container(
      width: 220,
      height: 120,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.grey.shade200,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Text(
        'изображение недоступно',
        style: TextStyle(fontSize: 11, color: Colors.grey),
      ),
    );
  }

  Widget _buildMessage(Map<String, dynamic> row) {
    final text = (row['text'] as String?) ?? '';
    final author = (row['author_name'] as String?) ?? '';
    final authorSyncId = row['author_sync_id'] as String?;
    final kind = (row['kind'] as String?) ?? 'text';
    final isMine = _myMemberSyncId != null &&
        authorSyncId != null &&
        authorSyncId == _myMemberSyncId;

    final bubbleColor =
        isMine ? Colors.teal.shade100 : Theme.of(context).cardColor;
    final attachment = _buildAttachment(row);
    final isMedia = kind == 'photo' || kind == 'gif';

    return Align(
      alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
        padding: const EdgeInsets.all(12),
        constraints: const BoxConstraints(maxWidth: 320),
        decoration: BoxDecoration(
          color: bubbleColor,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment:
              isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            Text(
              isMine ? 'Я' : shortName(author),
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: Colors.teal,
              ),
            ),
            const SizedBox(height: 2),
            if (attachment != null) ...[
              attachment,
              if (isMedia) const SizedBox(height: 4),
            ] else if (isMedia) ...[
              _missingImage(),
              const SizedBox(height: 4),
            ],
            if (text.isNotEmpty && (!isMedia || text != '📷 Фото'))
              Text(text, style: const TextStyle(fontSize: 15)),
            const SizedBox(height: 2),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  _formatTime(row['created_at']),
                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                ),
                if (isMine) ...[
                  const SizedBox(width: 4),
                  _statusIcon(
                    row['status'] as String?,
                    () => _flushQueue(retry: true),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Статус исходящего: часики — в очереди, галочка — в облаке,
  /// красный значок — не ушло, нажатие повторяет отправку.
  Widget _statusIcon(String? status, VoidCallback onRetry) {
    if (status == 'pending') {
      return const Icon(Icons.schedule, size: 12, color: Colors.grey);
    }
    if (status == 'failed') {
      return InkWell(
        onTap: onRetry,
        child: const Icon(Icons.error_outline, size: 12, color: Colors.red),
      );
    }
    return const Icon(Icons.check, size: 12, color: Colors.teal);
  }

  Widget _emojiBar() {
    return SizedBox(
      height: 44,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        itemCount: _emojis.length,
        itemBuilder: (context, index) {
          final emoji = _emojis[index];
          return InkWell(
            onTap: () {
              _controller.text = '${_controller.text}$emoji';
              _controller.selection = TextSelection.fromPosition(
                TextPosition(offset: _controller.text.length),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Text(emoji, style: const TextStyle(fontSize: 22)),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Семейный чат'),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _messages.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Пока сообщений нет.\nНапишите первым — семья увидит.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) =>
                        _buildMessage(_messages[index]),
                  ),
          ),
          const Divider(height: 1),
          if (_pending > 0 || _failed > 0)
            Container(
              width: double.infinity,
              color: _failed > 0
                  ? Colors.red.withOpacity(0.08)
                  : Colors.amber.withOpacity(0.12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  Icon(
                    _failed > 0 ? Icons.error_outline : Icons.cloud_off,
                    size: 16,
                    color: _failed > 0 ? Colors.red : Colors.orange.shade800,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _failed > 0
                          ? 'Не отправлено: $_failed. Проверьте сеть и повторите.'
                          : 'Ждут отправки: $_pending',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _flushQueue(retry: true),
                    child: const Text('Повторить'),
                  ),
                ],
              ),
            ),
          _emojiBar(),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Прикрепить',
                    icon: const Icon(Icons.attach_file),
                    onPressed: _sending ? null : _showAttachMenu,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        hintText: 'Сообщение…',
                        filled: true,
                        fillColor: Theme.of(context).cardColor,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onSubmitted: (_) => _send(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: _sending
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
