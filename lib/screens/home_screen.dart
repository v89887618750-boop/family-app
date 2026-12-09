import 'package:flutter/material.dart';
import '../db/database_helper.dart';
import '../sync/sync_db.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import '../widgets/who_am_i.dart';
import '../services/rooms_service.dart';
import 'room_lock_screen.dart';
import 'tasks_screen.dart';
import 'purchases_screen.dart';
import 'family_screen.dart';
import 'notes_screen.dart';
import 'settings_screen.dart';
import 'dashboard_screen.dart'; // <-- Импортируем дашборд
import 'chat_screen.dart';

class HomeScreen extends StatefulWidget {
  final Function(bool) onThemeChanged;
  final Function(double) onFontSizeChanged;
  final Future<void> Function({
    required bool auto,
    required String from,
    required String to,
  })? onThemeScheduleChanged;

  const HomeScreen({
    super.key,
    required this.onThemeChanged,
    required this.onFontSizeChanged,
    this.onThemeScheduleChanged,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 0;

  @override
  void initState() {
    super.initState();
    _loadStartScreen();
    _maybeAskIdentity();
    _checkRoomLock();
    _cleanupRegisteredDuplicate();
  }

  /// Профиль, созданный при регистрации, мог остаться дублем — например, себя
  /// выбрали уже после онбординга. Убираем с подтверждением, но только когда
  /// выбор «кто я» сделан: иначе этим занимается _maybeAskIdentity.
  Future<void> _cleanupRegisteredDuplicate() async {
    // Даём отработать блокировке квартиры, чтобы окна не наезжали друг на друга.
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    if (await AppSettings.myMemberSyncId() == null) return;
    if (!mounted) return;
    await _offerDeleteRegisteredDuplicate();
  }

  /// Если у квартиры стоит домофон — просим код при входе.
  Future<void> _checkRoomLock() async {
    final roomSyncId = await AppSettings.myRoomSyncId();
    if (roomSyncId == null || roomSyncId.isEmpty) return;
    if (RoomLock.unlocked) return;

    final pin = await RoomsService.pinFor(roomSyncId);
    final hasPin = pin != null;
    if (!hasPin || !mounted) return;

    final roomName = await AppSettings.myRoomName() ?? 'Квартира';
    if (!mounted) return;

    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => RoomLockScreen(
          roomSyncId: roomSyncId,
          pin: pin,
          roomName: roomName,
        ),
      ),
    );
  }

