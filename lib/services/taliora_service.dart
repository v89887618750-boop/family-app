import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Одна позиция матрицы судьбы.
class ArcanaPosition {
  const ArcanaPosition({
    required this.arcana,
    required this.name,
    required this.keyword,
    required this.emoji,
  });

  final int arcana;
  final String name;
  final String keyword;
  final String emoji;
}

/// Матрица судьбы по 22 арканам (система отличается от квадрата Пифагора,
/// который приложение считает локально).
class DestinyMatrix {
  const DestinyMatrix({
    required this.positions,
    required this.citation,
    required this.sourceUrl,
  });

  /// Ключ позиции API → значение.
  final Map<String, ArcanaPosition> positions;
  final String citation;
  final String sourceUrl;
}

/// Клиент Taliora: бесплатно, без ключа, данные по лицензии CC BY 4.0.
///
/// Лицензия требует указывать источник, поэтому в интерфейсе есть ссылка
/// на taliora.ru, а сервис отдаёт готовую строку цитирования.
class TalioraService {
  const TalioraService._();

  static const String base = 'https://taliora.ru/api/public/matrix';
  static const String siteUrl = 'https://taliora.ru';
  static const String _userAgent = 'family_lists/2.0 (Flutter; Android)';

  /// Названия позиций по-русски в порядке показа.
  static const List<({String key, String label})> positionLabels = [
    (key: 'personal', label: 'Личное'),
    (key: 'social', label: 'Социальное'),
    (key: 'soul', label: 'Душа'),
    (key: 'body', label: 'Тело'),
    (key: 'spirit', label: 'Дух'),
    (key: 'center', label: 'Центр'),
    (key: 'talents', label: 'Таланты'),
    (key: 'karma', label: 'Карма'),
    (key: 'money', label: 'Деньги'),
    (key: 'relationships', label: 'Отношения'),
    (key: 'destiny', label: 'Предназначение'),
    (key: 'purpose', label: 'Цель'),
  ];

  /// Матрица для даты. Результат детерминирован, поэтому кэшируется навсегда.
  static Future<DestinyMatrix?> load(DateTime date) async {
    final key = 'taliora_${date.year}-${date.month}-${date.day}';
    final prefs = await SharedPreferences.getInstance();

    final cached = prefs.getString(key);
    if (cached != null) {
      final parsed = parse(cached);
      if (parsed != null) return parsed;
    }

    final body = await _get('${date.day}/${date.month}/${date.year}');
    if (body == null) return null;

    final parsed = parse(body);
    if (parsed == null) return null;

    await prefs.setString(key, body);
    return parsed;
  }

  /// Разбор ответа API. Тестируется без сети.
  static DestinyMatrix? parse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;

    final matrix = decoded['matrix'];
    if (matrix is! Map) return null;

    final positions = <String, ArcanaPosition>{};
    for (final entry in matrix.entries) {
      final value = entry.value;
      if (value is! Map) continue;

      final arcana = value['arcana'];
      final name = value['name'];
      if (arcana is! num || name is! String || name.isEmpty) continue;

      positions[entry.key.toString()] = ArcanaPosition(
        arcana: arcana.toInt(),
        name: name,
        keyword: (value['keyword'] ?? '').toString(),
        emoji: (value['emoji'] ?? '').toString(),
      );
    }

    if (positions.isEmpty) return null;

    return DestinyMatrix(
      positions: positions,
      citation: (decoded['suggested_citation'] ?? '').toString(),
      sourceUrl: (decoded['source_url'] ?? siteUrl).toString(),
    );
  }

  static Future<String?> _get(String path) async {
    try {
      final response = await http
          .get(
            Uri.parse('$base/$path'),
            headers: const <String, String>{'User-Agent': _userAgent},
          )
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200) return null;
      return utf8.decode(response.bodyBytes);
    } catch (_) {
      return null;
    }
  }
}
