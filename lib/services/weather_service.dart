import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Ошибка погоды с человекочитаемым текстом.
class WeatherException implements Exception {
  const WeatherException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Снимок погоды: то, что показываем на карточке.
class WeatherSnapshot {
  const WeatherSnapshot({
    required this.city,
    required this.temperature,
    required this.feelsLike,
    required this.code,
    required this.windSpeed,
    required this.humidity,
    required this.fetchedAt,
    this.stale = false,
  });

  final String city;
  final double temperature;
  final double feelsLike;
  final int code;
  final double windSpeed;
  final int humidity;
  final DateTime fetchedAt;

  /// Данные из кэша, обновить не удалось (нет сети).
  final bool stale;

  String get emoji {
    if (code == 0) return '☀️';
    if (code <= 2) return '🌤️';
    if (code == 3) return '☁️';
    if (code == 45 || code == 48) return '🌫️';
    if (code >= 51 && code <= 57) return '🌦️';
    if (code >= 61 && code <= 67) return '🌧️';
    if (code >= 71 && code <= 77) return '🌨️';
    if (code >= 80 && code <= 82) return '🌦️';
    if (code >= 85 && code <= 86) return '🌨️';
    if (code >= 95) return '⛈️';
    return '🌡️';
  }

  String get description {
    if (code == 0) return 'Ясно';
    if (code == 1) return 'Малооблачно';
    if (code == 2) return 'Переменная облачность';
    if (code == 3) return 'Пасмурно';
    if (code == 45 || code == 48) return 'Туман';
    if (code == 51 || code == 53 || code == 55) return 'Морось';
    if (code == 56 || code == 57) return 'Ледяная морось';
    if (code == 61 || code == 63 || code == 65) return 'Дождь';
    if (code == 66 || code == 67) return 'Ледяной дождь';
    if (code == 71 || code == 73 || code == 75) return 'Снег';
    if (code == 77) return 'Снежная крупа';
    if (code == 80 || code == 81 || code == 82) return 'Ливень';
    if (code == 85 || code == 86) return 'Снегопад';
    if (code == 95) return 'Гроза';
    if (code == 96 || code == 99) return 'Гроза с градом';
    return 'Погода';
  }

  /// «+21°» с правильным знаком.
  String get temperatureText {
    final rounded = temperature.round();
    return rounded > 0 ? '+$rounded°' : '$rounded°';
  }

  String get feelsLikeText {
    final rounded = feelsLike.round();
    return rounded > 0 ? '+$rounded°' : '$rounded°';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'city': city,
        'temperature': temperature,
        'feels_like': feelsLike,
        'code': code,
        'wind': windSpeed,
        'humidity': humidity,
        'fetched_at': fetchedAt.toIso8601String(),
      };

