import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../sync/sync_db.dart';
import '../utils/app_events.dart';
import '../services/weather_service.dart';
import '../utils/app_settings.dart';
import '../utils/build_info.dart';
import '../utils/startup_log.dart';
import '../widgets/who_am_i.dart';
import 'backup_screen.dart';
import 'compatibility_screen.dart';
import 'profile_screen.dart';
import 'rooms_screen.dart';
import 'sync_screen.dart';

/// Настройки приложения: тема, шрифт, категории, уведомления, экран запуска.
class SettingsScreen extends StatefulWidget {
  final Function(bool) onThemeChanged;
  final Function(double) onFontSizeChanged;
  final Future<void> Function({
    required bool auto,
    required String from,
    required String to,
  })? onThemeScheduleChanged;

  const SettingsScreen({
    super.key,
    required this.onThemeChanged,
    required this.onFontSizeChanged,
    this.onThemeScheduleChanged,
  });

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  List<Map<String, dynamic>> _categories = [];
  bool _isDarkMode = false;
  double _fontSize = 1.0;
  String _profileName = '';

  // Новые настройки
  bool _themeAuto = false;
  bool _showEmptyCells = true;
  String _darkFrom = '20:00';
  String _darkTo = '07:00';
  bool _notificationsEnabled = true;
  String _reminderTime = '09:00';
  int _startScreen = 0;
  List<String> _hiddenCategories = <String>[];
  String? _myMemberName;
  String? _roomName;
  String? _weatherCity;

  static const List<String> _screenNames = [
    'Главная',
    'Дела',
    'Покупки',
    'Семья',
    'Заметки',
    'Настройки',
    'Чат',
  ];

  @override
  void initState() {
    super.initState();
    _loadPrefs();
    _loadCategories();
    _loadExtraSettings();
  }

  Future<void> _loadExtraSettings() async {
    final themeAuto = await AppSettings.themeAuto();
    final showEmptyCells = await AppSettings.showEmptyCells();
    final darkFrom = await AppSettings.darkFrom();
    final darkTo = await AppSettings.darkTo();
    final notifications = await AppSettings.notificationsEnabled();
    final reminder = await AppSettings.defaultReminderTime();
    final startScreen = await AppSettings.startScreen();
    final hidden = await AppSettings.hiddenCategories();
    final myMember = await AppSettings.myMemberName();
    final roomName = await AppSettings.myRoomName();
    final weatherPlace = await AppSettings.weatherPlace();

    if (!mounted) return;
    setState(() {
      _themeAuto = themeAuto;
      _showEmptyCells = showEmptyCells;
      _darkFrom = darkFrom;
      _darkTo = darkTo;
      _notificationsEnabled = notifications;
      _reminderTime = reminder;
      _startScreen = startScreen;
      _hiddenCategories = hidden;
      _myMemberName = myMember;
      _roomName = roomName;
      _weatherCity = weatherPlace?.city;
    });
  }

  Future<void> _pickMe() async {
    final picked = await askWhoAmI(context);
    if (!picked) return;
    final name = await AppSettings.myMemberName();
    if (!mounted) return;
    setState(() => _myMemberName = name);
  }

