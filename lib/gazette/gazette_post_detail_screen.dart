import 'package:flutter/material.dart';

import 'gazette_models.dart';
import 'gazette_repository.dart';

/// Просмотр записи: полный текст, опрос, реакции, «Ознакомлен», комментарии.
class GazettePostDetailScreen extends StatefulWidget {
  const GazettePostDetailScreen({
    super.key,
    required this.postSyncId,
    required this.userId,
  });

  final String postSyncId;
  final String userId;

  @override
  State<GazettePostDetailScreen> createState() =>
      _GazettePostDetailScreenState();
}

class _GazettePostDetailScreenState extends State<GazettePostDetailScreen> {
  final GazetteRepository _repository = GazetteRepository();
  final TextEditingController _commentController = TextEditingController();

  GazettePost? _post;
  List<GazetteComment> _comments = <GazetteComment>[];
  Map<GazetteReaction, int> _reactions = <GazetteReaction, int>{};
  GazetteReaction? _myReaction;
  Map<String, int> _pollCounts = <String, int>{};
  List<String> _myVote = <String>[];
  bool _acked = false;
  int _ackCount = 0;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final post = await _repository.bySyncId(widget.postSyncId);
    final comments = await _repository.comments(widget.postSyncId);
    final reactions = await _repository.reactionCounts(widget.postSyncId);
    final mine = await _repository.myReaction(
      widget.postSyncId,
      widget.userId,
    );
    final acked = await _repository.isAcknowledged(
      widget.postSyncId,
      widget.userId,
    );
    final ackCount = await _repository.ackCount(widget.postSyncId);
    final pollCounts = await _repository.pollResults(widget.postSyncId);
    final myVote = await _repository.myVote(
      widget.postSyncId,
      widget.userId,
    );

    if (!mounted) return;
    setState(() {
      _post = post;
      _comments = comments;
      _reactions = reactions;
      _myReaction = mine;
      _acked = acked;
      _ackCount = ackCount;
      _pollCounts = pollCounts;
      _myVote = myVote;
      _loading = false;
    });
  }

  Future<void> _toggleReaction(GazetteReaction reaction) async {
    await _repository.toggleReaction(
      postSyncId: widget.postSyncId,
      userId: widget.userId,
      reaction: reaction,
    );
    await _load();
  }

  Future<void> _acknowledge() async {
    await _repository.acknowledge(widget.postSyncId, widget.userId);
    await _load();
  }

  Future<void> _vote(String optionId, bool multiple) async {
    final selected = List<String>.from(_myVote);
    if (multiple) {
      if (selected.contains(optionId)) {
        selected.remove(optionId);
      } else {
        selected.add(optionId);
      }
    } else {
      selected
        ..clear()
        ..add(optionId);
    }
    await _repository.vote(
      postSyncId: widget.postSyncId,
      userId: widget.userId,
      optionIds: selected,
    );
    await _load();
  }

  Future<void> _addComment() async {
    final text = _commentController.text.trim();
    if (text.isEmpty) return;
    await _repository.addComment(
      postSyncId: widget.postSyncId,
      authorId: widget.userId,
      authorName: await _authorName(),
      body: text,
    );
    _commentController.clear();
    await _load();
  }

  Future<String> _authorName() async {
    try {
      final post = _post;
      if (post != null) return post.authorName;
    } catch (_) {
      // имя не критично
    }
    return 'Я';
  }

  @override
  Widget build(BuildContext context) {
    final post = _post;

    return Scaffold(
      appBar: AppBar(title: const Text('Запись')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : post == null
              ? const Center(child: Text('Запись не найдена'))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: post.category.color.withOpacity(0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                post.category.icon,
                                size: 14,
                                color: post.category.color,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                post.category.label,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: post.category.color,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        Text(
                          post.authorName,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.grey,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if ((post.title ?? '').trim().isNotEmpty)
                      Text(
                        post.title!.trim(),
                        style: const TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w700,
                          height: 1.25,
                        ),
                      ),
                    if ((post.body ?? '').trim().isNotEmpty) ...[
                      const SizedBox(height: 8),
                      SelectableText(
                        post.body!.trim(),
                        style: const TextStyle(fontSize: 15, height: 1.45),
                      ),
                    ],
                    if (post.poll != null) ...[
                      const SizedBox(height: 16),
                      _buildPoll(post.poll!),
                    ],
                    if (post.isImportant) ...[
                      const SizedBox(height: 16),
                      _buildAck(),
                    ],
                    const SizedBox(height: 16),
                    _buildReactions(),
                    const Divider(height: 32),
                    const Text(
                      'Комментарии',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    if (_comments.isEmpty)
                      const Text(
                        'Пока никто не комментировал',
                        style: TextStyle(fontSize: 12.5, color: Colors.grey),
                      )
                    else
                      ..._comments.map(
                        (comment) => Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                comment.authorName,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                comment.body,
                                style: const TextStyle(fontSize: 13.5),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _commentController,
                            maxLength: 2000,
                            decoration: const InputDecoration(
                              hintText: 'Написать комментарий…',
                              border: OutlineInputBorder(),
                              counterText: '',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          onPressed: _addComment,
                          icon: const Icon(Icons.send),
                        ),
                      ],
                    ),
                  ],
                ),
    );
  }

  Widget _buildPoll(Map<String, dynamic> poll) {
    final question = (poll['question'] as String?) ?? 'Опрос';
    final multiple = poll['multiple'] == true;
    final options = (poll['options'] as List?) ?? const <dynamic>[];
    final int total = _pollCounts.values.fold(0, (sum, value) => sum + value);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.poll, size: 18, color: Colors.blueGrey),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    question,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: _buildOption(option, multiple, total),
              ),
            Text(
              'Голосов: $total${multiple ? ' · можно выбрать несколько' : ''}',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOption(dynamic option, bool multiple, int total) {
    final id = '${(option as Map)['id']}';
    final text = '${option['text']}';
    final count = _pollCounts[id] ?? 0;
    final selected = _myVote.contains(id);
    final percent = total == 0 ? 0.0 : count / total;

    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _vote(id, multiple),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? Colors.teal : Colors.grey.withOpacity(0.35),
            width: selected ? 1.6 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 16,
              color: selected ? Colors.teal : Colors.grey,
            ),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: const TextStyle(fontSize: 13.5))),
            Text(
              '$count · ${(percent * 100).round()}%',
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAck() {
    return Card(
      color: _acked ? Colors.green.withOpacity(0.10) : null,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Icon(
              _acked ? Icons.check_circle : Icons.priority_high,
              color: _acked ? Colors.green : Colors.red,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _acked ? 'Вы ознакомлены' : 'Важно: требуется ознакомление',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'Ознакомились: $_ackCount',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            ),
            if (!_acked)
              FilledButton(
                onPressed: _acknowledge,
                child: const Text('Ознакомлен'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildReactions() {
    return Row(
      children: [
        for (final reaction in GazetteReaction.values)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _ReactionChip(
              reaction: reaction,
              count: _reactions[reaction] ?? 0,
              selected: _myReaction == reaction,
              onTap: () => _toggleReaction(reaction),
            ),
          ),
      ],
    );
  }
}

class _ReactionChip extends StatelessWidget {
  const _ReactionChip({
    required this.reaction,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final GazetteReaction reaction;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: selected
              ? Colors.teal.withOpacity(0.14)
              : Colors.grey.withOpacity(0.08),
          border: Border.all(
            color: selected ? Colors.teal : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(reaction.emoji, style: const TextStyle(fontSize: 14)),
            if (count > 0) ...[
              const SizedBox(width: 4),
              Text(
                '$count',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