  static WeatherSnapshot fromJson(Map<String, dynamic> json) {
    return WeatherSnapshot(
      city: (json['city'] as String?) ?? '',
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0,
      feelsLike: (json['feels_like'] as num?)?.toDouble() ?? 0,
      code: (json['code'] as num?)?.toInt() ?? 0,
      windSpeed: (json['wind'] as num?)?.toDouble() ?? 0,
      humidity: (json['humidity'] as num?)?.toInt() ?? 0,
      fetchedAt:
          DateTime.tryParse((json['fetched_at'] as String?) ?? '') ??
              DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// Погода через Open-Meteo: бесплатно, без API-ключа и регистрации.
///
/// Город задаётся вручную в настройках — разрешения геолокации не нужны.
/// Результат кэшируется в SharedPreferences с TTL, чтобы не дёргать сеть
/// при каждом открытии экрана.
class WeatherService {
  WeatherService._();

  static const String _base = 'https://api.open-meteo.com/v1/forecast';
  static const String _geoBase =
      'https://geocoding-api.open-meteo.com/v1/search';
  static const String _cacheKey = 'weather_cache';
  static const String _cacheAtKey = 'weather_cache_at';

  /// Время жизни кэша. По умолчанию 30 минут.
  static Duration ttl = const Duration(minutes: 30);

  /// Подмена HTTP-клиента в тестах.
  static http.Client? overrideClient;

  static http.Client? _defaultClient;

  static http.Client get _client =>
      overrideClient ?? (_defaultClient ??= http.Client());

  /// Закрыть клиент по умолчанию (например, в тестах).
  static void disposeClient() {
    _defaultClient?.close();
    _defaultClient = null;
  }

  // ---------------------------------------------------------------------------
  // Город
  // ---------------------------------------------------------------------------

  static Future<({double lat, double lon, String name})> geocode(
    String query,
  ) async {
    final value = query.trim();
    if (value.isEmpty) {
      throw const WeatherException('Введите название города');
    }

    final uri = Uri.parse(_geoBase).replace(
      queryParameters: <String, String>{
        'name': value,
        'count': '1',
        'language': 'ru',
        'format': 'json',
      },
    );

    final http.Response response;
    try {
      response = await _client.get(uri).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw const WeatherException('Нет связи с сервисом погоды');
    }

    if (response.statusCode != 200) {
      throw WeatherException('Сервис погоды недоступен (${response.statusCode})');
    }

    final Map<String, dynamic> body;
    try {
      body = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw const WeatherException('Сервис погоды вернул непонятный ответ');
    }

    final results = body['results'];
    if (results is! List || results.isEmpty) {
      throw WeatherException('Город «$value» не найден');
    }

    final first = results.first as Map<String, dynamic>;
    final lat = (first['latitude'] as num?)?.toDouble();
    final lon = (first['longitude'] as num?)?.toDouble();
    if (lat == null || lon == null) {
      throw WeatherException('Не удалось определить координаты для «$value»');
    }

    final name = (first['name'] as String?)?.trim();
    final country = (first['country'] as String?)?.trim();
    final label = <String>[
      if (name != null && name.isNotEmpty) name,
      if (country != null && country.isNotEmpty) country,
    ].join(', ');

    return (lat: lat, lon: lon, name: label.isEmpty ? value : label);
  }

  // ---------------------------------------------------------------------------
  // Погода
  // ---------------------------------------------------------------------------

  /// Снимок с учётом кэша. `force` — обновить из сети.
  static Future<WeatherSnapshot> load({
    required String city,
    required double lat,
    required double lon,
    bool force = false,
  }) async {
    final cached = await readCache();

    if (!force && cached != null && !_expired(cached)) {
      return cached;
    }

    try {
      final fresh = await _fetch(city: city, lat: lat, lon: lon);
      await writeCache(fresh);
      return fresh;
    } on WeatherException {
      // Нет сети — показываем кэш, если он есть.
      if (cached != null) {
        return WeatherSnapshot(
          city: cached.city,
          temperature: cached.temperature,
          feelsLike: cached.feelsLike,
          code: cached.code,
          windSpeed: cached.windSpeed,
          humidity: cached.humidity,
          fetchedAt: cached.fetchedAt,
          stale: true,
        );
      }
      rethrow;
    }
  }

  static Future<WeatherSnapshot> _fetch({
    required String city,
    required double lat,
    required double lon,
  }) async {
    final uri = Uri.parse(_base).replace(
      queryParameters: <String, String>{
        'latitude': lat.toStringAsFixed(4),
        'longitude': lon.toStringAsFixed(4),
        'current':
            'temperature_2m,apparent_temperature,weather_code,wind_speed_10m,relative_humidity_2m',
        'timezone': 'auto',
      },
    );

    final http.Response response;
    try {
      response = await _client.get(uri).timeout(const Duration(seconds: 15));
    } catch (_) {
      throw const WeatherException('Нет связи с сервисом погоды');
    }

    if (response.statusCode != 200) {
      throw WeatherException('Погода недоступна (${response.statusCode})');
    }

    final Map<String, dynamic> body;
    try {
      body = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      throw const WeatherException('Сервис погоды вернул непонятный ответ');
    }

    final current = body['current'];
    if (current is! Map<String, dynamic>) {
      throw const WeatherException('В ответе нет текущей погоды');
    }

    final temperature = (current['temperature_2m'] as num?)?.toDouble();
    if (temperature == null) {
      throw const WeatherException('В ответе нет температуры');
    }

    return WeatherSnapshot(
      city: city,
      temperature: temperature,
      feelsLike:
          (current['apparent_temperature'] as num?)?.toDouble() ?? temperature,
      code: (current['weather_code'] as num?)?.toInt() ?? 0,
      windSpeed: (current['wind_speed_10m'] as num?)?.toDouble() ?? 0,
      humidity: (current['relative_humidity_2m'] as num?)?.toInt() ?? 0,
      fetchedAt: DateTime.now(),
    );
  }

  // ---------------------------------------------------------------------------
  // Кэш
  // ---------------------------------------------------------------------------

  static bool _expired(WeatherSnapshot cached) {
    return DateTime.now().difference(cached.fetchedAt) > ttl;
  }

  static Future<WeatherSnapshot?> readCache() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_cacheKey);
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return WeatherSnapshot.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  static Future<void> writeCache(WeatherSnapshot snapshot) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cacheKey, jsonEncode(snapshot.toJson()));
    await prefs.setInt(
      _cacheAtKey,
      snapshot.fetchedAt.millisecondsSinceEpoch,
    );
  }

  static Future<void> clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cacheKey);
    await prefs.remove(_cacheAtKey);
  }
}
