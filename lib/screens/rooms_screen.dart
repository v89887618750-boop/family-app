import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../services/family_service.dart';
import '../sync/sync_service.dart';
import '../services/rooms_service.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';

/// Комнаты («пространства») внутри семьи.
///
/// Это просто папки: дела, покупки и заметки можно разложить по квартире,
/// даче, работе. Никаких паролей: доступ к данным защищает аккаунт семьи —
/// Supabase не отдаст строки чужому аккаунту даже при ошибке в коде.
class RoomsScreen extends StatefulWidget {
  const RoomsScreen({super.key});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  List<Map<String, dynamic>> _rooms = <Map<String, dynamic>>[];
  String? _currentRoomSyncId;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final db = await DatabaseHelper.instance.database;
    final rooms = await db.query('rooms', orderBy: 'id ASC');
    final current = await AppSettings.myRoomSyncId();

    if (!mounted) return;
    setState(() {
      _rooms = rooms;
      _currentRoomSyncId = current;
      _loading = false;
    });
  }

  Future<void> _selectRoom(Map<String, dynamic> room) async {
    final syncId = room['sync_id'] as String?;
    await AppSettings.setMyRoom(syncId, (room['name'] as String?) ?? '');
    AppEvents.dataChanged();
    if (!mounted) return;
    setState(() => _currentRoomSyncId = syncId);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Комната: ${room['name']}')),
    );
  }

  Future<void> _createRoom() async {
    final nameController = TextEditingController();

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Новая комната'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Название',
            hintText: 'Например: Квартира, Дача, Работа',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Создать'),
          ),
        ],
      ),
    );

    if (created != true) return;
    final name = nameController.text.trim();
    if (name.isEmpty) return;

    final db = await DatabaseHelper.instance.database;
    final familyId = await FamilyService.familyId();
    final id = await db.insert('rooms', <String, dynamic>{
      'name': name,
      'family_id': familyId,
      'visibility': 'private',
    });
    final rows =
        await db.query('rooms', where: 'id = ?', whereArgs: <Object?>[id]);
    if (rows.isEmpty || !mounted) return;

    await _selectRoom(rows.first);
    await _load();
  }

  Future<void> _renameRoom(Map<String, dynamic> room) async {
    final controller =
        TextEditingController(text: (room['name'] as String?) ?? '');
    final renamed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Переименовать комнату'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Название',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );

    if (renamed != true) return;
    final name = controller.text.trim();
    if (name.isEmpty) return;

    final db = await DatabaseHelper.instance.database;
    await db.update(
      'rooms',
      <String, dynamic>{'name': name},
      where: 'id = ?',
      whereArgs: <Object?>[room['id']],
    );

    if (_currentRoomSyncId == room['sync_id']) {
      await AppSettings.setMyRoom(room['sync_id'] as String?, name);
    }
    AppEvents.dataChanged();
    await _load();
  }

  /// «Личное» или «Общее»: от этого зависит, увидят ли запись родные.
  Future<void> _setVisibility(
    Map<String, dynamic> room,
    String visibility,
  ) async {
    final syncId = room['sync_id'] as String?;
    if (syncId == null) return;

    await RoomsService.setVisibility(syncId, visibility);
    AppEvents.dataChanged();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          visibility == 'family'
              ? 'Теперь это видят все в семье'
              : 'Теперь это видно только вам',
        ),
      ),
    );
  }

  Future<void> _deleteRoom(Map<String, dynamic> room) async {
    final syncId = room['sync_id'] as String?;
    if (syncId == null) return;

    final count = await RoomsService.itemsCount(syncId);
    if (!mounted) return;

    if (count > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Комнату нельзя удалить: в ней $count записей. '
            'Сначала перенесите или удалите их.',
          ),
        ),
      );
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить комнату?'),
        content: Text(
          'Комната «${room['name']}» пуста. Удалить её у всех в семье?',
        ),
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

    if (confirmed != true) return;

    final deleted = await RoomsService.deleteIfEmpty(syncId);
    if (!deleted) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('В комнате появились записи — удаление отменено'),
        ),
      );
      return;
    }

    final wasCurrent = _currentRoomSyncId == syncId;
    if (wasCurrent) {
      await AppSettings.setMyRoom(null, null);
    }
    AppEvents.dataChanged();
    await _load();

    if (wasCurrent && _rooms.isNotEmpty) {
      final first = _rooms.first;
      await AppSettings.setMyRoom(
        first['sync_id'] as String?,
        (first['name'] as String?) ?? '',
      );
      await _load();
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Комната удалена')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Комнаты семьи')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withOpacity(0.08),
                  child: const Padding(
                    padding: EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Icon(Icons.shield_outlined, color: Colors.teal),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Комната — это папка внутри семьи: квартира, дача, '
                            'работа. Доступ к данным защищает аккаунт семьи, '
                            'пароли не нужны.',
                            style: TextStyle(fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: const Text('Отправить пространства в семью'),
                  onPressed: () async {
                    final familyId = await FamilyService.familyId();
                    if (familyId == null) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Сначала создайте или вступите в семью'),
                        ),
                      );
                      return;
                    }
                    await RoomsService.republishToFamily(familyId);
                    try {
                      await SyncService.autoSync();
                    } catch (_) {
                      // без сети отправится позже
                    }
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Пространства отправлены: теперь их видят родные',
                        ),
                      ),
                    );
                    await _load();
                  },
                ),
                const SizedBox(height: 8),
                ..._rooms.map((room) {
                  final isCurrent = _currentRoomSyncId == room['sync_id'];

                  return Card(
                    color: isCurrent
                        ? Theme.of(context)
                            .colorScheme
                            .primary
                            .withOpacity(0.12)
                        : null,
                    child: ListTile(
                      leading: Icon(
                        isCurrent ? Icons.folder : Icons.folder_outlined,
                        color: isCurrent
                            ? Theme.of(context).colorScheme.primary
                            : null,
                      ),
                      title: Text(
                        (room['name'] as String?) ?? '',
                        style: TextStyle(
                          fontWeight:
                              isCurrent ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      subtitle: Text(
                        '${isCurrent ? 'Вы здесь · ' : ''}'
                        '${(room['visibility'] as String?) == 'family' ? 'Общее — вся семья' : 'Личное — только я'}',
                        style: const TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PopupMenuButton<String>(
                            tooltip: 'Кто видит',
                            icon: Icon(
                              (room['visibility'] as String?) == 'family'
                                  ? Icons.people
                                  : Icons.lock_outline,
                            ),
                            onSelected: (value) => _setVisibility(room, value),
                            itemBuilder: (context) => const [
                              PopupMenuItem(
                                value: 'private',
                                child: Text('Личное — только я'),
                              ),
                              PopupMenuItem(
                                value: 'family',
                                child: Text('Общее — вся семья'),
                              ),
                            ],
                          ),
                          IconButton(
                            tooltip: 'Переименовать',
                            icon: const Icon(Icons.edit, color: Colors.blue),
                            onPressed: () => _renameRoom(room),
                          ),
                          IconButton(
                            tooltip: 'Удалить (если пусто)',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _deleteRoom(room),
                          ),
                        ],
                      ),
                      onTap: isCurrent ? null : () => _selectRoom(room),
                    ),
                  );
                }),
                const SizedBox(height: 8),
                ElevatedButton.icon(
                  icon: const Icon(Icons.create_new_folder),
                  label: const Text('Создать комнату'),
                  onPressed: _createRoom,
                ),
              ],
            ),
    );
  }
}
