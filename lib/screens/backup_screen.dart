import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:share_plus/share_plus.dart';

import '../utils/app_events.dart';
import '../utils/backup_service.dart';

/// Резервная копия: сохранить все данные в файл и восстановить из него.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _busy = false;
  String? _status;
  bool _isError = false;

  void _setStatus(String text, {bool isError = false}) {
    if (!mounted) return;
    setState(() {
      _status = text;
      _isError = isError;
    });
  }

  Future<void> _export() async {
    if (_busy) return;
    setState(() => _busy = true);

    try {
      final path = await BackupService.writeBackupFile();
      final fileName = p.basename(path);
      await Share.shareXFiles(
        <XFile>[XFile(path)],
        text: 'Резервная копия семейного приложения',
      );
      _setStatus(
        'Копия создана: $fileName\nМожно отправить её себе в Telegram или '
        'сохранить на диск — из этого файла данные восстанавливаются.',
      );
    } catch (e) {
      _setStatus('Не удалось создать копию: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;

    final controller = TextEditingController();
    final pasted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Восстановить из копии'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Откройте файл копии (например, в Telegram) и скопируйте '
                'весь текст, затем вставьте его сюда:',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                maxLines: 6,
                decoration: const InputDecoration(
                  hintText: '{"app":"family_lists", ...}',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Далее'),
          ),
        ],
      ),
    );

    if (pasted != true || !mounted) return;

    final raw = controller.text.trim();
    if (raw.isEmpty) {
      _setStatus('Текст копии пустой', isError: true);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Заменить данные?'),
        content: const Text(
          'Текущие записи будут заменены содержимым копии. '
          'Если на телефоне есть данные, которых нет в копии, они пропадут.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text(
              'Восстановить',
              style: TextStyle(color: Colors.red),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _busy = true);
    try {
      final count = await BackupService.importFromJson(raw);
      AppEvents.dataChanged();
      _setStatus('Готово: восстановлено строк — $count.');
    } catch (e) {
      _setStatus('Ошибка восстановления: $e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Резервная копия')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Копия содержит все данные: дела, покупки, семью, дни рождения, '
            'заметки, желания и связи древа. Пригодится при смене телефона.',
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            icon: const Icon(Icons.upload_file),
            label: const Text('Создать файл копии'),
            onPressed: _busy ? null : _export,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.restore),
            label: const Text('Восстановить из текста копии'),
            onPressed: _busy ? null : _import,
          ),
          const SizedBox(height: 20),
          if (_busy)
            const Center(
              child: Padding(
                padding: EdgeInsets.all(8),
                child: CircularProgressIndicator(),
              ),
            ),
          if (_status != null)
            Card(
              color: _isError ? Colors.red.shade50 : Colors.teal.shade50,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  _status!,
                  style: TextStyle(
                    fontSize: 13,
                    color: _isError
                        ? Colors.red.shade900
                        : Colors.teal.shade900,
                  ),
                ),
              ),
            ),
          const SizedBox(height: 20),
          const Text(
            'Порядок восстановления: откройте файл копии, выделите весь текст, '
            'скопируйте и вставьте в поле выше.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }
}
