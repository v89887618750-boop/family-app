import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../services/rooms_service.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import 'room_lock_screen.dart';

/// Комнаты («квартиры») семьи.
///
/// Пароль комнаты хранится в самой комнате и синхронизируется: новый телефон,
/// войдя в аккаунт семьи, всё равно обязан ввести код. Первый, кто создал
/// комнату, считается её хозяином: он задаёт код, может посмотреть его
/// («глаз») и удалить пустую комнату.
class RoomsScreen extends StatefulWidget {
  const RoomsScreen({super.key});

  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  List<Map<String, dynamic>> _rooms = <Map<String, dynamic>>[];
  String? _currentRoomSyncId;
  String? _myMemberSyncId;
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
    final myMember = await AppSettings.myMemberSyncId();

    if (!mounted) return;
    setState(() {
      _rooms = rooms;
      _currentRoomSyncId = current;
      _myMemberSyncId = myMember;
      _loading = false;
    });
  }

  bool _isCreator(Map<String, dynamic> room) {
    final createdBy = (room['created_by'] as String?) ?? '';
    // Старые комнаты без автора считаем «своими» — иначе некому задать код.
    if (createdBy.isEmpty) return true;
    final me = _myMemberSyncId ?? '';
    if (me.isEmpty) return true;
    return createdBy == me;
  }

  String? _pinOf(Map<String, dynamic> room) {
    final pin = (room['pin'] as String?)?.trim();
    return (pin == null || pin.isEmpty) ? null : pin;
  }

  Future<void> _selectRoom(Map<String, dynamic> room) async {
    final syncId = room['sync_id'] as String?;
    final pin = _pinOf(room);

    if (pin != null) {
      final ok = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (context) => RoomLockScreen(
            roomSyncId: syncId ?? '',
            roomName: (room['name'] as String?) ?? 'Комната',
            pin: pin,
          ),
        ),
      );
      if (ok != true) return;
    }

    if (!mounted) return;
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
    final pinController = TextEditingController();

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Новая комната'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameController,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Название',
                  hintText: 'Например: Волковы, Москва',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pinController,
                keyboardType: TextInputType.number,
                maxLength: 4,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Код (необязательно)',
                  helperText:
                      '4 цифры — их нужно будет вводить на других телефонах',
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
            child: const Text('Создать'),
          ),
        ],
      ),
    );

    if (created != true) return;
    final name = nameController.text.trim();
    if (name.isEmpty) return;

    final pin = pinController.text.trim();
    if (pin.isNotEmpty && (pin.length != 4 || int.tryParse(pin) == null)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Код — ровно 4 цифры или оставьте пустым')),
      );
      return;
    }

    final db = await DatabaseHelper.instance.database;
    final memberSyncId = await AppSettings.myMemberSyncId();
    final id = await db.insert('rooms', <String, dynamic>{
      'name': name,
      'pin': pin.isEmpty ? null : pin,
      'created_by': memberSyncId,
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

  /// Установка/смена/снятие кода комнаты (только для создателя).
  ///
  /// Сменить код можно, только зная текущий: иначе второе устройство молча
  /// перезапишет пароль, и половина семьи останется «за дверью».
  Future<void> _managePin(Map<String, dynamic> room) async {
    final syncId = room['sync_id'] as String?;
    if (syncId == null) return;

    if (!_isCreator(room)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Код комнаты задаёт её создатель — попросите у него'),
        ),
      );
      return;
    }

    // Свежий код из базы: если его уже сменили на другом телефоне —
    // не даём перезаписать вслепую.
    final latestPin = await RoomsService.pinFor(syncId);
    final shownPin = _pinOf(room);
    if (latestPin != shownPin) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Код комнаты только что изменили на другом устройстве. '
            'Список обновлён — проверьте новый код.',
          ),
        ),
      );
      await _load();
      return;
    }

    final hasPin = shownPin != null;
    final newPinController = TextEditingController();
    final currentPinController = TextEditingController();

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(hasPin ? 'Код установлен' : 'Поставить код'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                hasPin
                    ? 'Чтобы сменить код, введите текущий — его знает только '
                        'тот, кто установил пароль.'
                    : 'Придумайте 4 цифры — их нужно будет вводить на всех '
                        'телефонах семьи при входе в эту комнату.',
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              if (hasPin) ...[
                TextField(
                  controller: currentPinController,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  obscureText: true,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 22, letterSpacing: 10),
                  decoration: const InputDecoration(
                    labelText: 'Текущий код',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 4),
              ],
              TextField(
                controller: newPinController,
                keyboardType: TextInputType.number,
                maxLength: 4,
                obscureText: true,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 24, letterSpacing: 12),
                decoration: InputDecoration(
                  labelText: hasPin ? 'Новый код' : 'Код из 4 цифр',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'cancel'),
            child: const Text('Отмена'),
          ),
          if (hasPin)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'remove'),
              child:
                  const Text('Снять код', style: TextStyle(color: Colors.red)),
            ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, 'save'),
            child: Text(hasPin ? 'Сменить' : 'Поставить'),
          ),
        ],
      ),
    );

    if (action == 'cancel' || action == null) return;

    // Проверка текущего кода — и для смены, и для снятия.
    if (hasPin) {
      final enteredCurrent = currentPinController.text.trim();
      if (enteredCurrent != shownPin) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Текущий код введён неверно')),
        );
        return;
      }
    }

    if (action == 'remove') {
      await RoomsService.setPin(syncId, null);
      AppEvents.dataChanged();
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Код снят')),
      );
      return;
    }

    if (action != 'save') return;

    final pin = newPinController.text.trim();
    if (pin.length != 4 || int.tryParse(pin) == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Код — ровно 4 цифры')),
      );
      return;
    }

    await RoomsService.setPin(syncId, pin, createdBy: _myMemberSyncId);
    AppEvents.dataChanged();
    await _load();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Код установлен — передайте его своим домашним'),
      ),
    );
  }

  /// «Глаз»: показать код создателю комнаты.
  Future<void> _showPin(Map<String, dynamic> room) async {
    final pin = _pinOf(room);
    if (pin == null) return;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Код комнаты'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SelectableText(
              pin,
              style: const TextStyle(
                fontSize: 32,
                letterSpacing: 10,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Передайте код своим домашним — они введут его на своих '
              'телефонах, чтобы войти в эту комнату.',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Закрыть'),
          ),
        ],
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
                const Text(
                  'Комната — это «квартира» семьи. Дела и покупки видны только '
                  'внутри своей комнаты, а древо, дни рождения, вишлисты и '
                  'рецепты — всей семье.',
                  style: TextStyle(fontSize: 13, color: Colors.grey),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Код комнаты задаёт её создатель. Он же видит код («глаз») '
                  'и передаёт его домашним.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(height: 16),
                ..._rooms.map((room) {
                  final isCurrent = _currentRoomSyncId == room['sync_id'];
                  final pin = _pinOf(room);
                  final creator = _isCreator(room);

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
                            ? 'Вы здесь'
                            : (pin != null
                                ? 'Закрыта кодом'
                                : 'Нажмите, чтобы перейти'),
                        style: TextStyle(
                          fontSize: 12,
                          color: pin != null ? Colors.teal : Colors.grey,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (pin != null && creator)
                            IconButton(
                              tooltip: 'Показать код',
                              icon: const Icon(
                                Icons.visibility,
                                color: Colors.teal,
                              ),
                              onPressed: () => _showPin(room),
                            ),
                          IconButton(
                            tooltip: creator
                                ? (pin == null ? 'Поставить код' : 'Сменить код')
                                : 'Код задаёт создатель',
                            icon: Icon(
                              pin == null ? Icons.lock_open : Icons.lock,
                              color: creator
                                  ? (pin == null ? Colors.grey : Colors.teal)
                                  : Colors.grey,
                            ),
                            onPressed: () => _managePin(room),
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
                  icon: const Icon(Icons.add_home),
                  label: const Text('Создать комнату'),
                  onPressed: _createRoom,
                ),
              ],
            ),
    );
  }
}
