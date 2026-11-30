import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:family_lists/db/database_helper.dart';
import 'package:family_lists/state/tasks_controller.dart';

Future<int> _insertTask(
  Database db, {
  required String title,
  String periodicity = 'Один раз',
  int isCompleted = 0,
  String? dueDate,
  String? readingValue,
  String room = 'room-A',
}) {
  return db.insert('tasks', <String, dynamic>{
    'title': title,
    'category': 'Дом',
    'periodicity': periodicity,
    'isCompleted': isCompleted,
    'due_date': dueDate,
    'reading_value': readingValue,
    'room_id': room,
  });
}

void main() {
  sqfliteFfiInit();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    DatabaseHelper.testFactory = databaseFactoryFfi;
    DatabaseHelper.testPath = inMemoryDatabasePath;
  });

  tearDown(() async {
    await DatabaseHelper.resetForTests();
  });

  group('TasksController: загрузка', () {
    test('load заполняет задачи и категории', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertTask(db, title: 'Купить хлеб');

      final controller = TasksController();
      await controller.load();

      expect(controller.loading, isFalse);
      expect(controller.error, isNull);
      expect(controller.allTasks, hasLength(1));
      expect(controller.allTasks.first.title, 'Купить хлеб');
      expect(controller.categories, contains('Общее'));

      controller.dispose();
    });

    test('показывает только задачи своей комнаты', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'my_room_sync_id': 'room-A',
      });

      final db = await DatabaseHelper.instance.database;
      await _insertTask(db, title: 'Моя', room: 'room-A');
      await _insertTask(db, title: 'Чужая', room: 'room-B');

      final controller = TasksController();
      await controller.load();

      final titles = controller.allTasks.map((t) => t.title).toList();
      expect(titles, contains('Моя'));
      expect(titles, isNot(contains('Чужая')));

      controller.dispose();
    });
  });

  group('TasksController: фильтры', () {
    Future<TasksController> prepare() async {
      final db = await DatabaseHelper.instance.database;
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final inThreeDays = today.add(const Duration(days: 3));

      String iso(DateTime d) =>
          '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

      await _insertTask(db, title: 'На сегодня', dueDate: iso(today));
      await _insertTask(db, title: 'На неделе', dueDate: iso(inThreeDays));
      await _insertTask(db, title: 'Каждый день', periodicity: 'Ежедневно');
      await _insertTask(db, title: 'Мусор', periodicity: 'Ежемесячно');
      await _insertTask(db, title: 'Выполнено', isCompleted: 1);

      final controller = TasksController();
      await controller.load();
      return controller;
    }

    test('today: ежедневные и задачи на сегодня', () async {
      final controller = await prepare();
      final titles = controller.filtered('today').map((t) => t.title).toList();

      expect(titles, contains('На сегодня'));
      expect(titles, contains('Каждый день'));
      expect(titles, isNot(contains('На неделе')));

      controller.dispose();
    });

    test('week: задачи в пределах 7 дней, без ежедневных', () async {
      final controller = await prepare();
      final titles = controller.filtered('week').map((t) => t.title).toList();

      expect(titles, contains('На неделе'));
      expect(titles, isNot(contains('Каждый день')));

      controller.dispose();
    });

    test('regular: только периодические', () async {
      final controller = await prepare();
      final titles =
          controller.filtered('regular').map((t) => t.title).toList();

      expect(titles, containsAll(<String>['Каждый день', 'Мусор']));
      expect(titles, isNot(contains('На сегодня')));

      controller.dispose();
    });

    test('all: выполненные в конце списка', () async {
      final controller = await prepare();
      final tasks = controller.filtered('all');

      expect(tasks.last.isCompleted, isTrue);

      controller.dispose();
    });
  });

  group('TasksController: действия', () {
    test('toggle отмечает обычную задачу выполненной', () async {
      final db = await DatabaseHelper.instance.database;
      final id = await _insertTask(db, title: 'Полить цветы');

      final controller = TasksController();
      await controller.load();
      final task = controller.allTasks.first;

      final becameCompleted = await controller.toggle(task);

      expect(becameCompleted, isTrue);
      final row = (await db.query('tasks', where: 'id = ?', whereArgs: [id])).first;
      expect(row['isCompleted'], 1);

      controller.dispose();
    });

    test('toggle ежедневной задачи переносит срок на завтра', () async {
      final db = await DatabaseHelper.instance.database;
      final id = await _insertTask(
        db,
        title: 'Зарядка',
        periodicity: 'Ежедневно',
      );

      final controller = TasksController();
      await controller.load();
      final task = controller.allTasks.first;

      final becameCompleted = await controller.toggle(task);

      expect(becameCompleted, isFalse, reason: 'регулярная не закрывается');
      final row = (await db.query('tasks', where: 'id = ?', whereArgs: [id])).first;
      expect(row['isCompleted'], 0);

      final tomorrow = DateTime.now().add(const Duration(days: 1));
      expect(row['due_date'], contains('${tomorrow.year}'));

      controller.dispose();
    });

    test('delete удаляет задачу и пишет надгробие', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertTask(db, title: 'Удалить');

      final controller = TasksController();
      await controller.load();
      final task = controller.allTasks.first;

      await controller.delete(task);

      expect(controller.allTasks, isEmpty);
      final tombstones = await db.query('sync_tombstones');
      expect(tombstones, isNotEmpty);

      controller.dispose();
    });

    test('clearCompleted не удаляет счётчики', () async {
      final db = await DatabaseHelper.instance.database;
      await _insertTask(db, title: 'Обычное', isCompleted: 1);
      await _insertTask(db, title: 'Второе', isCompleted: 1);
      await _insertTask(
        db,
        title: 'Счётчик',
        isCompleted: 1,
        readingValue: '1234',
      );

      final controller = TasksController();
      await controller.load();

      expect(await controller.countCompletedWithoutMeters(), 2);
      final removed = await controller.clearCompleted();

      expect(removed, 2);
      expect(controller.allTasks, hasLength(1));
      expect(controller.allTasks.first.title, 'Счётчик');

      controller.dispose();
    });
  });
}
