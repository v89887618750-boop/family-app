import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Категория ошибки: по ней UI выбирает понятный текст и решает, повторять ли.
enum SupabaseErrorKind {
  notConfigured,
  network,
  timeout,
  badRequest,
  unauthorized,
  forbidden,
  notFound,
  conflict,
  rateLimited,
  server,
  invalidData,
}

/// Единая ошибка слоя Supabase.
class SupabaseException implements Exception {
  const SupabaseException(
    this.message, {
    this.kind = SupabaseErrorKind.badRequest,
    this.statusCode,
    this.details,
  });

  final String message;
  final SupabaseErrorKind kind;
  final int? statusCode;
  final String? details;

  /// Имеет ли смысл повторять запрос.
  bool get isRetriable =>
      kind == SupabaseErrorKind.network ||
      kind == SupabaseErrorKind.timeout ||
      kind == SupabaseErrorKind.server ||
      kind == SupabaseErrorKind.rateLimited;

  @override
  String toString() => message;
}

/// Сессия пользователя: токены и срок жизни access-токена.
class SupabaseSession {
  const SupabaseSession({
    this.accessToken,
    this.refreshToken,
    this.expiresAtMs = 0,
    this.email,
  });

  static const SupabaseSession empty = SupabaseSession();

  final String? accessToken;
  final String? refreshToken;
  final int expiresAtMs;
  final String? email;

  bool get isSignedIn => (accessToken ?? '').isNotEmpty;

  /// Токен истекает в ближайшие 2 минуты — пора обновлять.
  bool get isExpiringSoon {
    if (!isSignedIn) return false;
    if (expiresAtMs == 0) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    return expiresAtMs - now < const Duration(minutes: 2).inMilliseconds;
  }

  bool get canRefresh => (refreshToken ?? '').isNotEmpty;

  SupabaseSession copyWith({
    String? accessToken,
    String? refreshToken,
    int? expiresAtMs,
    String? email,
  }) {
    return SupabaseSession(
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiresAtMs: expiresAtMs ?? this.expiresAtMs,
      email: email ?? this.email,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'access': accessToken,
        'refresh': refreshToken,
        'expires': expiresAtMs,
        'email': email,
      };
}

/// Абстракция хранилища сессии: в приложении — SharedPreferences,
/// в тестах — память.
abstract class TokenStorage {
  Future<SupabaseSession> load();
  Future<void> save(SupabaseSession session);
  Future<void> clear();
}

class SharedPrefsTokenStorage implements TokenStorage {
  static const String _kAccess = 'sb_access_token';
  static const String _kRefresh = 'sb_refresh_token';
  static const String _kExpires = 'sb_expires_at';
  static const String _kEmail = 'sb_email';

  @override
  Future<SupabaseSession> load() async {
    final prefs = await SharedPreferences.getInstance();
    return SupabaseSession(
      accessToken: prefs.getString(_kAccess),
      refreshToken: prefs.getString(_kRefresh),
      expiresAtMs: prefs.getInt(_kExpires) ?? 0,
      email: prefs.getString(_kEmail),
    );
  }

  @override
  Future<void> save(SupabaseSession session) async {
    final prefs = await SharedPreferences.getInstance();
    final access = session.accessToken;
    final refresh = session.refreshToken;
    final email = session.email;

    if (access != null && access.isNotEmpty) {
      await prefs.setString(_kAccess, access);
    } else {
      await prefs.remove(_kAccess);
    }
    if (refresh != null && refresh.isNotEmpty) {
      await prefs.setString(_kRefresh, refresh);
    } else {
      await prefs.remove(_kRefresh);
    }
    await prefs.setInt(_kExpires, session.expiresAtMs);
    if (email != null && email.isNotEmpty) {
      await prefs.setString(_kEmail, email);
    } else {
      await prefs.remove(_kEmail);
    }
  }

  @override
  Future<void> clear() async => save(SupabaseSession.empty);
}

class InMemoryTokenStorage implements TokenStorage {
  SupabaseSession _session = SupabaseSession.empty;

  @override
  Future<SupabaseSession> load() async => _session;

  @override
  Future<void> save(SupabaseSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = SupabaseSession.empty;
}

/// Тонкий клиент Supabase: Auth, PostgREST и Storage — одним слоем.
///
/// Задачи слоя:
///   * жизненный цикл токенов (загрузка, сохранение, обновление, истечение);
///   * единая обработка ошибок (сеть, 4xx, 5xx) с понятными текстами;
///   * повторы для временных сбоев (сеть, 5xx, 429) с нарастающей паузой;
///   * валидация строк перед отправкой и после получения.
class SupabaseClient {
  SupabaseClient({
    required this.baseUrl,
    required this.anonKey,
    http.Client? httpClient,
    TokenStorage? storage,
    this.timeout = const Duration(seconds: 30),
    this.maxRetries = 2,
    this.logger,
  })  : _http = httpClient ?? http.Client(),
        _storage = storage ?? SharedPrefsTokenStorage(),
        _ownsHttpClient = httpClient == null;

