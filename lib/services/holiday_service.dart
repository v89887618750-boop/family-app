import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Государственные праздники из Nager.Date (https://date.nager.at).
///
/// Ключ не нужен, но сервис бесплатный и не гарантирует скорость, поэтому
/// ответ кэшируется на год: праздники не меняются, а календарь открывается
/// часто. Без сети показываем то, что уже приехало раньше, и молчим —
/// календарь не должен ломаться из-за праздников.
class HolidayService {
  const HolidayService._();

  /// Страна по умолчанию. Позже можно вынести в настройки.
  static const String country = 'RU';

  static const String _cachePrefix = 'holidays_';

  /// Праздники года: ключ `2026-01-01` → «Новый год».
  static Future<Map<String, String>> forYear(int year) async {
    final cached = await _readCache(year);
    if (cached != null) return cached;

    final body = await _fetchBody(year);
    if (body == null) return const <String, String>{};

    final parsed = parse(body);
    if (parsed.isEmpty) return const <String, String>{};

    await _writeCache(year, body);
    return parsed;
  }

  /// Разбор ответа API. Вынесен отдельно: тестируется без сети.
  static Map<String, String> parse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return const <String, String>{};
    }
    if (decoded is! List) return const <String, String>{};

    final result = <String, String>{};
    for (final item in decoded) {
      if (item is! Map) continue;
      final date = item['date'];
      final localName = item['localName'] ?? item['name'];
      if (date is! String || date.isEmpty) continue;
      if (localName is! String || localName.isEmpty) continue;
      result[date] = localName;
    }
    return result;
  }

  static String _cacheKey(int year) => '$_cachePrefix${country}_$year';

  static Future<Map<String, String>?> _readCache(int year) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey(year));
      if (raw == null || raw.isEmpty) return null;
      final parsed = parse(raw);
      return parsed.isEmpty ? null : parsed;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeCache(int year, String body) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey(year), body);
    } catch (_) {
      // Кэш — необязательная оптимизация.
    }
  }

  static Future<String?> _fetchBody(int year) async {
    try {
      final response = await http
          .get(
            Uri.parse(
              'https://date.nager.at/api/v3/PublicHolidays/$year/$country',
            ),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) return null;

      // Декодируем байты сами: при `response.body` без charset в заголовке
      // http берёт latin1, и русские названия превращаются в каракули.
      return utf8.decode(response.bodyBytes);
    } catch (_) {
      return null;
    }
  }
}
