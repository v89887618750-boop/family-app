import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import 'room_lock_screen.dart';

/// Комнаты («квартиры») одной семьи.
///
/// Дела и покупки принадлежат своей комнате; общие данные (древо,
/// дни рождения, вишлист, рецепты) видны всем.
class RoomsScreen extends StatefulWidget {
  const RoomsScreen({super.key});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  List<Map<String, dynamic>> _rooms = [];
  String? _currentRoomSyncId;
  Set<String> _lockedRooms = <String>{};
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

    final locked = <String>{};
    for (final room in rooms) {
      final syncId = room['sync_id'] as String?;
      if (syncId != null && await AppSettings.hasRoomPin(syncId)) {
        locked.add(syncId);
      }
    }

    if (!mounted) return;
    setState(() {
      _rooms = rooms;
      _currentRoomSyncId = current;
      _lockedRooms = locked;
      _loading = false;
    });
  }

  Future<bool> _unlockIfNeeded(Map<String, dynamic> room) async {
    final syncId = room['sync_id'] as String?;
    if (syncId == null) return true;
    if (!_lockedRooms.contains(syncId)) return true;

    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (context) => RoomLockScreen(
          roomSyncId: syncId,
          roomName: (room['name'] as String?) ?? 'Комната',
        ),
      ),
    );
    return ok == true;
  }

  Future<void> _selectRoom(Map<String, dynamic> room) async {
    if (!await _unlockIfNeeded(room)) return;
    if (!mounted) return;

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

    if (_currentRoomSyncId == room['sync_id']) {
      await AppSettings.setMyRoom(room['sync_id'] as String?, name);
    }
    AppEvents.dataChanged();
    await _load();
  }

  /// Код (пароль) комнаты: 4 цифры.
  Future<void> _managePin(Map<String, dynamic> room) async {
    final syncId = room['sync_id'] as String?;
    if (syncId == null) return;

    final hasPin = _lockedRooms.contains(syncId);
    final controller = TextEditingController();

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(hasPin ? 'Код установлен' : 'Поставить код'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              hasPin
                  ? 'Комната «${room['name']}» открывается по коду. '
                      'Можно сменить код или снять его.'
                  : 'Придумайте 4 цифры — их нужно будет вводить при входе '
                      'в приложение и при переключении на эту комнату.',
              style: const TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              maxLength: 4,
              obscureText: true,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 24, letterSpacing: 12),
              decoration: const InputDecoration(
                labelText: 'Код из 4 цифр',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'cancel'),
            child: const Text('Отмена'),
          ),
          if (hasPin)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'remove'),
              child: const Text(
                'Снять код',
                style: TextStyle(color: Colors.red),
              ),
            ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, 'save'),
            child: Text(hasPin ? 'Сменить' : 'Поставить'),
          ),
        ],
      ),
    );

    if (action == 'remove') {
      await AppSettings.setRoomPin(syncId, null);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Код снят')),
      );
      return;
    }

    if (action != 'save') return;

    final pin = controller.text.trim();
    if (pin.length != 4 || int.tryParse(pin) == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Нужно ровно 4 цифры')),
      );
      return;
    }

    await AppSettings.setRoomPin(syncId, pin);
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Код установлен')),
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
                const Text(
                  'Комната — это «квартира» семьи. Дела и покупки видны только '
                  'внутри своей комнаты, а древо, дни рождения, вишлисты и '
                  'рецепты — всей семье.',
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                ..._rooms.map((room) {
                  final isCurrent = _currentRoomSyncId == room['sync_id'];
                  final locked = _lockedRooms.contains(room['sync_id']);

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
                      subtitle: Text(
                        isCurrent
                            ? 'Эта комната'
                            : (locked
                                ? 'Закрыта кодом'
                                : 'Нажмите, чтобы перейти'),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: locked ? 'Сменить код' : 'Поставить код',
                            icon: Icon(
                              locked ? Icons.lock : Icons.lock_open,
                              color: locked ? Colors.teal : Colors.grey,
                            ),
                            onPressed: () => _managePin(room),
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit, color: Colors.blue),
                            tooltip: 'Переименовать',
                            onPressed: () => _renameRoom(room),
                          ),
                        ],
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