  final String baseUrl;
  final String anonKey;
  final Duration timeout;

  /// Сколько раз повторять временно неудачный запрос (всего попыток = +1).
  final int maxRetries;

  final void Function(String message, {Object? error})? logger;

  final http.Client _http;
  final TokenStorage _storage;
  final bool _ownsHttpClient;

  SupabaseSession _session = SupabaseSession.empty;

  SupabaseSession get session => _session;
  bool get isSignedIn => _session.isSignedIn;
  String? get email => _session.email;

  void dispose() {
    if (_ownsHttpClient) _http.close();
  }

  // ---------------------------------------------------------------------------
  // Сессия и токены
  // ---------------------------------------------------------------------------

  Future<void> loadSession() async {
    _session = await _storage.load();
  }

  /// Обновляет access-токен, если он вот-вот истечёт.
  Future<void> ensureFreshToken() async {
    if (!_session.isSignedIn) return;
    if (!_session.isExpiringSoon) return;
    await _refreshSession();
  }

  Future<void> _refreshSession() async {
    final refresh = _session.refreshToken;
    if (refresh == null || refresh.isEmpty) return;

    final response = await _requestRaw(
      'POST',
      '/auth/v1/token?grant_type=refresh_token',
      body: <String, dynamic>{'refresh_token': refresh},
      authorized: false,
      retries: 1,
    );

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final body = _decode(response.body);
      await _saveSessionFromAuth(body, fallbackEmail: _session.email);
      return;
    }

    // Refresh-токен недействителен — сессия кончилась.
    if (response.statusCode == 400 || response.statusCode == 401) {
      await signOut();
    }
  }

  Future<void> _saveSessionFromAuth(
    Map<String, dynamic> body, {
    String? fallbackEmail,
  }) async {
    final access = body['access_token'];
    final refresh = body['refresh_token'];
    final expiresIn = body['expires_in'];
    final user = body['user'];

    final email = user is Map ? (user['email'] is String ? user['email'] as String : null) : null;

    _session = SupabaseSession(
      accessToken: access is String ? access : _session.accessToken,
      refreshToken: refresh is String ? refresh : _session.refreshToken,
      expiresAtMs: expiresIn is num
          ? DateTime.now().millisecondsSinceEpoch + expiresIn.toInt() * 1000
          : _session.expiresAtMs,
      email: email ?? fallbackEmail ?? _session.email,
    );
    await _storage.save(_session);
  }

  Future<void> signIn(String email, String password) async {
    final response = await _requestRaw(
      'POST',
      '/auth/v1/token?grant_type=password',
      body: <String, dynamic>{'email': email.trim(), 'password': password},
      authorized: false,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response, action: 'Не удалось войти');
    }

    await _saveSessionFromAuth(_decode(response.body), fallbackEmail: email.trim());
  }

  Future<void> signUp(String email, String password) async {
    final response = await _requestRaw(
      'POST',
      '/auth/v1/signup',
      body: <String, dynamic>{'email': email.trim(), 'password': password},
      authorized: false,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response, action: 'Не удалось создать аккаунт');
    }

    final body = _decode(response.body);
    if (body['access_token'] is! String) {
      throw const SupabaseException(
        'Аккаунт создан, но Supabase требует подтверждение почты. '
        'В Supabase откройте Authentication → Sign In / Up → Email '
        'и выключите «Confirm email», затем войдите.',
        kind: SupabaseErrorKind.unauthorized,
      );
    }

