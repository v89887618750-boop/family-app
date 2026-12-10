import 'package:flutter/material.dart';

import 'gazette_models.dart';
import 'gazette_repository.dart';

/// Создание записи газеты: рубрика, заголовок, текст, «важно».
class GazetteCreateScreen extends StatefulWidget {
  const GazetteCreateScreen({
    super.key,
    required this.roomId,
    required this.authorId,
    required this.authorName,
  });

  final String roomId;
  final String authorId;
  final String authorName;

  @override
  State<GazetteCreateScreen> createState() => _GazetteCreateScreenState();
}

class _GazetteCreateScreenState extends State<GazetteCreateScreen> {
  final GazetteRepository _repository = GazetteRepository();
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _bodyController = TextEditingController();

  GazetteCategory _category = GazetteCategory.news;
  bool _important = false;
  bool _saving = false;

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    super.dispose();
  }

  Future<void> _publish() async {
    if (_saving) return;
    final body = _bodyController.text.trim();
    final title = _titleController.text.trim();

    if (body.isEmpty && title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Напишите текст записи')),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await _repository.create(
        GazetteDraft(
          roomId: widget.roomId,
          authorId: widget.authorId,
          authorName: widget.authorName,
          category: _category,
          title: title.isEmpty ? null : title,
          body: body.isEmpty ? null : body,
          isImportant: _important,
        ),
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось сохранить: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Новая запись'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _publish,
            child: const Text('Опубликовать'),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Рубрика',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final category in GazetteCategory.values)
                ChoiceChip(
                  label: Text(category.label),
                  avatar: Icon(category.icon, size: 16),
                  selected: _category == category,
                  onSelected: (_) => setState(() => _category = category),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _titleController,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Заголовок (необязательно)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _bodyController,
            maxLines: 10,
            maxLength: 10000,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Что нового?',
              alignLabelWithHint: true,
              border: OutlineInputBorder(),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _important,
            onChanged: (value) => setState(() => _important = value),
            title: const Text('Требует ознакомления'),
            subtitle: const Text(
              'Родные увидят кнопку «Ознакомлен» — это не прочтение, '
              'а осознанное подтверждение.',
              style: TextStyle(fontSize: 11),
            ),
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _saving ? null : _publish,
            icon: _saving
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send),
            label: const Text('Опубликовать'),
          ),
        ],
      ),
    );
  }
}
