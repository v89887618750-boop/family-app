import 'package:flutter/material.dart';

import '../utils/app_settings.dart';
import 'gazette_models.dart';
import 'gazette_post_detail_screen.dart';
import 'gazette_create_screen.dart';
import 'gazette_repository.dart';

/// Главный экран «Семейной газеты»: закреплённое, лента по датам,
/// фильтр по рубрикам. Никакого realtime и пузырей — это не мессенджер.
class GazetteFeedScreen extends StatefulWidget {
  const GazetteFeedScreen({super.key});

  @override
  State<GazetteFeedScreen> createState() => _GazetteFeedScreenState();
}

class _GazetteFeedScreenState extends State<GazetteFeedScreen> {
  final GazetteRepository _repository = GazetteRepository();

  List<GazettePost> _posts = <GazettePost>[];
  List<GazettePost> _pinned = <GazettePost>[];
  Set<GazetteCategory> _filter = <GazetteCategory>{};
  String _roomId = '';
  String _authorId = '';
  String _authorName = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final roomId = await AppSettings.myRoomSyncId() ?? '';
    final authorId = await AppSettings.myMemberSyncId() ?? 'me';
    final authorName = await AppSettings.myMemberName() ?? 'Я';

    final posts = await _repository.feed(roomId: roomId);
    final pinned = await _repository.pinned(roomId);

    if (!mounted) return;
    setState(() {
      _roomId = roomId;
      _authorId = authorId;
      _authorName = authorName;
      _posts = posts;
      _pinned = pinned;
      _loading = false;
    });
  }

  Future<void> _openCreate() async {
    final created = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => GazetteCreateScreen(
          roomId: _roomId,
          authorId: _authorId,
          authorName: _authorName,
        ),
      ),
    );
    if (created == true) await _load();
  }

  Future<void> _openPost(GazettePost post) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (context) => GazettePostDetailScreen(
          postSyncId: post.syncId,
          userId: _authorId,
        ),
      ),
    );
    await _load();
  }

  Future<void> _togglePin(GazettePost post) async {
    final unpinned = await _repository.togglePin(post.syncId, !post.isPinned);
    if (unpinned != null && unpinned.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Откреплена самая старая запись')),
      );
    }
    await _load();
  }

  Future<void> _delete(GazettePost post) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить запись?'),
        content: const Text('Запись исчезнет из газеты у всех в семье.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _repository.softDelete(post.syncId);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Семейная газета'),
        actions: [
          IconButton(
            tooltip: 'Обновить',
            icon: const Icon(Icons.refresh),
            onPressed: () async {
              await _load();
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openCreate,
        icon: const Icon(Icons.edit_note),
        label: const Text('Записать'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 90),
                children: [
                  _buildFilters(),
                  const SizedBox(height: 8),
                  if (_posts.isEmpty && _pinned.isEmpty)
                    _buildEmpty()
                  else ...[
                    if (_pinned.isNotEmpty) ...[
                      const _SectionTitle('Закреплено'),
                      ..._pinned.map(
                        (post) => _buildCard(post, pinned: true),
                      ),
                      const SizedBox(height: 8),
                    ],
                    ..._buildGroupedFeed(),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildFilters() {
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        FilterChip(
          label: const Text('Все'),
          selected: _filter.isEmpty,
          onSelected: (_) => setState(() => _filter = <GazetteCategory>{}),
        ),
        for (final category in GazetteCategory.values)
          FilterChip(
            label: Text('${category.label}'),
            selected: _filter.contains(category),
            avatar: Icon(category.icon, size: 16),
            onSelected: (selected) {
              setState(() {
                if (selected) {
                  _filter.add(category);
                } else {
                  _filter.remove(category);
                }
              });
            },
          ),
      ],
    );
  }

  List<Widget> _buildGroupedFeed() {
    final visible = _filter.isEmpty
        ? _posts
        : _posts.where((post) => _filter.contains(post.category)).toList();

    if (visible.isEmpty) {
      return <Widget>[
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 40),
          child: Center(child: Text('По выбранным рубрикам записей нет')),
        ),
      ];
    }

    final widgets = <Widget>[];
    String? currentGroup;
    for (final post in visible) {
      final group = _groupLabel(post.createdAt);
      if (group != currentGroup) {
        currentGroup = group;
        widgets.add(_SectionTitle(group));
      }
      widgets.add(_buildCard(post));
    }
    return widgets;
  }

  Widget _buildCard(GazettePost post, {bool pinned = false}) {
    final isMine = post.authorId == _authorId;
    final category = post.category;

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: () => _openPost(post),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: category.color.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(category.icon, size: 13, color: category.color),
                        const SizedBox(width: 4),
                        Text(
                          category.label,
                          style: TextStyle(
                            fontSize: 11,
                            color: category.color,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (post.isImportant) ...[
                    const SizedBox(width: 6),
                    const Icon(Icons.priority_high, size: 15, color: Colors.red),
                  ],
                  const Spacer(),
                  Text(
                    _timeLabel(post.createdAt),
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  if (isMine || pinned)
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert, size: 18),
                      onSelected: (value) {
                        if (value == 'pin') _togglePin(post);
                        if (value == 'delete') _delete(post);
                      },
                      itemBuilder: (context) => <PopupMenuEntry<String>>[
                        PopupMenuItem(
                          value: 'pin',
                          child: Text(
                            post.isPinned ? 'Открепить' : 'Закрепить',
                          ),
                        ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Удалить'),
                        ),
                      ],
                    ),
                ],
              ),
              const SizedBox(height: 6),
              if ((post.title ?? '').trim().isNotEmpty) ...[
                Text(
                  post.title!.trim(),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              if (post.preview.isNotEmpty)
                Text(
                  post.preview,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13.5, height: 1.35),
                ),
              if (post.attachments.isNotEmpty) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.attach_file, size: 14, color: Colors.grey),
                    const SizedBox(width: 4),
                    Text(
                      'Вложений: ${post.attachments.length}',
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
              ],
              if (post.poll != null) ...[
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.poll, size: 14, color: Colors.blueGrey),
                    const SizedBox(width: 4),
                    Text(
                      (post.poll!['question'] as String?) ?? 'Опрос',
                      style:
                          const TextStyle(fontSize: 11.5, color: Colors.blueGrey),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 4),
              Row(
                children: [
                  Text(
                    post.authorName,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  if (post.isPending) ...[
                    const SizedBox(width: 6),
                    const Icon(Icons.cloud_upload_outlined,
                        size: 13, color: Colors.orange),
                    const Text(
                      'не отправлено',
                      style: TextStyle(fontSize: 10, color: Colors.orange),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 60, horizontal: 20),
      child: Column(
        children: [
          Icon(Icons.newspaper, size: 56, color: Colors.grey.shade400),
          const SizedBox(height: 12),
          const Text(
            'Пока здесь тихо',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          const Text(
            'Напишите первую запись — она станет частью семейной хроники.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  String _groupLabel(int createdAtMs) {
    final date = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final diff = today.difference(day).inDays;

    if (diff == 0) return 'Сегодня';
    if (diff == 1) return 'Вчера';
    const months = <String>[
      'января',
      'февраля',
      'марта',
      'апреля',
      'мая',
      'июня',
      'июля',
      'августа',
      'сентября',
      'октября',
      'ноября',
      'декабря',
    ];
    return '${date.day} ${months[date.month - 1]} ${date.year}';
  }

  String _timeLabel(int createdAtMs) {
    final date = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    final hh = date.hour.toString().padLeft(2, '0');
    final mm = date.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 12, 2, 6),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: Colors.grey,
        ),
      ),
    );
  }
}