    await _saveSessionFromAuth(body, fallbackEmail: email.trim());
  }

  Future<void> signOut() async {
    _session = SupabaseSession.empty;
    await _storage.clear();
  }

  Future<void> changePassword(String newPassword) async {
    if (!_session.isSignedIn) {
      throw const SupabaseException(
        'Сначала войдите в аккаунт семьи',
        kind: SupabaseErrorKind.unauthorized,
      );
    }

    final response = await _request(
      'PUT',
      '/auth/v1/user',
      body: <String, dynamic>{'password': newPassword},
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response, action: 'Не удалось сменить пароль');
    }
  }

  Future<void> requestPasswordReset(String email) async {
    final response = await _requestRaw(
      'POST',
      '/auth/v1/recover',
      body: <String, dynamic>{'email': email},
      authorized: false,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response, action: 'Письмо не отправлено');
    }
  }

  // ---------------------------------------------------------------------------
  // PostgREST: выборка и запись
  // ---------------------------------------------------------------------------

  /// Читает строки и проверяет, что пришёл именно список объектов.
  /// Вызов серверной функции (PostgREST RPC).
  ///
  /// Используется для семей: `create_family`, `join_family`, `my_family`.
  /// Возвращает распакованный JSON (`List` или `Map`).
  Future<dynamic> rpc(
    String function, [
    Map<String, dynamic> params = const <String, dynamic>{},
  ]) async {
    final response = await _request(
      'POST',
      '/rest/v1/rpc/$function',
      body: params,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response, action: 'Не удалось выполнить $function');
    }

    if (response.body.trim().isEmpty) return null;

    try {
      return jsonDecode(response.body);
    } catch (e) {
      throw SupabaseException(
        'Сервер вернул не JSON в ответ на $function',
        kind: SupabaseErrorKind.invalidData,
        details: e.toString(),
      );
    }
  }

  Future<List<Map<String, dynamic>>> selectRows(
    String path, {
    Map<String, String>? query,
  }) async {
    final response = await _request('GET', path, query: query);

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response, action: 'Не удалось получить данные');
    }

    if (response.body.trim().isEmpty) return <Map<String, dynamic>>[];

    final dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (e) {
      throw SupabaseException(
        'Сервер вернул не JSON — возможно, изменился адрес или таблица',
        kind: SupabaseErrorKind.invalidData,
        details: e.toString(),
      );
    }

    if (decoded is! List) {
      throw const SupabaseException(
        'Сервер вернул неожиданный формат данных',
        kind: SupabaseErrorKind.invalidData,
      );
    }

    final rows = <Map<String, dynamic>>[];
    for (final item in decoded) {
      if (item is Map<String, dynamic>) {
        rows.add(item);
      } else if (item is Map) {
        rows.add(Map<String, dynamic>.from(item));
      } else {
        logger?.call('Пропущена строка некорректного типа: ${item.runtimeType}');
      }
    }
    return rows;
  }

  /// Вставляет/обновляет строки (merge-duplicates по sync_id).
  Future<void> upsertRows(String path, List<Map<String, dynamic>> rows) async {
    if (rows.isEmpty) return;

    validateOutgoingRows(rows);

    final response = await _request(
      'POST',
      path,
      body: rows,
      query: const <String, String>{'on_conflict': 'sync_id'},
      extraHeaders: const <String, String>{
        'Prefer': 'resolution=merge-duplicates,return=minimal',
      },
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFrom(response, action: 'Не удалось отправить данные');
    }
  }

  /// Загружает файл в публичный bucket и возвращает публичную ссылку.
  Future<String?> uploadObject({
    required String bucket,
    required String objectPath,
    required List<int> bytes,
    required String contentType,
  }) async {
    final path = '/storage/v1/object/$bucket/$objectPath';
    final response = await _requestRaw(
      'POST',
      path,
      bodyBytes: bytes,
      contentType: contentType,
      extraHeaders: const <String, String>{'x-upsert': 'true'},
      authorized: true,
    );

    if (response.statusCode != 200 && response.statusCode != 201) {
      // Раньше здесь был молчаливый null, из-за чего экран чата показывал
      // «нужен bucket» при любой причине, включая 401 и 403.
      throw _errorFrom(response, action: 'Загрузка файла в облако');
    }
    return '$baseUrl/storage/v1/object/public/$bucket/$objectPath';
  }

  // ---------------------------------------------------------------------------
  // Валидация
  // ---------------------------------------------------------------------------

  /// Проверяет строки перед отправкой: без этого в облако могло уйти
  /// что угодно (например, строка без sync_id ломала весь пакет).
  static void validateOutgoingRows(List<Map<String, dynamic>> rows) {
    for (var index = 0; index < rows.length; index++) {
      final row = rows[index];
      final syncId = row['sync_id'];
      final table = row['table_name'];
      final payload = row['payload'];

      if (syncId is! String || syncId.isEmpty) {
        throw SupabaseException(
          'Строка $index без sync_id — отправка остановлена',
          kind: SupabaseErrorKind.invalidData,
        );
      }
      if (table is! String || table.isEmpty) {
        throw SupabaseException(
          'Строка $index без table_name — отправка остановлена',
          kind: SupabaseErrorKind.invalidData,
        );
      }
      if (payload is! Map) {
        throw SupabaseException(
          'Строка $index без payload — отправка остановлена',
          kind: SupabaseErrorKind.invalidData,
        );
      }
    }
  }

  // ---------------------------------------------------------------------------
  // HTTP-ядро: авторизация, повторы, ошибки
  // ---------------------------------------------------------------------------

  Future<http.Response> _request(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    Map<String, String>? extraHeaders,
  }) async {
    await ensureFreshToken();

    var response = await _requestRaw(
      method,
      path,
      body: body,
      query: query,
      extraHeaders: extraHeaders,
      authorized: true,
    );

    // 401 — токен мог протухнуть между запросами: обновляем и повторяем.
    if (response.statusCode == 401 && _session.canRefresh) {
      await _refreshSession();
      if (_session.isSignedIn) {
        response = await _requestRaw(
          method,
          path,
          body: body,
          query: query,
          extraHeaders: extraHeaders,
          authorized: true,
        );
      }
    }

    return response;
  }

  Future<http.Response> _requestRaw(
    String method,
    String path, {
    Object? body,
    List<int>? bodyBytes,
    String? contentType,
    Map<String, String>? query,
    Map<String, String>? extraHeaders,
    bool authorized = true,
    int? retries,
  }) async {
    final uri = Uri.parse('$baseUrl$path').replace(queryParameters: query);
    final attempts = (retries ?? maxRetries) + 1;
    Object? lastError;

    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        final headers = <String, String>{
          'apikey': anonKey,
          'Accept': 'application/json',
          if (authorized) 'Authorization': 'Bearer ${_session.accessToken ?? ''}',
          if (bodyBytes != null) 'Content-Type': contentType ?? 'application/octet-stream',
          if (body != null) 'Content-Type': 'application/json',
          ...?extraHeaders,
        };

        final http.Response response = await _send(
          method,
          uri,
          headers,
          body == null ? bodyBytes : jsonEncode(body),
        ).timeout(timeout);

        // Временные ошибки сервера повторяем, остальное отдаём наверх.
        final status = response.statusCode;
        final temporary = status == 429 || status >= 500;
        if (temporary && attempt < attempts) {
          logger?.call('HTTP $status на $path — повтор $attempt из ${attempts - 1}');
          await _backoff(attempt);
          continue;
        }
        return response;
      } on TimeoutException catch (e) {
        lastError = e;
        if (attempt < attempts) {
          await _backoff(attempt);
          continue;
        }
        throw SupabaseException(
          'Сервер не ответил за ${timeout.inSeconds} секунд',
          kind: SupabaseErrorKind.timeout,
          details: e.toString(),
        );
      } on SocketException catch (e) {
        lastError = e;
        if (attempt < attempts) {
          await _backoff(attempt);
          continue;
        }
        throw SupabaseException(
          'Нет связи с сервером ($baseUrl). Проверьте интернет и адрес.',
          kind: SupabaseErrorKind.network,
          details: e.message,
        );
      } catch (e) {
        lastError = e;
        if (attempt < attempts) {
          await _backoff(attempt);
          continue;
        }
        throw SupabaseException(
          'Ошибка сети: $e',
          kind: SupabaseErrorKind.network,
          details: e.toString(),
        );
      }
    }

    throw SupabaseException(
      'Запрос не выполнен: ${lastError ?? 'неизвестная ошибка'}',
      kind: SupabaseErrorKind.network,
    );
  }

  Future<http.Response> _send(
    String method,
    Uri uri,
    Map<String, String> headers,
    Object? body,
  ) {
    switch (method) {
      case 'GET':
        return _http.get(uri, headers: headers);
      case 'POST':
        return _http.post(uri, headers: headers, body: body);
      case 'PUT':
        return _http.put(uri, headers: headers, body: body);
      case 'DELETE':
        return _http.delete(uri, headers: headers);
      default:
        throw SupabaseException(
          'Неподдерживаемый метод $method',
          kind: SupabaseErrorKind.badRequest,
        );
    }
  }

  Future<void> _backoff(int attempt) async {
    final delay = Duration(milliseconds: 250 * (1 << (attempt - 1)));
    await Future<void>.delayed(delay);
  }

  SupabaseException _errorFrom(http.Response response, {required String action}) {
    final status = response.statusCode;
    final body = _decode(response.body);
    final serverMessage = body['msg'] ?? body['message'] ?? body['error_description'] ?? body['error'];
    final text = serverMessage is String && serverMessage.isNotEmpty
        ? '$action: $serverMessage'
        : '$action (HTTP $status)';

    final kind = switch (status) {
      400 || 422 => SupabaseErrorKind.badRequest,
      401 => SupabaseErrorKind.unauthorized,
      403 => SupabaseErrorKind.forbidden,
      404 => SupabaseErrorKind.notFound,
      409 => SupabaseErrorKind.conflict,
      429 => SupabaseErrorKind.rateLimited,
      >= 500 => SupabaseErrorKind.server,
      _ => SupabaseErrorKind.badRequest,
    };

    logger?.call(text, error: response.body);
    return SupabaseException(text, kind: kind, statusCode: status);
  }

  Map<String, dynamic> _decode(String body) {
    if (body.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // не JSON — вернём пустую карту, текст ошибки всё равно покажем
    }
    return <String, dynamic>{};
  }
}
