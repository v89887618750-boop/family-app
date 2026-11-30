import 'package:flutter/foundation.dart';

import '../db/database_helper.dart';
import '../models/task.dart';
import '../sync/sync_db.dart';
import '../utils/app_settings.dart';

/// Состояние экрана «Дела»: загрузка, фильтры и действия.
///
/// Здесь нет виджетов — только данные и правила. Благодаря этому контроллер
/// тестируется на настоящей SQLite в памяти, без UI.
class TasksController extends ChangeNotifier {
  TasksController();

  List<Task> _allTasks = <Task>[];
  List<String> _categories = <String>[];
  bool _loading = true;
  String? _error;

  List<Task> get allTasks => List<Task>.unmodifiable(_allTasks);
  List<String> get categories => List<String>.unmodifiable(_categories);
  bool get loading => _loading;
  String? get error => _error;

  /// Есть ли что очищать (для активности кнопки в AppBar).
  bool get hasCompleted => _allTasks.any((task) => task.isCompleted);

  Future<void> load() async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      final db = await DatabaseHelper.instance.database;
      final categoryRows = await db.query('categories');
      final room = await AppSettings.myRoomSyncId();
      final taskRows = room == null
          ? await db.query('tasks')
          : await db.query(
              'tasks',
              where: 'room_id = ? OR room_id IS NULL',
              whereArgs: <Object?>[room],
            );

      _categories = categoryRows
          .map((row) => row['name'] as String)
          .toList(growable: false);
      _allTasks = taskRows.map(Task.fromMap).toList(growable: false);
    } catch (e) {
      _error = 'Не удалось загрузить дела: $e';
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Задачи вкладки: `all`, `today`, `week`, `regular`.
  List<Task> filtered(String filter) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final nextWeek = today.add(const Duration(days: 7));

    final result = _allTasks.where((task) {
      if (filter != 'all' && filter != 'regular' && task.isCompleted) {
        return false;
      }

      if (filter == 'today') {
        if (task.periodicity == 'Ежедневно') return true;
        if (task.dueDate != null) {
          final due = DateTime.parse(task.dueDate!);
          if (due.year == today.year &&
              due.month == today.month &&
              due.day == today.day) {
            return true;
          }
          // Показания счётчика: напоминаем за 2 дня до срока.
          if (task.readingValue != null) {
            final diff = due.difference(today).inDays;
            if (diff >= 0 && diff <= 2) return true;
          }
        }
        return false;
      }

      if (filter == 'week') {
        if (task.periodicity == 'Ежедневно') return false;
        if (task.dueDate != null) {
          final due = DateTime.parse(task.dueDate!);
          return due.isAfter(today.subtract(const Duration(days: 1))) &&
              due.isBefore(nextWeek);
        }
        return false;
      }

      if (filter == 'regular') {
        return task.periodicity == 'Ежедневно' ||
            task.periodicity == 'Ежемесячно' ||
            task.periodicity == 'Ежегодно';
      }

      return true;
    }).toList();

    result.sort((a, b) {
      if (a.isCompleted != b.isCompleted) return a.isCompleted ? 1 : -1;
      return a.title.compareTo(b.title);
    });
    return result;
  }

  /// Отметить/снять выполнение. Возвращает `true`, если задача стала
  /// выполненной (для анимации в UI).
  ///
  /// Регулярные задачи не «закрываются», а переносятся на следующий срок.
  Future<bool> toggle(Task task) async {
    final db = await DatabaseHelper.instance.database;

    task.isCompleted = !task.isCompleted;

    if (task.isCompleted) {
      final now = DateTime.now();

      if (task.periodicity == 'Ежедневно') {
        final next = now.add(const Duration(days: 1));
        task.dueDate = _isoDate(next);
        task.isCompleted = false;
      } else if (task.periodicity == 'Ежемесячно' && task.dueDate != null) {
        final due = DateTime.parse(task.dueDate!);
        final next = DateTime(due.year, due.month + 1, due.day);
        task.dueDate = _isoDate(next);
        task.isCompleted = false;
      } else if (task.periodicity == 'Ежегодно' && task.dueDate != null) {
        final due = DateTime.parse(task.dueDate!);
        final next = DateTime(due.year + 1, due.month, due.day);
        task.dueDate = _isoDate(next);
        task.isCompleted = false;
      }
    }

    await db.update(
      'tasks',
      task.toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[task.id],
    );

    final completed = task.isCompleted;
    await load();
    return completed;
  }

  Future<void> delete(Task task) async {
    final db = await DatabaseHelper.instance.database;
    await SyncDb.deleteRow(db, 'tasks', task.id);
    await load();
  }

  /// Сколько выполненных дел можно удалить (счётчики не считаем).
  Future<int> countCompletedWithoutMeters() async {
    final db = await DatabaseHelper.instance.database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) FROM tasks WHERE '
      "isCompleted = 1 AND (reading_value IS NULL OR reading_value = '')",
    );
    return (result.first.values.first as int?) ?? 0;
  }

  /// Удаляет выполненные дела, не трогая счётчики и их показания.
  /// Возвращает число удалённых строк.
  Future<int> clearCompleted() async {
    const where =
        "isCompleted = 1 AND (reading_value IS NULL OR reading_value = '')";
    final db = await DatabaseHelper.instance.database;
    final count = await countCompletedWithoutMeters();
    if (count == 0) return 0;

    await SyncDb.deleteWhere(db, 'tasks', where: where, whereArgs: const []);
    await load();
    return count;
  }

  static String _isoDate(DateTime date) {
    final month = date.month.toString().padLeft(2, '0');
    final day = date.day.toString().padLeft(2, '0');
    return '${date.year}-$month-$day';
  }
}
