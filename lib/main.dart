import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'db/database_helper.dart';
import 'chat/chat_sync.dart';
import 'screens/home_screen.dart';
import 'screens/splash_screen.dart';
import 'screens/registration_screen.dart';
import 'sync/sync_service.dart';
import 'utils/app_messages.dart';
import 'utils/app_settings.dart';
import 'utils/notification_service.dart';
import 'utils/startup_log.dart';
import 'theme/app_theme.dart';

/// Шаг инициализации не должен держать запуск дольше этого времени.
const Duration _startupStepTimeout = Duration(seconds: 12);

/// ВАЖНО: каждый шаг инициализации обёрнут в try/catch и в таймаут.
///
/// Раньше исключение (или зависание) на любом шаге — например, миграция базы
/// данных или отсутствующий ресурс иконки у плагина уведомлений — убивало
/// приложение ещё до runApp. Снаружи это выглядит как чёрный/белый экран.
///
/// Теперь:
///   * сбой шага не мешает запуску;
///   * зависание шага прерывается через 12 секунд;
///   * если что-то пошло не так, показывается экран с текстом ошибки,
///     который можно выделить и переслать разработчику.
void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Ловим ошибки фреймворка, чтобы они попадали в журнал, а не только в logcat.
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    StartupLog.add('Flutter', details.exceptionAsString());
  };

  // В release упавший виджет показывал пустой серый/чёрный прямоугольник.
  // Теперь вместо пустоты — читаемый текст ошибки.
  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: const Color(0xFFFFEBEE),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SingleChildScrollView(
          child: Text(
            'Ошибка интерфейса:\n${details.exceptionAsString()}',
            style: const TextStyle(color: Color(0xFFB71C1C), fontSize: 12),
          ),
        ),
      ),
    );
  };

  // ВАЖНО: сначала показываем интерфейс (первый кадр), и только потом
  // выполняем инициализацию. Иначе Android держит белую заставку, пока
  // не закончится синхронизация/миграция базы/плагины — снаружи это выглядит
  // как «приложение зависло на белом экране».
  runApp(const FamilyListsApp());

  unawaited(_bootstrap());
}

/// Инициализация в фоне: каждый шаг ограничен таймаутом и не может
/// уронить приложение. Ошибки сохраняются в [StartupLog]
/// (видны в «Настройки → Диагностика»).
Future<void> _bootstrap() async {
  await _guarded('Синхронизация', () => SyncService.init());

  await _guarded('База данных', () async {
    final db = await DatabaseHelper.instance.database;
    await db.rawQuery('SELECT COUNT(*) FROM tasks');
    StartupLog.info('База данных: схема v16 открыта');
  });

  await _guarded('Уведомления', () async {
    await NotificationService.init();
    // Разрешение спрашиваем не при запуске (это подвешивало старт),
    // а в момент первой установки напоминания.
  });

  // Автоматическая синхронизация: если семья уже подключена к облаку,
  // данные подтягиваются сами — кнопка «Синхронизировать» остаётся для ручного
  // запуска. Ошибки здесь не показываются и не мешают работе.
  await _guarded('Очередь чата', () => ChatSync.flush());
  await _guarded('Автосинхронизация', () => SyncService.autoSync());
}

/// Толкает очередь чата и подтягивает облако.
///
/// Порядок важен: сначала `ChatSync.flush` (он загружает фото и только потом
/// ставит сообщению `sent`), затем общая синхронизация.
Future<void> _syncNow() async {
  try {
    await ChatSync.flush();
  } catch (_) {
    // без сети очередь останется до следующего раза
  }
  try {
    await SyncService.autoSync();
  } catch (_) {
    // без сети работаем на локальных данных
  }
}

/// Выполняет шаг инициализации, не давая ему уронить или подвесить приложение.
Future<void> _guarded(String section, Future<void> Function() action) async {
  try {
    await action().timeout(_startupStepTimeout);
  } on TimeoutException {
    StartupLog.add(section, 'шаг не завершился за 12 секунд (зависание)');
  } catch (e) {
    StartupLog.add(section, e);
  }
}

