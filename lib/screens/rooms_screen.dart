import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import 'room_lock_screen.dart';

/// Квартиры дома: каждая со своими делами и покупками.
///
/// У квартиры может быть «домофон» — 4-значный код, который спрашивается
/// при входе в приложение и при переключении на эту квартиру.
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
          roomName: (room['name'] as String?) ?? 'Квартира',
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
      SnackBar(content: Text('Открыта квартира: ${room['name']}')),
    );
  }

  Future<void> _createRoom() async {
    final controller = TextEditingController();
    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Новая квартира'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Название',
            hintText: 'Например: Волковы, кв. 12',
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
        title: const Text('Переименовать квартиру'),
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

  /// Установка или снятие «домофона» — 4-значного кода квартиры.
  Future<void> _managePin(Map<String, dynamic> room) async {
    final syncId = room['sync_id'] as String?;
    if (syncId == null) return;

    final hasPin = _lockedRooms.contains(syncId);
    final controller = TextEditingController();

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(hasPin ? 'Домофон установлен' : 'Поставить домофон'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              hasPin
                  ? 'Квартира «${room['name']}» открывается по коду. '
                      'Можно сменить код или снять его.'
                  : 'Придумайте 4 цифры — их нужно будет вводить при входе '
                      'в приложение и при переключении на эту квартиру.',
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
        const SnackBar(content: Text('Домофон снят')),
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
      const SnackBar(content: Text('Домофон установлен')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final concrete = dark ? const Color(0xFF2C3034) : const Color(0xFFE7E2D8);
    final rust = const Color(0xFFB71C1C);

    return Scaffold(
      backgroundColor: concrete,
      appBar: AppBar(
        backgroundColor: concrete,
        elevation: 0,
        title: const Text(
          'КВАРТИРЫ',
          style: TextStyle(letterSpacing: 3, fontWeight: FontWeight.bold),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: dark ? const Color(0xFF373C41) : Colors.white,
                    border: Border(
                      left: BorderSide(color: rust, width: 4),
                    ),
                  ),
                  child: const Text(
                    'Квартира — это семья в доме. Дела и покупки видны только '
                    'внутри своей квартиры, а подъезд (древо, дни рождения, '
                    'вишлисты и рецепты) — общий для всех.',
                    style: TextStyle(fontSize: 13),
                  ),
                ),
                const SizedBox(height: 16),
                ..._rooms.asMap().entries.map((entry) {
                  final index = entry.key;
                  final room = entry.value;
                  final isCurrent = _currentRoomSyncId == room['sync_id'];
                  final locked = _lockedRooms.contains(room['sync_id']);

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: dark ? const Color(0xFF343A3F) : Colors.white,
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: isCurrent ? rust : const Color(0xFFB0AAA0),
                        width: isCurrent ? 2 : 1,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x22000000),
                          blurRadius: 2,
                          offset: Offset(0, 2),
                        ),
                      ],
                    ),
                    child: ListTile(
                      leading: Container(
                        width: 44,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFFB0AAA0),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text(
                          '${index + 1}',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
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
                            ? 'Вы здесь'
                            : (locked ? 'Домофон: код из 4 цифр' : 'Нажмите, чтобы войти'),
                        style: TextStyle(
                          fontSize: 12,
                          color: locked ? rust : Colors.grey,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: locked ? 'Сменить домофон' : 'Домофон',
                            icon: Icon(
                              locked ? Icons.lock : Icons.lock_open,
                              color: locked ? rust : Colors.grey,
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
                  label: const Text('Добавить квартиру'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: rust,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: _createRoom,
                ),
              ],
            ),
    );
  }
}
