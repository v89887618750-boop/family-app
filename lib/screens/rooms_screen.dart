import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';

/// Комнаты («квартиры») одной семьи.
///
/// Личные дела и покупки привязаны к комнате: телефон видит только свою.
/// Общее (древо, дни рождения, вишлист, рецепты) видно всем.
class RoomsScreen extends StatefulWidget {
  const RoomsScreen({super.key});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  List<Map<String, dynamic>> _rooms = [];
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
    await AppSettings.setMyRoom(
      room['sync_id'] as String?,
      (room['name'] as String?) ?? '',
    );
    AppEvents.dataChanged();
    if (!mounted) return;
    setState(() => _currentRoomSyncId = room['sync_id'] as String?);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Комната: ${room['name']}')),
    );
  }

  Future<void> _createRoom() async {
    final controller = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Новая комната'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Название',
            hintText: 'Например: Волковы, Москва',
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
    final name = controller.text.trim();
    if (name.isEmpty) return;

    final db = await DatabaseHelper.instance.database;
    final id = await db.insert('rooms', <String, dynamic>{'name': name});
    final rows = await db.query('rooms', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return;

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
      whereArgs: [room['id']],
    );

    // Если это текущая комната — обновим и запомненное имя.
    if (_currentRoomSyncId == room['sync_id']) {
      await AppSettings.setMyRoom(room['sync_id'] as String?, name);
    }
    AppEvents.dataChanged();
    await _load();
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
                const Text(
                  'Комната — это «квартира» семьи. Дела и покупки видны только '
                  'внутри своей комнаты, а древо, дни рождения, вишлисты и '
                  'рецепты — всей семье.',
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                ..._rooms.map((room) {
                  final isCurrent = _currentRoomSyncId == room['sync_id'];
                  return Card(
                    color: isCurrent ? Colors.teal.shade50 : null,
                    child: ListTile(
                      leading: Icon(
                        isCurrent ? Icons.home : Icons.home_outlined,
                        color: isCurrent ? Colors.teal : null,
                      ),
                      title: Text(
                        (room['name'] as String?) ?? '',
                        style: TextStyle(
                          fontWeight:
                              isCurrent ? FontWeight.bold : FontWeight.normal,
                        ),
                      ),
                      subtitle: Text(isCurrent ? 'Эта комната' : 'Нажмите, чтобы перейти'),
                      trailing: IconButton(
                        icon: const Icon(Icons.edit, color: Colors.blue),
                        tooltip: 'Переименовать',
                        onPressed: () => _renameRoom(room),
                      ),
                      onTap: isCurrent ? null : () => _selectRoom(room),
                    ),
                  );
                }),
                const SizedBox(height: 8),
                ElevatedButton.icon(
                  icon: const Icon(Icons.add_home),
                  label: const Text('Создать комнату'),
                  onPressed: _createRoom,
                ),
              ],
            ),
    );
  }
}
