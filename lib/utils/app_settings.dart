import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Все пользовательские настройки в одном месте.
///
/// Хранятся в SharedPreferences (локально), синхронизация им не нужна:
/// это настройки конкретного устройства.
class AppSettings {
  AppSettings._();

  /// Индекс первого экрана при запуске (0 — Главная, 1 — Дела, …).
  static const String _kStartScreen = 'start_screen';

  /// Скрытые категории (не показываются в выпадающих списках).
  static const String _kHiddenCategories = 'hidden_categories';

  /// Напоминания включены.
  static const String _kNotificationsEnabled = 'notifications_enabled';

  /// Время напоминания по умолчанию для задач без указанного времени.
  static const String _kDefaultReminderTime = 'default_reminder_time';

  /// Тёмная тема по расписанию.
  static const String _kThemeAuto = 'theme_auto';
  static const String _kDarkFrom = 'dark_from';
  static const String _kDarkTo = 'dark_to';

  /// Кто я в семье: sync_id и имя выбранного человека из древа.
  static const String _kMemberSyncId = 'my_member_sync_id';
  static const String _kMemberName = 'my_member_name';

  /// Текущая комната (квартира) устройства: sync_id и имя.
  static const String _kRoomSyncId = 'my_room_sync_id';
  static const String _kRoomName = 'my_room_name';

  /// Город для погоды (координаты подставляются из геокодера).
  static const String _kWeatherCity = 'weather_city';
  static const String _kTreeEmptyCells = 'tree_show_empty_cells';

