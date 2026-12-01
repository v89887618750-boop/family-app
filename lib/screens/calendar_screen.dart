import 'package:flutter/material.dart';
import '../db/database_helper.dart';
import '../models/task.dart';
import '../services/holiday_service.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import '../utils/person_utils.dart';
import 'add_edit_screen.dart';
import 'gifts_screen.dart';

class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key});
  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  DateTime _currentMonth = DateTime.now();
  DateTime _selectedDay = DateTime.now();
  
  List<Map<String, dynamic>> _tasks = [];
  List<Map<String, dynamic>> _birthdays = [];

  /// Праздники: «2026-01-01» → «Новый год». Подтягиваются из Nager.Date
  /// и кэшируются на год.
  Map<String, String> _holidays = <String, String>{};
  final Set<int> _holidayYears = <int>{};

  @override
  void initState() {
    super.initState();
    AppEvents.dataVersion.addListener(_onDataChanged);
    _loadData();
    _ensureHolidays(_currentMonth.year);
  }

  @override
  void dispose() {
    AppEvents.dataVersion.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) _loadData();
  }

  Future<void> _loadData() async {
    final db = await DatabaseHelper.instance.database;
    final room = await AppSettings.myRoomSyncId();
    final tasks = room == null
        ? await db.query('tasks')
        : await db.query(
            'tasks',
            where: 'room_id = ? OR room_id IS NULL',
            whereArgs: [room],
          );
    final bdays = await db.query('birthdays');
    if (!mounted) return;
    setState(() {
      _tasks = tasks;
      _birthdays = bdays;
    });
  }

  /// Подтягивает праздники года один раз за сессию. Без сети просто пусто,
  /// календарь продолжает работать.
  Future<void> _ensureHolidays(int year) async {
    if (_holidayYears.contains(year)) return;
    final data = await HolidayService.forYear(year);
    if (!mounted) return;
    setState(() {
      _holidayYears.add(year);
      _holidays = <String, String>{..._holidays, ...data};
    });
  }

  /// Открыть карточку дня рождения: данные и переход в Wishlist.
  void _openBirthday(Map<String, dynamic> row) {
    final name = (row['name'] as String?) ?? '';
    final date = (row['date'] as String?) ?? '';
    final birthDate = parseFlexibleDate(date);
    final age = ageText(date);
    final next = nextBirthdayText(date);

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                name,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                birthDate == null
                    ? date
                    : '🎂 ${formatShortDate(birthDate)}${age.isEmpty ? '' : ' • $age'}',
                textAlign: TextAlign.center,
              ),
              if (next.isNotEmpty)
                Text(
                  next,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: Colors.teal),
                ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.card_giftcard),
                label: const Text('Открыть Wishlist'),
                onPressed: () {
                  Navigator.pop(sheetContext);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => GiftsScreen(filterForWhom: name),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Открыть дело из календаря в редакторе.
  Future<void> _openTask(Map<String, dynamic> row) async {
    final db = await DatabaseHelper.instance.database;
    final catMaps = await db.query('categories', orderBy: 'name ASC');
    final categories = catMaps.map((e) => e['name'] as String).toList();
    if (categories.isEmpty) categories.add('Общее');

    if (!mounted) return;
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => AddEditScreen(
          type: 'task',
          item: Task.fromMap(row),
          categories: categories,
        ),
      ),
    );
    if (result == true) {
      await _loadData();
    }
  }

  int _getDaysInMonth(DateTime date) {
    return DateTime(date.year, date.month + 1, 0).day;
  }

  int _getFirstWeekday(DateTime date) {
    return DateTime(date.year, date.month, 1).weekday - 1;
  }

  // Проверка, есть ли события (дела или ДР) в этот день
  bool _hasEvents(int day) {
    String dateStr = '${_currentMonth.year}-${_currentMonth.month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
    
    // Проверяем задачи
    bool hasTask = _tasks.any((t) => t['due_date'] == dateStr);
    
    // Проверяем ДР (формат в базе ДД-ММ-ГГГГ)
    String bdayStr = '${day.toString().padLeft(2, '0')}-${_currentMonth.month.toString().padLeft(2, '0')}';
    bool hasBday = _birthdays.any((b) {
      final date = b['date'].toString();
      return date.startsWith(bdayStr);
    });

    return hasTask || hasBday;
  }

  @override
  Widget build(BuildContext context) {
    final daysInMonth = _getDaysInMonth(_currentMonth);
    final firstWeekday = _getFirstWeekday(_currentMonth);
    
    // События на выбранный день
    String selectedDateStr = '${_selectedDay.year}-${_selectedDay.month.toString().padLeft(2, '0')}-${_selectedDay.day.toString().padLeft(2, '0')}';
    String selectedBdayStr = '${_selectedDay.day.toString().padLeft(2, '0')}-${_selectedDay.month.toString().padLeft(2, '0')}';
    
    final selectedTasks = _tasks.where((t) => t['due_date'] == selectedDateStr).toList();
    final selectedBdays = _birthdays.where((b) => b['date'].toString().startsWith(selectedBdayStr)).toList();
    final selectedHoliday = _holidays[selectedDateStr];

    return Scaffold(
      appBar: AppBar(title: const Text('Семейный календарь')),
      body: Column(
        children: [
          // Шапка календаря (Месяц и стрелки)
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () {
                    setState(() => _currentMonth = DateTime(_currentMonth.year, _currentMonth.month - 1, 1));
                    _ensureHolidays(_currentMonth.year);
                  },
                ),
                Text(
                  '${_currentMonth.month.toString().padLeft(2, '0')}.${_currentMonth.year}',
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  onPressed: () {
                    setState(() => _currentMonth = DateTime(_currentMonth.year, _currentMonth.month + 1, 1));
                    _ensureHolidays(_currentMonth.year);
                  },
                ),
              ],
            ),
          ),
          
          // Дни недели
          const Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Text('Пн', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
              Text('Вт', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
              Text('Ср', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
              Text('Чт', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
              Text('Пт', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
              Text('Сб', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
              Text('Вс', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
            ],
          ),
          
          // Сетка чисел
          Expanded(
            flex: 2,
            child: GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
              ),
              itemCount: daysInMonth + firstWeekday,
              itemBuilder: (context, index) {
                if (index < firstWeekday) return const SizedBox.shrink();
                
                final day = index - firstWeekday + 1;
                final isToday = DateTime.now().day == day && DateTime.now().month == _currentMonth.month && DateTime.now().year == _currentMonth.year;
                final isSelected = _selectedDay.day == day && _selectedDay.month == _currentMonth.month && _selectedDay.year == _currentMonth.year;
                final hasEvents = _hasEvents(day);
                final dateKey = '${_currentMonth.year}-'
                    '${_currentMonth.month.toString().padLeft(2, '0')}-'
                    '${day.toString().padLeft(2, '0')}';
                final holiday = _holidays[dateKey];

                return GestureDetector(
                  onTap: () {
                    setState(() {
                      _selectedDay = DateTime(_currentMonth.year, _currentMonth.month, day);
                    });
                  },
                  child: Container(
                    margin: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: isSelected ? Colors.teal : (isToday ? Colors.teal.shade100 : null),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '$day',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: isSelected || isToday || holiday != null
                                ? FontWeight.bold
                                : FontWeight.normal,
                            // В тёмной теме на светло-бирюзовом фоне белый текст
                            // не читается, поэтому цвет задаётся явно.
                            color: isSelected
                                ? Colors.white
                                : (holiday != null
                                    ? Colors.red.shade700
                                    : (isToday ? Colors.black87 : null)),
                          ),
                        ),
                        if (hasEvents || holiday != null)
                          Container(
                            margin: const EdgeInsets.only(top: 2),
                            width: 6, height: 6,
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? Colors.white
                                  : (holiday != null ? Colors.red : Colors.teal),
                              shape: BoxShape.circle,
                            ),
                          )
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          
          const Divider(),
          
          // Список событий на выбранный день
          Expanded(
            flex: 1,
            child: (selectedTasks.isEmpty && selectedBdays.isEmpty && selectedHoliday == null)
                ? const Center(child: Text('На этот день событий нет'))
                : ListView(
                    children: [
                      // Государственный праздник
                      if (selectedHoliday != null)
                        ListTile(
                          leading: const Icon(Icons.celebration, color: Colors.red),
                          title: Text(selectedHoliday),
                          subtitle: const Text('Государственный праздник'),
                        ),
                      // Дни рождения
                      ...selectedBdays.map((b) {
                        final deceased =
                            ((b['death_date'] as String?) ?? '').trim().isNotEmpty;
                        return ListTile(
                          leading: Icon(
                            deceased ? Icons.local_florist : Icons.cake,
                            color: deceased ? Colors.grey : Colors.pink,
                          ),
                          title: Text(
                            deceased
                                ? 'День памяти: ${b['name']}'
                                : 'День рождения: ${b['name']}',
                          ),
                          subtitle: Text(
                            deceased
                                ? 'Светлая память'
                                : '🎂 Не забудьте поздравить!',
                          ),
                          trailing: deceased
                              ? null
                              : const Icon(Icons.chevron_right),
                          onTap: deceased ? null : () => _openBirthday(b),
                        );
                      }),
                      // Задачи
                      ...selectedTasks.map((t) => ListTile(
                        leading: const Icon(Icons.task, color: Colors.teal),
                        title: Text(t['title']),
                        subtitle: Text('${t['category']} • ${t['periodicity']}'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _openTask(t),
                      )),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
