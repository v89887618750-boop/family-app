import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Что пришло на сегодня: текст гороскопа и положение светил.
class AstroDay {
  const AstroDay({
    required this.date,
    required this.sign,
    required this.text,
    required this.sunSign,
    required this.moonSign,
    required this.moonPhase,
    required this.moonIllumination,
    required this.retrogradePlanets,
  });

  final String date;

  /// Знак, для которого сгенерирован текст (английский ключ: `Leo`).
  final String sign;
  final String text;

  final String sunSign;
  final String moonSign;
  final String moonPhase;
  final double moonIllumination;

  /// Планеты, которые сейчас ретроградны (ключи API).
  final List<String> retrogradePlanets;
}

/// Клиент CosmyDay: бесплатный, без ключа.
///
/// Условия сервиса требуют видимую ссылку на cosmyday.com там, где
/// показываются его данные, и просят не опрашивать чаще, чем меняются
/// данные. Поэтому ответ кэшируется на сутки, а в интерфейсе стоит ссылка.
class CosmyDayService {
  const CosmyDayService._();

  static const String base = 'https://api.cosmyday.com';
  static const String attributionUrl = 'https://cosmyday.com';

  /// Приложение представляется в User-Agent, как просит документация.
  static const String _userAgent = 'family_lists/2.0 (Flutter; Android)';

  static String _isoDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  /// Гороскоп на сегодня для знака (`leo`). null — если сервис недоступен.
  static Future<AstroDay?> daily(String signKey) async {
    final today = _isoDate(DateTime.now());
    final cacheKey = 'cosmyday_${signKey}_$today';
    final prefs = await SharedPreferences.getInstance();

    final cached = prefs.getString(cacheKey);
    if (cached != null) {
      final parsed = parse(cached);
      if (parsed != null) return parsed;
    }

    final body = await _get('/content/daily/$signKey');
    if (body == null) return null;

    final parsed = parse(body);
    if (parsed == null) return null;

    await _pruneCache(prefs, today);
    await prefs.setString(cacheKey, body);
    return parsed;
  }

  /// Прошлые дни больше не нужны — не копим их в настройках.
  static Future<void> _pruneCache(
    SharedPreferences prefs,
    String today,
  ) async {
    for (final key in prefs.getKeys().toList()) {
      if (!key.startsWith('cosmyday_')) continue;
      if (!key.endsWith(today)) await prefs.remove(key);
    }
  }

  /// Разбор ответа `/content/daily/{sign}`. Тестируется без сети.
  static AstroDay? parse(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return null;
    }
    if (decoded is! Map) return null;

    // Текст гороскопа в приложении больше не показывается, поэтому ответ
    // без него остаётся годным ради блока «Небо сегодня».
    final rawText = decoded['content'];
    final text = rawText is String ? rawText.trim() : '';

    final sky = decoded['sky'];
    final skyMap = sky is Map ? sky : const <String, dynamic>{};

    String signOf(Object? entry) {
      if (entry is! Map) return '';
      final sign = entry['sign'];
      return sign is String ? sign : '';
    }

    final moon = skyMap['moon'];
    final moonMap = moon is Map ? moon : const <String, dynamic>{};

    final retrograde = <String>[];
    for (final entry in skyMap.entries) {
      final value = entry.value;
      if (value is! Map) continue;
      if (value['retrograde'] == true) retrograde.add(entry.key.toString());
    }

    final illumination = moonMap['illumination'];

    final sunSign = signOf(skyMap['sun']);
    final moonSign = signOf(moon);

    // Ничего полезного не пришло — считаем ответ пустым.
    if (text.isEmpty && sunSign.isEmpty && moonSign.isEmpty) return null;

    return AstroDay(
      date: (decoded['date'] ?? '').toString(),
      sign: (decoded['sign'] ?? '').toString(),
      text: text,
      sunSign: sunSign,
      moonSign: moonSign,
      moonPhase: (moonMap['phase'] ?? '').toString(),
      moonIllumination: illumination is num ? illumination.toDouble() : 0,
      retrogradePlanets: retrograde,
    );
  }

  static Future<String?> _get(String path) async {
    try {
      final response = await http
          .get(
            Uri.parse('$base$path'),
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