/// Экран «запуск с ошибками»: показывает тексты сбоев до открытия приложения.
class StartupErrorApp extends StatelessWidget {
  const StartupErrorApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        appBar: AppBar(
          backgroundColor: Colors.red.shade700,
          foregroundColor: Colors.white,
          title: const Text('Ошибка запуска'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Приложение запустилось с ошибками. Выделите текст ниже, '
              'скопируйте и пришлите разработчику — по нему будет видна '
              'точная причина.',
              style: TextStyle(fontSize: 14),
            ),
            const SizedBox(height: 12),
            ...StartupLog.messages.map(
              (message) => Card(
                color: Colors.red.shade50,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: SelectableText(
                    message,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => runApp(const FamilyListsApp()),
              child: const Text('Продолжить в приложение (часть данных может не работать)'),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class FamilyListsApp extends StatefulWidget {
  const FamilyListsApp({super.key});

  @override
  State<FamilyListsApp> createState() => _FamilyListsAppState();
}

class _FamilyListsAppState extends State<FamilyListsApp>
    with WidgetsBindingObserver {
  bool _isDarkMode = false;
  double _fontSize = 1.0;
  bool _isLoading = true;
  bool _isRegistered = false;

  // Тёмная тема по расписанию
  bool _themeAuto = false;
  String _darkFrom = '20:00';
  String _darkTo = '07:00';
  Timer? _themeTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSettings();
  }

  @override
  void dispose() {
    _themeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// При возврате в приложение — тихо подтягиваем изменения из облака
  /// и пересчитываем тему, если включено расписание.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Сообщение, отправленное офлайн и закрытое в фоне, должно уйти
      // при возврате в приложение — даже если чат не открывали.
      unawaited(_syncNow());
      if (_themeAuto) _applyAutoTheme();
    }
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final themeAuto = await AppSettings.themeAuto();
    final darkFrom = await AppSettings.darkFrom();
    final darkTo = await AppSettings.darkTo();

    if (!mounted) return;
    setState(() {
      _themeAuto = themeAuto;
      _darkFrom = darkFrom;
      _darkTo = darkTo;
      _isDarkMode = themeAuto
          ? AppSettings.isNightNow(darkFrom, darkTo)
          : (prefs.getBool('isDarkMode') ?? false);
      _fontSize = prefs.getDouble('fontSize') ?? 1.0;
      _isRegistered = (prefs.getString('my_name') ?? '').isNotEmpty;
      _isLoading = false;
    });

    _restartThemeTimer();
  }

  /// Раз в минуту проверяем, не пора ли переключить тему.
  void _restartThemeTimer() {
    _themeTimer?.cancel();
    if (!_themeAuto) return;
    _themeTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      _applyAutoTheme();
    });
  }

  void _applyAutoTheme() {
    if (!mounted || !_themeAuto) return;
    final shouldBeDark = AppSettings.isNightNow(_darkFrom, _darkTo);
    if (shouldBeDark != _isDarkMode) {
      setState(() => _isDarkMode = shouldBeDark);
    }
  }

  /// Переключение темы вручную отключает расписание.
  Future<void> toggleTheme(bool value) async {
    setState(() {
      _isDarkMode = value;
      _themeAuto = false;
    });
    _themeTimer?.cancel();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isDarkMode', value);
    await AppSettings.setThemeAuto(false);
  }

  Future<void> changeFontSize(double value) async {
    setState(() => _fontSize = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('fontSize', value);
  }

  /// Вызывается из «Настроек», когда меняют расписание тёмной темы.
  Future<void> applyThemeSchedule({
    required bool auto,
    required String from,
    required String to,
  }) async {
    await AppSettings.setThemeAuto(auto);
    await AppSettings.setDarkRange(from, to);
    setState(() {
      _themeAuto = auto;
      _darkFrom = from;
      _darkTo = to;
      _isDarkMode = auto
          ? AppSettings.isNightNow(from, to)
          : (Theme.of(context).brightness == Brightness.dark);
    });
    _restartThemeTimer();
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const MaterialApp(
        home: Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }

    return MaterialApp(
      title: 'Семейные списки',
      debugShowCheckedModeBanner: false,
      // Глобальный мессенджер: сообщения можно показывать из любого места,
      // в том числе из фоновой синхронизации без BuildContext.
      scaffoldMessengerKey: AppMessages.messengerKey,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _isDarkMode ? ThemeMode.dark : ThemeMode.light,
      // Русская локализация нужна, чтобы календарь и выбор даты/времени
      // были на русском (иначе showDatePicker с locale: ru падает).
      locale: const Locale('ru'),
      supportedLocales: const [
        Locale('ru'),
        Locale('en'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(_fontSize),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: _StartGate(
        child: _isRegistered
            ? HomeScreen(
                onThemeChanged: toggleTheme,
                onFontSizeChanged: changeFontSize,
                onThemeScheduleChanged: applyThemeSchedule,
              )
            : RegistrationScreen(
                onRegistrationComplete: () {
                  setState(() => _isRegistered = true);
                },
              ),
      ),
    );
  }
}


/// Показывает заставку 5 секунд, затем плавно открывает приложение.
class _StartGate extends StatefulWidget {
  const _StartGate({required this.child});

  final Widget child;

  @override
  State<_StartGate> createState() => _StartGateState();
}

class _StartGateState extends State<_StartGate> {
  bool _showSplash = true;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      child: _showSplash
          ? SplashScreen(
              onFinished: () => setState(() => _showSplash = false),
            )
          : widget.child,
    );
  }
}