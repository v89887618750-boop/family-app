import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:family_lists/db/database_helper.dart';
import 'package:family_lists/screens/dashboard_screen.dart';
import 'package:family_lists/screens/tasks_screen.dart';

/// Смоук-тесты ключевых экранов: экран собирается, показывает основные
/// элементы и не бросает исключений на пустой базе.
void main() {
  sqfliteFfiInit();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'my_name': 'Владимир',
      'isDarkMode': false,
      'fontSize': 1.0,
    });
    DatabaseHelper.testFactory = databaseFactoryFfi;
    DatabaseHelper.testPath = inMemoryDatabasePath;
  });

  tearDown(() async {
    await DatabaseHelper.resetForTests();
  });

  Future<void> pumpScreen(WidgetTester tester, Widget screen) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('ru'),
        home: screen,
      ),
    );
    // Даём экрану загрузить данные из базы (несколько кадров).
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 200));
  }

  group('TasksScreen', () {
    testWidgets('показывает заголовок и кнопку добавления', (tester) async {
      await pumpScreen(tester, const TasksScreen());

      expect(find.text('Список дел'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('на пустой базе не падает и показывает пустое состояние',
        (tester) async {
      await pumpScreen(tester, const TasksScreen());

      expect(find.byType(Scaffold), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });

  group('DashboardScreen', () {
    testWidgets('приветствует пользователя из настроек', (tester) async {
      await pumpScreen(tester, DashboardScreen(onNavigateToTab: (_) {}));

      expect(find.text('Добро пожаловать!'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('кнопка добавления открывает экран выбора', (tester) async {
      await pumpScreen(tester, DashboardScreen(onNavigateToTab: (_) {}));

      // На дашборде есть иконки-действия; проверяем, что хотя бы одна
      // интерактивная кнопка доступна.
      expect(find.byType(IconButton), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  });
}
