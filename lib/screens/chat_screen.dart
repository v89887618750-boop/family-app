import 'dart:async';

import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../sync/sync_service.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import '../utils/person_utils.dart';

/// Общий семейный чат.
///
/// Сообщения хранятся в локальной базе и синхронизируются как обычные данные,
/// поэтому чат работает и без сети (отправится, когда появится связь).
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scrollController = ScrollController();

  List<Map<String, dynamic>> _messages = [];
  String? _myMemberSyncId;
  Timer? _timer;
  bool _sending = false;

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

  Future<void> _load() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query('messages', orderBy: 'created_at ASC');
    final myId = await AppSettings.myMemberSyncId();

    if (!mounted) return;
    setState(() {
      _messages = rows;
      _myMemberSyncId = myId;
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
    await _load();
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;

    setState(() => _sending = true);
    try {
      final db = await DatabaseHelper.instance.database;
      final author = await AppSettings.myMemberName();
      final authorSyncId = await AppSettings.myMemberSyncId();

      await db.insert('messages', <String, dynamic>{
        'author_name': (author == null || author.isEmpty) ? 'Я' : author,
        'author_sync_id': authorSyncId,
        'text': text,
        'created_at': DateTime.now().toIso8601String(),
      });

      _controller.clear();
      AppEvents.dataChanged();
      await _load();

      // Отправляем в облако в фоне, чтобы не держать интерфейс.
      unawaited(SyncService.autoSync());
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

  Widget _buildMessage(Map<String, dynamic> row) {
    final text = (row['text'] as String?) ?? '';
    final author = (row['author_name'] as String?) ?? '';
    final authorSyncId = row['author_sync_id'] as String?;
    final isMine = _myMemberSyncId != null &&
        authorSyncId != null &&
        authorSyncId == _myMemberSyncId;

    final bubbleColor =
        isMine ? Colors.teal.shade100 : Theme.of(context).cardColor;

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
            Text(text, style: const TextStyle(fontSize: 15)),
            const SizedBox(height: 2),
            Text(
              _formatTime(row['created_at']),
              style: const TextStyle(fontSize: 10, color: Colors.grey),
            ),
          ],
        ),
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
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Row(
                children: [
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