  /// Если человек зарегистрировался на новом телефоне, но уже есть в древе
  /// (приехало из облака) — предлагаем выбрать себя и убрать дубль.
  Future<void> _maybeAskIdentity() async {
    if (await AppSettings.myMemberSyncId() != null) return;

    // Ждём первую автосинхронизацию: древо приезжает из облака не сразу.
    for (var attempt = 0; attempt < 5; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!mounted) return;
      if (await AppSettings.myMemberSyncId() != null) return;

      final db = await DatabaseHelper.instance.database;
      final members = await db.query('family_members');
      if (members.length < 2) continue;
      if (!context.mounted) return;

      // Линтер не связывает проверку context.mounted внутри цикла с вызовом.
      // ignore: use_build_context_synchronously
      final picked = await askWhoAmI(context);
      if (!picked || !mounted) return;

      await _offerDeleteRegisteredDuplicate();
      return;
    }
  }

  /// Удаляет профиль, созданный регистрацией, если он дублирует выбранного.
  Future<void> _offerDeleteRegisteredDuplicate() async {
    final registered = await AppSettings.registeredMemberSyncId();
    final chosen = await AppSettings.myMemberSyncId();
    if (registered == null || registered.isEmpty) return;

    if (chosen == registered) {
      await AppSettings.setRegisteredMemberSyncId(null);
      return;
    }

    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      'family_members',
      where: 'sync_id = ?',
      whereArgs: [registered],
      limit: 1,
    );
    if (rows.isEmpty) {
      await AppSettings.setRegisteredMemberSyncId(null);
      return;
    }

    final row = rows.first;
    final name = (row['name'] as String?) ?? '';
    final birthdayId = row['birthday_id'] as int?;

    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить лишний профиль?'),
        content: Text(
          'При регистрации был создан профиль «$name». '
          'Вы уже есть в древе — его можно удалить, чтобы не было дубля.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Оставить'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await SyncDb.deleteRow(db, 'family_members', row['id']);
      if (birthdayId != null) {
        await SyncDb.deleteRow(db, 'birthdays', birthdayId);
      }
      AppEvents.dataChanged();
    }
    await AppSettings.setRegisteredMemberSyncId(null);
  }

  /// Настройки больше не вкладка: открываем их поверх текущего экрана,
  /// чтобы в нижнем баре осталось шесть пунктов и подписи не рвались.
  void _openSettings() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => SettingsScreen(
          onThemeChanged: widget.onThemeChanged,
          onFontSizeChanged: widget.onFontSizeChanged,
          onThemeScheduleChanged: widget.onThemeScheduleChanged,
        ),
      ),
    );
  }

  /// Какой экран открывать при запуске — настраивается в «Настройках».
  Future<void> _loadStartScreen() async {
    final startIndex = await AppSettings.startScreen();
    if (!mounted) return;
    if (startIndex == 5) {
      // «Настройки» раньше были вкладкой №5: сохранённая настройка
      // должна открывать их и сейчас, но уже поверх «Главной».
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openSettings();
      });
      return;
    }
    if (startIndex >= 0 && startIndex < 7 && startIndex != _currentIndex) {
      setState(() => _currentIndex = startIndex);
    }
  }

  @override
  Widget build(BuildContext context) {
    final screens = [
      DashboardScreen(
        onNavigateToTab: (index) {
          setState(() {
            _currentIndex = index;
          });
        },
        onOpenSettings: _openSettings,
      ), // 0: Дашборд
      const TasksScreen(),      // 1: Дела
      const PurchasesScreen(),  // 2: Покупки
      const FamilyScreen(),     // 3: Семья
      const NotesScreen(),      // 4: Заметки
      const SizedBox.shrink(),  // 5: Настройки — не вкладка, см. _openSettings
      const ChatScreen(),       // 6: Чат
    ];

    // Семь подписей в нижнем баре не помещались на 360 dp: «Настройки»
    // рвались на две строки и наезжали на соседний пункт. В баре теперь
    // шесть пунктов, «Настройки» открываются шестерёнкой в шапке «Главной».
    // Нумерация экранов сохранена, чтобы не сломать сохранённый стартовый
    // экран и переходы с дашборда (например, «Заметка» → вкладка 4).
    const barToScreen = <int>[0, 1, 2, 3, 4, 6];
    final barIndex = barToScreen.indexOf(_currentIndex);

    return Scaffold(
      body: screens[_currentIndex],
      bottomNavigationBar: Padding(
        padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
        child: _PillNav(
          selected: barIndex < 0 ? 0 : barIndex,
          onSelected: (index) {
            setState(() {
              _currentIndex = barToScreen[index];
            });
          },
        ),
      ),
    );
  }
}


/// Плавающая «таблетка» нижней навигации.
class _PillNav extends StatelessWidget {
  const _PillNav({required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  static const List<(IconData, String)> _items = <(IconData, String)>[
    (Icons.home_rounded, 'Главная'),
    (Icons.task_alt_rounded, 'Дела'),
    (Icons.shopping_cart_rounded, 'Покупки'),
    (Icons.family_restroom_rounded, 'Семья'),
    (Icons.sticky_note_2_rounded, 'Заметки'),
    (Icons.chat_bubble_rounded, 'Чат'),
  ];

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      height: 68,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1B1F3B) : Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? 0.45 : 0.10),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          for (var i = 0; i < _items.length; i++)
            Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(20),
                onTap: () => onSelected(i),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 220),
                      padding: EdgeInsets.symmetric(
                        horizontal: selected == i ? 14 : 8,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: selected == i
                            ? scheme.primary.withOpacity(0.16)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(
                        _items[i].\$1,
                        size: 22,
                        color: selected == i
                            ? scheme.primary
                            : (isDark
                                ? const Color(0xFF9AA0C3)
                                : const Color(0xFF6F7B75)),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _items[i].\$2,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: selected == i
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: selected == i
                            ? scheme.primary
                            : (isDark
                                ? const Color(0xFF9AA0C3)
                                : const Color(0xFF6F7B75)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}