  Future<void> _openRooms() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const RoomsScreen()),
    );
    final roomName = await AppSettings.myRoomName();
    if (!mounted) return;
    setState(() => _roomName = roomName);
  }

  /// Выбор города для погоды: геокодим через Open-Meteo и запоминаем.
  Future<void> _pickWeatherCity() async {
    final controller = TextEditingController(text: _weatherCity ?? '');

    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Город для погоды'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Введите город — покажем погоду на главной. Доступ к геолокации не нужен.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Город',
                hintText: 'Москва',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Отмена'),
          ),
          if (_weatherCity != null && _weatherCity!.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, 'clear'),
              child: const Text(
                'Убрать',
                style: TextStyle(color: Colors.red),
              ),
            ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, 'save'),
            child: const Text('Найти'),
          ),
        ],
      ),
    );

    if (action == 'clear') {
      await AppSettings.clearWeatherPlace();
      await WeatherService.clearCache();
      if (!mounted) return;
      setState(() => _weatherCity = null);
      return;
    }
    if (action != 'save') return;

    final query = controller.text.trim();
    if (query.isEmpty) return;

    try {
      final place = await WeatherService.geocode(query);
      await AppSettings.setWeatherPlace(place.name, place.lat, place.lon);
      await WeatherService.clearCache();
      if (!mounted) return;
      setState(() => _weatherCity = place.name);
      _showMessage('Город: ');
    } on WeatherException catch (e) {
      if (!mounted) return;
      _showMessage(e.message, isError: true);
    }
  }

  /// Сворачиваемая секция настроек: компактно и не занимает весь экран.
  Widget _section({
    required String title,
    required String subtitle,
    required List<Widget> children,
  }) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(fontSize: 12, color: Colors.grey),
        ),
        shape: const Border(),
        collapsedShape: const Border(),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        children: children,
      ),
    );
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _isDarkMode = prefs.getBool('isDarkMode') ?? false;
      _fontSize = prefs.getDouble('fontSize') ?? 1.0;
      _profileName = prefs.getString('my_name') ?? '';
    });
  }

  /// Открыть редактор собственного профиля (имя, дата, фото).
  Future<void> _openProfile() async {    final result = await Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const ProfileScreen()),
    );
    if (result == true) {
      await _loadPrefs();
      await _loadCategories();
    }
  }

  Future<void> _loadCategories() async {
    final db = await DatabaseHelper.instance.database;
    final maps = await db.query('categories', orderBy: 'name ASC');
    if (!mounted) return;
    setState(() => _categories = maps);
  }

  void _showMessage(String text, {bool isError = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        backgroundColor: isError ? Colors.red : null,
      ),
    );
  }

  Future<void> _showCategoryDialog({Map<String, dynamic>? category}) async {
    final controller = TextEditingController(
      text: category == null ? '' : (category['name'] as String? ?? ''),
    );

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          category == null ? 'Новая категория' : 'Изменить название',
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Название',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () async {
              final name = controller.text.trim();
              if (name.isEmpty) {
                _showMessage('Введите название категории');
                return;
              }

              try {
                final db = await DatabaseHelper.instance.database;
                if (category == null) {
                  await db.insert(
                    'categories',
                    {'name': name},
                    conflictAlgorithm: ConflictAlgorithm.ignore,
                  );
                } else {
                  final oldName = category['name'] as String? ?? '';
                  await db.update(
                    'categories',
                    {'name': name},
                    where: 'id = ?',
                    whereArgs: [category['id']],
                  );
                  // Переименовываем категорию во всех связанных записях,
                  // чтобы дела и покупки не «потеряли» её.
                  if (oldName.isNotEmpty && oldName != name) {
                    await _renameCategoryEverywhere(oldName, name);
                  }
                }
                if (dialogContext.mounted) Navigator.pop(dialogContext);
                await _loadCategories();
              } catch (e) {
                _showMessage('Ошибка: $e', isError: true);
              }
            },
            child: const Text('Сохранить'),
          ),
        ],
      ),
    );
  }

  Future<void> _renameCategoryEverywhere(String oldName, String newName) async {
    final db = await DatabaseHelper.instance.database;
    await db.update(
      'tasks',
      {'category': newName},
      where: 'category = ?',
      whereArgs: [oldName],
    );
    await db.update(
      'purchases',
      {'category': newName},
      where: 'category = ?',
      whereArgs: [oldName],
    );
    await db.update(
      'notes',
      {'category': newName},
      where: 'category = ?',
      whereArgs: [oldName],
    );
  }

  Future<int> _countUsage(String table, String categoryName) async {
    final db = await DatabaseHelper.instance.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) FROM $table WHERE category = ?',
      [categoryName],
    );
    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<void> _deleteCategory(Map<String, dynamic> category) async {
    final name = category['name'] as String? ?? '';

    final tasksCount = await _countUsage('tasks', name);
    final purchasesCount = await _countUsage('purchases', name);

    if (tasksCount > 0 || purchasesCount > 0) {
      _showMessage(
        'Нельзя удалить "$name": привязано дел — $tasksCount, покупок — $purchasesCount.',
        isError: true,
      );
      return;
    }

    if (!mounted) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить категорию?'),
        content: Text('Удалить категорию "$name"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final db = await DatabaseHelper.instance.database;
    await SyncDb.deleteRow(db, 'categories', category['id']);
    await _loadCategories();
  }

  String get _fontSizeLabel {
    if (_fontSize < 0.95) return 'Мелкий';
    if (_fontSize < 1.15) return 'Обычный';
    if (_fontSize < 1.35) return 'Крупный';
    return 'Очень крупный';
  }

  // ---------------------------------------------------------------------------
  // Новые настройки
  // ---------------------------------------------------------------------------

  Future<String?> _pickTime(String current) async {
    final parts = current.split(':');
    final initial = TimeOfDay(
      hour: int.tryParse(parts.elementAt(0)) ?? 9,
      minute: parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0,
    );
    final picked = await showTimePicker(context: context, initialTime: initial);
    if (picked == null) return null;
    final hour = picked.hour.toString().padLeft(2, '0');
    final minute = picked.minute.toString().padLeft(2, '0');
    return '$hour:$minute';
  }

  Future<void> _onThemeAutoChanged(bool value) async {
    setState(() => _themeAuto = value);
    await AppSettings.setThemeAuto(value);
    await widget.onThemeScheduleChanged?.call(
      auto: value,
      from: _darkFrom,
      to: _darkTo,
    );
  }

  Future<void> _pickDarkRange() async {
    final from = await _pickTime(_darkFrom);
    if (from == null || !mounted) return;
    final to = await _pickTime(_darkTo);
    if (to == null || !mounted) return;

    setState(() {
      _darkFrom = from;
      _darkTo = to;
    });
    await AppSettings.setDarkRange(from, to);
    await widget.onThemeScheduleChanged?.call(
      auto: _themeAuto,
      from: from,
      to: to,
    );
  }

  Future<void> _onNotificationsChanged(bool value) async {
    setState(() => _notificationsEnabled = value);
    await AppSettings.setNotificationsEnabled(value);
  }

  Future<void> _pickReminderTime() async {
    final picked = await _pickTime(_reminderTime);
    if (picked == null) return;
    setState(() => _reminderTime = picked);
    await AppSettings.setDefaultReminderTime(picked);
  }

  Future<int> _countRows(String table, String where) async {
    final db = await DatabaseHelper.instance.database;
    final result = await db.rawQuery('SELECT COUNT(*) FROM $table WHERE $where');
    return Sqflite.firstIntValue(result) ?? 0;
  }

  /// Удаляет выполненные дела, но НЕ трогает счётчики и показания.
  Future<void> _clearCompletedTasks() async {
    const where = "isCompleted = 1 AND (reading_value IS NULL OR reading_value = '')";
    final count = await _countRows('tasks', where);
    if (!mounted) return;
    if (count == 0) {
      _showMessage('Выполненных дел нет');
      return;
    }

    final confirmed = await _confirm(
      'Удалить выполненные дела?',
      'Будет удалено: $count. Счётчики и показания останутся.',
    );
    if (confirmed != true) return;

    final db = await DatabaseHelper.instance.database;
    await SyncDb.deleteWhere(db, 'tasks', where: where, whereArgs: const []);
    AppEvents.dataChanged();
    _showMessage('Удалено дел: $count');
  }

  /// Удаляет купленные позиции из списка покупок.
  Future<void> _clearCompletedPurchases() async {
    const where = 'isCompleted = 1';
    final count = await _countRows('purchases', where);
    if (!mounted) return;
    if (count == 0) {
      _showMessage('Купленных позиций нет');
      return;
    }

    final confirmed = await _confirm(
      'Удалить купленные позиции?',
      'Будет удалено: $count.',
    );
    if (confirmed != true) return;

    final db = await DatabaseHelper.instance.database;
    await SyncDb.deleteWhere(db, 'purchases', where: where, whereArgs: const []);
    AppEvents.dataChanged();
    _showMessage('Удалено позиций: $count');
  }

  Future<bool?> _confirm(String title, String text) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleCategoryHidden(String name, bool hidden) async {
    await AppSettings.setCategoryHidden(name, hidden);
    final hiddenList = await AppSettings.hiddenCategories();
    if (!mounted) return;
    setState(() => _hiddenCategories = hiddenList);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Настройки')),
      body: ListView(
        children: [
          const ListTile(
            title: Text(
              'Внешний вид',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          SwitchListTile(
            title: const Text('Тёмная тема'),
            secondary: const Icon(Icons.dark_mode),
            value: _isDarkMode,
            onChanged: (value) {
              setState(() => _isDarkMode = value);
              widget.onThemeChanged(value);
            },
          ),
          ListTile(
            leading: const Icon(Icons.format_size),
            title: const Text('Размер шрифта'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Slider(
                  value: _fontSize,
                  min: 0.8,
                  max: 1.4,
                  divisions: 3,
                  label: _fontSizeLabel,
                  onChanged: (value) {
                    setState(() => _fontSize = value);
                    widget.onFontSizeChanged(value);
                  },
                ),
                Text(_fontSizeLabel),
              ],
            ),
          ),
          SwitchListTile(
            title: const Text('Пустые ячейки в древе'),
            subtitle: const Text(
              'Подсказки «Добавить отца/мать» над верхним поколением',
            ),
            secondary: const Icon(Icons.account_tree),
            value: _showEmptyCells,
            onChanged: (value) async {
              setState(() => _showEmptyCells = value);
              await AppSettings.setShowEmptyCells(value);
            },
          ),
          const Divider(),
          SwitchListTile(
            title: const Text('Тёмная тема по расписанию'),
            subtitle: Text(
              _themeAuto
                  ? 'Тёмная с $_darkFrom до $_darkTo'
                  : 'Включается и выключается автоматически',
            ),
            secondary: const Icon(Icons.brightness_auto),
            value: _themeAuto,
            onChanged: _onThemeAutoChanged,
          ),
          if (_themeAuto)
            ListTile(
              leading: const Icon(Icons.schedule),
              title: const Text('Интервал тёмной темы'),
              subtitle: Text('С $_darkFrom до $_darkTo'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _pickDarkRange,
            ),
          const Divider(),
          const ListTile(
            title: Text(
              'Уведомления',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          SwitchListTile(
            title: const Text('Напоминания'),
            subtitle: const Text('Уведомления о делах и показаниях счётчиков'),
            secondary: const Icon(Icons.notifications_active),
            value: _notificationsEnabled,
            onChanged: _onNotificationsChanged,
          ),
          if (_notificationsEnabled)
            ListTile(
              leading: const Icon(Icons.alarm),
              title: const Text('Время напоминания'),
              subtitle: Text(
                'Если у дела не указано время, напомним в $_reminderTime',
              ),
              trailing: Text(
                _reminderTime,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              onTap: _pickReminderTime,
            ),
          const Divider(),
          const ListTile(
            title: Text(
              'Запуск',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.home_outlined),
            title: const Text('Первый экран при запуске'),
            subtitle: Text(_screenNames[_startScreen.clamp(0, 6)]),
            trailing: DropdownButton<int>(
              value: _startScreen.clamp(0, 6),
              underline: const SizedBox.shrink(),
              items: List.generate(_screenNames.length, (i) {
                return DropdownMenuItem<int>(
                  value: i,
                  child: Text(_screenNames[i]),
                );
              }),
              onChanged: (value) {
                if (value == null) return;
                setState(() => _startScreen = value);
                AppSettings.setStartScreen(value);
              },
            ),
          ),
          const Divider(),
          const ListTile(
            title: Text(
              'Погода',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            subtitle: Text('Город задаётся вручную, без геолокации'),
          ),
          ListTile(
            leading: const Icon(Icons.wb_sunny_outlined, color: Colors.teal),
            title: Text(
              _weatherCity == null || _weatherCity!.isEmpty
                  ? 'Город не выбран'
                  : _weatherCity!,
            ),
            subtitle: const Text('Погода на главной, кэш 30 минут'),
            trailing: const Icon(Icons.chevron_right),
            onTap: _pickWeatherCity,
          ),
          const Divider(),
          const ListTile(
            title: Text(
              'Очистка выполненных',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            subtitle: Text(
              'Счётчики и показания коммунальных услуг не удаляются',
            ),
          ),
          ListTile(
            leading: const Icon(Icons.task_alt, color: Colors.teal),
            title: const Text('Удалить выполненные дела'),
            subtitle: const Text('Кроме счётчиков и показаний'),
            onTap: _clearCompletedTasks,
          ),
          ListTile(
            leading: const Icon(Icons.shopping_bag_outlined, color: Colors.teal),
            title: const Text('Удалить купленные позиции'),
            onTap: _clearCompletedPurchases,
          ),
          const Divider(),
          _section(
            title: 'Категории',
            subtitle: 'Справочник для дел и покупок',
            children: [
              if (_categories.isEmpty)
                const ListTile(
                  title:
                      Text('Категорий нет', style: TextStyle(color: Colors.grey)),
                ),
              ..._categories.map((cat) {
                final name = cat['name'] as String? ?? '';
                final hidden = _hiddenCategories.contains(name);
                return ListTile(
                  leading: Icon(
                    hidden ? Icons.label_off_outlined : Icons.label_outline,
                    color: hidden ? Colors.grey : Colors.teal,
                  ),
                  title: Text(
                    name,
                    style: TextStyle(
                      color: hidden ? Colors.grey : null,
                      fontStyle: hidden ? FontStyle.italic : null,
                    ),
                  ),
                  subtitle: hidden
                      ? const Text('Скрыта в выпадающих списках')
                      : null,
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: Icon(
                          hidden ? Icons.visibility_off : Icons.visibility,
                          color: hidden ? Colors.grey : Colors.teal,
                        ),
                        tooltip: hidden ? 'Показать' : 'Скрыть',
                        onPressed: () => _toggleCategoryHidden(name, !hidden),
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit, color: Colors.blue),
                        tooltip: 'Переименовать',
                        onPressed: () => _showCategoryDialog(category: cat),
                      ),
                      IconButton(
                        icon: const Icon(Icons.delete, color: Colors.red),
                        tooltip: 'Удалить',
                        onPressed: () => _deleteCategory(cat),
                      ),
                    ],
                  ),
                );
              }),
              ListTile(
                leading: const Icon(Icons.add, color: Colors.green),
                title: const Text('Добавить категорию'),
                onTap: () => _showCategoryDialog(),
              ),
            ],
          ),
          const Divider(),
          const ListTile(
            title: Text(
              'Синхронизация',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.cloud_sync, color: Colors.teal),
            title: const Text('Общая семья на всех устройствах'),
            subtitle: const Text('Вход в аккаунт семьи и обмен данными'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const SyncScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.backup, color: Colors.teal),
            title: const Text('Резервная копия'),
            subtitle: const Text('Сохранить все данные в файл или восстановить'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const BackupScreen()),
              );
            },
          ),
          ListTile(
            leading: const Icon(Icons.auto_awesome, color: Colors.deepPurple),
            title: const Text('Нумерология и совместимость'),
            subtitle: const Text('Квадрат Пифагора и совместимость по датам'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const CompatibilityScreen(),
                ),
              );
            },
          ),
          const Divider(),
          _section(
            title: 'Профиль',
            subtitle: 'Имя, «я в семье» и комната',
            children: [
              ListTile(
                leading: const Icon(Icons.person, color: Colors.teal),
                title: Text(
                  _profileName.isEmpty ? 'Профиль не заполнен' : _profileName,
                ),
                subtitle: const Text('Нажмите, чтобы изменить имя, дату и фото'),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openProfile,
              ),
              ListTile(
                leading: const Icon(Icons.badge_outlined, color: Colors.teal),
                title: const Text('Я в семье'),
                subtitle: Text(
                  _myMemberName == null || _myMemberName!.isEmpty
                      ? 'Не выбрано — нажмите, чтобы указать себя в древе'
                      : _myMemberName!,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _pickMe,
              ),
              ListTile(
                leading: const Icon(Icons.home_outlined, color: Colors.teal),
                title: const Text('Комната'),
                subtitle: Text(
                  _roomName == null || _roomName!.isEmpty
                      ? 'Не выбрана — нажмите, чтобы создать или выбрать'
                      : _roomName!,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: _openRooms,
              ),
            ],
          ),
          const SizedBox(height: 8),
          _section(
            title: 'Диагностика',
            subtitle: 'Ошибки запуска, версия схемы, сборка',
            children: [
              if (!StartupLog.hasProblems)
                const ListTile(
                  leading: Icon(Icons.check_circle, color: Colors.teal),
                  title: Text('Ошибок запуска нет'),
                  subtitle: Text('Приложение стартовало без сбоев'),
                )
              else
                ...StartupLog.messages.map(
                  (message) => ListTile(
                    leading:
                        const Icon(Icons.error_outline, color: Colors.red),
                    title: const Text(
                      'Ошибка запуска',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: SelectableText(message),
                  ),
                ),
              const ListTile(
                leading: Icon(Icons.storage, color: Colors.blue),
                title: Text('Версия схемы базы данных'),
                subtitle: Text('24'),
              ),
              const ListTile(
                leading: Icon(Icons.build, color: Colors.grey),
                title: Text('Сборка'),
                subtitle: Text(BuildInfo.tag),
              ),
            ],
          ),
          const Divider(),
          const ListTile(
            title: Text(
              'О приложении',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          const ListTile(
            leading: Icon(Icons.family_restroom, color: Colors.teal),
            title: Text('Volkov Family App'),
            subtitle: Text('Версия 2.0.0'),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }
}