  /// Показывать ли пустые ячейки «Добавить отца/мать» в древе.
  static Future<bool> showEmptyCells() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kTreeEmptyCells) ?? true;
  }

  static Future<void> setShowEmptyCells(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kTreeEmptyCells, value);
  }

  static const String _kWeatherLat = 'weather_lat';
  static const String _kWeatherLon = 'weather_lon';

  // --- Город для погоды ---

  /// `null`, если город не выбран.
  static Future<({String city, double lat, double lon})?> weatherPlace() async {
    final prefs = await SharedPreferences.getInstance();
    final city = prefs.getString(_kWeatherCity);
    final lat = prefs.getDouble(_kWeatherLat);
    final lon = prefs.getDouble(_kWeatherLon);
    if (city == null || city.isEmpty || lat == null || lon == null) {
      return null;
    }
    return (city: city, lat: lat, lon: lon);
  }

  static Future<void> setWeatherPlace(
    String city,
    double lat,
    double lon,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kWeatherCity, city);
    await prefs.setDouble(_kWeatherLat, lat);
    await prefs.setDouble(_kWeatherLon, lon);
  }

  static Future<void> clearWeatherPlace() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kWeatherCity);
    await prefs.remove(_kWeatherLat);
    await prefs.remove(_kWeatherLon);
  }

  /// Профиль, созданный при регистрации на этом устройстве.
  /// Нужен, чтобы предложить удалить его, если человек уже есть в древе.
  static const String _kRegisteredMemberSyncId = 'registered_member_sync_id';

  // --- Профиль, созданный при регистрации ---

  /// Хранит не сам код, а его SHA-256: подсмотреть в настройках нельзя.
  static String _pinKey(String roomSyncId) => 'room_pin_$roomSyncId';

  static String hashPin(String pin) => sha256.convert(utf8.encode(pin)).toString();

  /// Установлен ли «домофон» у квартиры.
  static Future<bool> hasRoomPin(String? roomSyncId) async {
    if (roomSyncId == null || roomSyncId.isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(_pinKey(roomSyncId));
    return value != null && value.isNotEmpty;
  }

  static Future<bool> checkRoomPin(String? roomSyncId, String pin) async {
    if (roomSyncId == null || roomSyncId.isEmpty) return true;
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_pinKey(roomSyncId));
    if (stored == null || stored.isEmpty) return true;
    return stored == hashPin(pin);
  }

  static Future<void> setRoomPin(String roomSyncId, String? pin) async {
    final prefs = await SharedPreferences.getInstance();
    if (pin == null || pin.isEmpty) {
      await prefs.remove(_pinKey(roomSyncId));
    } else {
      await prefs.setString(_pinKey(roomSyncId), hashPin(pin));
    }
  }

  static Future<String?> registeredMemberSyncId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kRegisteredMemberSyncId);
  }

  static Future<void> setRegisteredMemberSyncId(String? syncId) async {
    final prefs = await SharedPreferences.getInstance();
    if (syncId == null || syncId.isEmpty) {
      await prefs.remove(_kRegisteredMemberSyncId);
    } else {
      await prefs.setString(_kRegisteredMemberSyncId, syncId);
    }
  }

  // --- Комната устройства ---

  static Future<String?> myRoomSyncId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kRoomSyncId);
  }

  static Future<String?> myRoomName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kRoomName);
  }

  static Future<void> setMyRoom(String? syncId, String? name) async {
    final prefs = await SharedPreferences.getInstance();
    if (syncId == null || syncId.isEmpty) {
      await prefs.remove(_kRoomSyncId);
    } else {
      await prefs.setString(_kRoomSyncId, syncId);
    }
    if (name == null || name.isEmpty) {
      await prefs.remove(_kRoomName);
    } else {
      await prefs.setString(_kRoomName, name);
    }
  }

  // --- Кто я в семье ---

  static Future<String?> myMemberSyncId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kMemberSyncId);
  }

  static Future<String?> myMemberName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kMemberName);
  }

  /// Запоминает, кем из членов семьи является владелец телефона.
  /// Пустые значения сбрасывают выбор.
  static Future<void> setMyMember(String? syncId, String? name) async {
    final prefs = await SharedPreferences.getInstance();
    if (syncId == null || syncId.isEmpty) {
      await prefs.remove(_kMemberSyncId);
    } else {
      await prefs.setString(_kMemberSyncId, syncId);
    }
    if (name == null || name.isEmpty) {
      await prefs.remove(_kMemberName);
    } else {
      await prefs.setString(_kMemberName, name);
    }
  }

  // --- Первый экран ---

  static Future<int> startScreen() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kStartScreen) ?? 0;
  }

  static Future<void> setStartScreen(int index) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kStartScreen, index);
  }

  // --- Скрытые категории ---

  static Future<List<String>> hiddenCategories() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_kHiddenCategories) ?? <String>[];
  }

  static Future<void> setHiddenCategories(List<String> names) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kHiddenCategories, names);
  }

  static Future<void> setCategoryHidden(String name, bool hidden) async {
    final current = await hiddenCategories();
    final next = <String>[...current];
    if (hidden) {
      if (!next.contains(name)) next.add(name);
    } else {
      next.remove(name);
    }
    await setHiddenCategories(next);
  }

  /// Список категорий без скрытых.
  static List<String> visibleCategories(
    List<String> all,
    List<String> hidden,
  ) {
    final visible = all.where((c) => !hidden.contains(c)).toList();
    // Если скрыли всё — показываем всё, иначе не из чего выбирать.
    return visible.isEmpty ? all : visible;
  }

  // --- Уведомления ---

  static Future<bool> notificationsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kNotificationsEnabled) ?? true;
  }

  static Future<void> setNotificationsEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kNotificationsEnabled, value);
  }

  /// Время по умолчанию «ЧЧ:ММ».
  static Future<String> defaultReminderTime() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kDefaultReminderTime) ?? '09:00';
  }

  static Future<void> setDefaultReminderTime(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDefaultReminderTime, value);
  }

  // --- Тёмная тема по расписанию ---

  static Future<bool> themeAuto() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kThemeAuto) ?? false;
  }

  static Future<void> setThemeAuto(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kThemeAuto, value);
  }

  static Future<String> darkFrom() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kDarkFrom) ?? '20:00';
  }

  static Future<String> darkTo() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kDarkTo) ?? '07:00';
  }

  static Future<void> setDarkRange(String from, String to) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDarkFrom, from);
    await prefs.setString(_kDarkTo, to);
  }

  /// Нужна ли сейчас тёмная тема, если включено расписание.
  static bool isNightNow(String from, String to, {DateTime? now}) {
    final current = now ?? DateTime.now();
    final fromMinutes = _toMinutes(from);
    final toMinutes = _toMinutes(to);
    if (fromMinutes == null || toMinutes == null) return false;

    final nowMinutes = current.hour * 60 + current.minute;
    if (fromMinutes == toMinutes) return false;
    if (fromMinutes < toMinutes) {
      // Например, 12:00–18:00 — дневной интервал.
      return nowMinutes >= fromMinutes && nowMinutes < toMinutes;
    }
    // Через полночь: 20:00–07:00.
    return nowMinutes >= fromMinutes || nowMinutes < toMinutes;
  }

  static int? _toMinutes(String value) {
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return hour * 60 + minute;
  }
}

