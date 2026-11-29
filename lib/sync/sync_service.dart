import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import '../utils/build_info.dart';
import 'supabase_config.dart';

/// РћС€РёР±РєР° СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё СЃ С‡РµР»РѕРІРµРєРѕС‡РёС‚Р°РµРјС‹Рј С‚РµРєСЃС‚РѕРј.
class SyncException implements Exception {
  const SyncException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Р РµР·СѓР»СЊС‚Р°С‚ РѕРґРЅРѕРіРѕ С†РёРєР»Р° СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё.
class SyncResult {
  SyncResult({
    this.pulled = 0,
    this.pushed = 0,
    this.errors = const <String>[],
  });

  final int pulled;
  final int pushed;
  final List<String> errors;

  bool get hasErrors => errors.isNotEmpty;
  bool get hadChanges => pulled > 0 || pushed > 0;
}

/// РЎРёРЅС…СЂРѕРЅРёР·Р°С†РёСЏ Р»РѕРєР°Р»СЊРЅРѕР№ SQLite-Р±Р°Р·С‹ СЃ Supabase.
///
/// РЎРѕР·РЅР°С‚РµР»СЊРЅРѕ РќР• РёСЃРїРѕР»СЊР·СѓРµС‚СЃСЏ `supabase_flutter`: РѕРЅ С‚СЏРЅРµС‚ РЅР°С‚РёРІРЅС‹Рµ РїР»Р°РіРёРЅС‹
/// (app_links), РєРѕС‚РѕСЂС‹Рµ Р»РѕРјР°СЋС‚ СЃР±РѕСЂРєСѓ РЅР° Flutter 3.24 / AGP 8.3.
/// Р—РґРµСЃСЊ РІСЃС‘ СЃРґРµР»Р°РЅРѕ РЅР° С‡РёСЃС‚РѕРј HTTP вЂ” Р±РµР· РµРґРёРЅРѕРіРѕ РЅР°С‚РёРІРЅРѕРіРѕ РїР»Р°РіРёРЅР°:
///   * РІС…РѕРґ/СЂРµРіРёСЃС‚СЂР°С†РёСЏ вЂ” Supabase Auth (`/auth/v1/token`, `/auth/v1/signup`);
///   * РґР°РЅРЅС‹Рµ          вЂ” PostgREST (`/rest/v1/family_data`).
///
/// РџСЂРёРЅС†РёРї СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё: Р»РѕРєР°Р»СЊРЅР°СЏ Р±Р°Р·Р° РіР»Р°РІРЅР°СЏ, РїСЂРёР»РѕР¶РµРЅРёРµ СЂР°Р±РѕС‚Р°РµС‚ РѕС„Р»Р°Р№РЅ.
/// РЈ РєР°Р¶РґРѕР№ СЃС‚СЂРѕРєРё РµСЃС‚СЊ `sync_id` (UUID) Рё `updated_at` (РјСЃ epoch), РєРѕС‚РѕСЂС‹Рµ
/// РїСЂРѕСЃС‚Р°РІР»СЏСЋС‚ SQLite-С‚СЂРёРіРіРµСЂС‹; СѓРґР°Р»РµРЅРёСЏ С„РёРєСЃРёСЂСѓСЋС‚СЃСЏ РІ `sync_tombstones`.
/// РљРѕРЅС„Р»РёРєС‚С‹ СЂРµС€Р°СЋС‚СЃСЏ РїРѕ РїСЂРёРЅС†РёРїСѓ В«РїРѕР±РµР¶РґР°РµС‚ Р±РѕР»РµРµ РїРѕР·РґРЅСЏСЏ РїСЂР°РІРєР°В».
class SyncService {
  static const String _remoteTable = 'family_data';
  static const Duration _timeout = Duration(seconds: 30);

  // РљР»СЋС‡Рё РґР»СЏ С…СЂР°РЅРµРЅРёСЏ СЃРµСЃСЃРёРё РјРµР¶РґСѓ Р·Р°РїСѓСЃРєР°РјРё.
  static const String _kAccess = 'sb_access_token';
  static const String _kRefresh = 'sb_refresh_token';
  static const String _kExpires = 'sb_expires_at';
  static const String _kEmail = 'sb_email';

  static String? _accessToken;
  static String? _refreshToken;
  static int _expiresAtMs = 0;
  static String? _email;

  /// РљР°РєРёРµ РїРѕР»СЏ РєР°Р¶РґРѕР№ С‚Р°Р±Р»РёС†С‹ РїРѕРїР°РґР°СЋС‚ РІ РѕР±Р»Р°РєРѕ.
  /// РџРѕСЂСЏРґРѕРє С‚Р°Р±Р»РёС† РІ [DatabaseHelper.syncTables] РІР°Р¶РµРЅ: СЃРЅР°С‡Р°Р»Р° С‚Рµ,
  /// РЅР° РєРѕС‚РѕСЂС‹Рµ СЃСЃС‹Р»Р°СЋС‚СЃСЏ РґСЂСѓРіРёРµ (birthdays в†’ family_members в†’ relations).
  static const Map<String, List<String>> _payloadColumns = <String, List<String>>{
    'tasks': <String>[
      'title',
      'category',
      'periodicity',
      'isCompleted',
      'due_date',
      'due_time',
      'reading_value',
      'room_id',
    ],
    'purchases': <String>[
      'title',
      'category',
      'periodicity',
      'isCompleted',
      'note',
      'room_id',
    ],
    'rooms': <String>['name'],
    'messages': <String>[
      'author_name',
      'author_sync_id',
      'text',
      'created_at',
      'kind',
      'photo_url',
    ],
    'birthdays': <String>[
      'name',
      'date',
      'category',
      'remind_days',
      'photo_path',
      'death_date',
    ],
    'gifts': <String>[
      'title',
      'forWhom',
      'category',
      'isBought',
      'note',
      'photo_path',
      'reserved_by',
    ],
    'categories': <String>['name'],
    'notes': <String>[
      'title',
      'content',
      'date',
      'color',
      'category',
      'photo_path',
      'room_id',
      'shared',
    ],
    'family_members': <String>['name', 'relation', 'photo_path'],
    'relations': <String>['type'],
    'meter_readings': <String>['reading_value', 'date'],
  };

  /// РџСЂРѕРІРµСЂСЏРµС‚, РѕС‚РЅРѕСЃРёС‚СЃСЏ Р»Рё Р·Р°РїРёСЃСЊ Рє С‚РµРєСѓС‰РµР№ РєРѕРјРЅР°С‚Рµ СѓСЃС‚СЂРѕР№СЃС‚РІР°.
  /// РћР±С‰РёРµ РґР°РЅРЅС‹Рµ (РґСЂРµРІРѕ, Р”Р , РІРёС€Р»РёСЃС‚, РєР°С‚РµРіРѕСЂРёРё, С‡Р°С‚) РїСЂРѕС…РѕРґСЏС‚ РІСЃРµРіРґР°.
  static Future<bool> _belongsToMyRoom(
    String table,
    Map<String, dynamic> payload,
  ) async {
    final isScoped = DatabaseHelper.roomScopedTables.contains(table);
    if (!isScoped && table != 'notes') return true;

    final myRoom = await AppSettings.myRoomSyncId();
    // РљРѕРјРЅР°С‚Р° РµС‰С‘ РЅРµ РІС‹Р±СЂР°РЅР° вЂ” РїРѕРєР°Р·С‹РІР°РµРј РІСЃС‘, С‡С‚РѕР±С‹ РЅРµ РїРѕС‚РµСЂСЏС‚СЊ РґР°РЅРЅС‹Рµ.
    if (myRoom == null || myRoom.isEmpty) return true;

    if (table == 'notes') {
      final shared = payload['shared'] == 1 || payload['shared'] == true;
      if (shared) return true;
    }

    final roomId = payload['room_id'];
    return roomId == myRoom;
  }

  // ---------------------------------------------------------------------------
  // РРЅРёС†РёР°Р»РёР·Р°С†РёСЏ Рё СЃРѕСЃС‚РѕСЏРЅРёРµ СЃРµСЃСЃРёРё
  // ---------------------------------------------------------------------------

  /// Р—Р°РіСЂСѓР¶Р°РµС‚ СЃРѕС…СЂР°РЅС‘РЅРЅСѓСЋ СЃРµСЃСЃРёСЋ. Р’С‹Р·С‹РІР°РµС‚СЃСЏ РѕРґРёРЅ СЂР°Р· РІ main().
  static const String _kUrlOverride = 'sb_url_override';
  static const String _kKeyOverride = 'sb_key_override';

  static String? _urlOverride;
  static String? _keyOverride;

  static Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();

    _urlOverride = prefs.getString(_kUrlOverride);
    _keyOverride = prefs.getString(_kKeyOverride);
    _accessToken = prefs.getString(_kAccess);
    _refreshToken = prefs.getString(_kRefresh);
    _expiresAtMs = prefs.getInt(_kExpires) ?? 0;
    _email = prefs.getString(_kEmail);

    SupabaseConfig.ready = isConfigured;
  }

  /// РђРґСЂРµСЃ СЃРµСЂРІРµСЂР°: СЂСѓС‡РЅР°СЏ РЅР°СЃС‚СЂРѕР№РєР° СЃ С‚РµР»РµС„РѕРЅР° РІР°Р¶РЅРµРµ Р·РЅР°С‡РµРЅРёСЏ РёР· СЃР±РѕСЂРєРё.
  ///
  /// РџСЂРёРІРѕРґРёРј Рє В«Р±Р°Р·РµВ»: СѓР±РёСЂР°РµРј РїСЂРѕР±РµР»С‹, С…РІРѕСЃС‚РѕРІС‹Рµ В«/В» Рё РїСѓС‚СЊ `/rest/v1`,
  /// РєРѕС‚РѕСЂС‹Р№ С‡Р°СЃС‚Рѕ РєРѕРїРёСЂСѓСЋС‚ РёР· Supabase (С‚Р°Рј РѕРЅ РЅР°Р·С‹РІР°РµС‚СЃСЏ API URL).
  /// РРЅР°С‡Рµ Р·Р°РїСЂРѕСЃС‹ СѓС…РѕРґРёР»Рё Р±С‹ РЅР° `/rest/v1/auth/v1/signup` Рё РїРѕР»СѓС‡Р°Р»Рё 404.
  static String get effectiveUrl {
    var value = (_urlOverride ?? SupabaseConfig.url).trim();

    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    if (value.endsWith('/rest/v1')) {
      value = value.substring(0, value.length - '/rest/v1'.length);
    }
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  /// Anon/publishable-РєР»СЋС‡: С‚РѕР¶Рµ РјРѕР¶РЅРѕ РїРµСЂРµРѕРїСЂРµРґРµР»РёС‚СЊ РЅР° СѓСЃС‚СЂРѕР№СЃС‚РІРµ.
  static String get effectiveAnonKey =>
      (_keyOverride ?? SupabaseConfig.anonKey).trim();

  /// РџСЂРѕРІРµСЂСЏРµС‚ Р°РґСЂРµСЃ РЅР° В«РЅРµРІРёРґРёРјС‹РµВ» РїСЂРѕР±Р»РµРјС‹, РёР·-Р·Р° РєРѕС‚РѕСЂС‹С… DNS РЅРµ РЅР°С…РѕРґРёС‚
  /// СЃРµСЂРІРµСЂ: РєРёСЂРёР»Р»РёС‡РµСЃРєРёРµ Р±СѓРєРІС‹ РІРјРµСЃС‚Рѕ Р»Р°С‚РёРЅСЃРєРёС… (СЃ/С…/Р°/Рµ/Рѕ РІС‹РіР»СЏРґСЏС‚ С‚Р°Рє Р¶Рµ),
  /// РїСЂРѕР±РµР»С‹, РѕС‚СЃСѓС‚СЃС‚РІРёРµ https://.
  ///
  /// Р’РѕР·РІСЂР°С‰Р°РµС‚ С‚РµРєСЃС‚ РїСЂРѕР±Р»РµРјС‹ РёР»Рё null, РµСЃР»Рё Р°РґСЂРµСЃ РІС‹РіР»СЏРґРёС‚ РєРѕСЂСЂРµРєС‚РЅРѕ.
  static String? validateUrl() {
    final url = effectiveUrl;
    if (url.isEmpty) return 'РђРґСЂРµСЃ СЃРµСЂРІРµСЂР° РЅРµ Р·Р°РґР°РЅ.';

    for (var index = 0; index < url.length; index++) {
      final code = url.codeUnitAt(index);
      if (code > 127) {
        final char = url.substring(index, index + 1);
        return 'Р’ Р°РґСЂРµСЃРµ РЅРµР»Р°С‚РёРЅСЃРєРёР№ СЃРёРјРІРѕР» РЅР° РїРѕР·РёС†РёРё ${index + 1}: '
            'В«$charВ» (РєРѕРґ $code). Р§Р°СЃС‚Рѕ СЌС‚Рѕ РєРёСЂРёР»Р»РёС†Р°, РїРѕС…РѕР¶Р°СЏ РЅР° Р»Р°С‚РёРЅРёС†Сѓ. '
            'РЎРєРѕРїРёСЂСѓР№С‚Рµ Р°РґСЂРµСЃ РІ Supabase РєРЅРѕРїРєРѕР№ Copy Рё РІСЃС‚Р°РІСЊС‚Рµ вЂ” '
            'СЂСѓРєР°РјРё РЅРµ РЅР°Р±РёСЂР°Р№С‚Рµ.';
      }
    }
    if (url.contains(' ')) {
      return 'Р’ Р°РґСЂРµСЃРµ РµСЃС‚СЊ РїСЂРѕР±РµР» вЂ” СѓР±РµСЂРёС‚Рµ РµРіРѕ.';
    }
    if (!url.startsWith('https://')) {
      return 'РђРґСЂРµСЃ РґРѕР»Р¶РµРЅ РЅР°С‡РёРЅР°С‚СЊСЃСЏ СЃ https://';
    }
    if (!url.contains('.')) {
      return 'РђРґСЂРµСЃ РІС‹РіР»СЏРґРёС‚ РЅРµРїРѕР»РЅС‹Рј: РЅРµС‚ РґРѕРјРµРЅР°.';
    }
    return null;
  }

  static void _ensureUrlValid() {
    final problem = validateUrl();
    if (problem != null) throw SyncException(problem);
  }

  /// РљРѕСЂРѕС‚РєРёР№ РѕС‚РїРµС‡Р°С‚РѕРє Р°РґСЂРµСЃР° (SHA-256): РїРѕР·РІРѕР»СЏРµС‚ СЃРІРµСЂРёС‚СЊ СЃС‚СЂРѕРєСѓ СЃ СЌС‚Р°Р»РѕРЅРѕРј
  /// Р±РµР· С‡С‚РµРЅРёСЏ РіР»Р°Р·Р°РјРё вЂ” РІ С‚РѕРј С‡РёСЃР»Рµ РµСЃР»Рё Р±СѓРєРІС‹-РґРІРѕР№РЅРёРєРё РЅРµСЂР°Р·Р»РёС‡РёРјС‹.
  static String urlFingerprint() {
    final digest = sha256.convert(utf8.encode(effectiveUrl));
    return digest.toString().substring(0, 16);
  }

  /// Р”РёР°РіРЅРѕСЃС‚РёРєР° СЃРІСЏР·Рё: СЂРµР°Р»СЊРЅС‹Р№ Р·Р°РїСЂРѕСЃ Рє СЃРµСЂРІРµСЂСѓ Рё РїРѕР»РЅС‹Р№ С‚РµРєСЃС‚ РѕС€РёР±РєРё.
  /// Р РµР·СѓР»СЊС‚Р°С‚ РІС‹РІРѕРґРёС‚СЃСЏ РІ РїСЂРёР»РѕР¶РµРЅРёРё Рё РїРµСЂРµСЃС‹Р»Р°РµС‚СЃСЏ СЂР°Р·СЂР°Р±РѕС‚С‡РёРєСѓ РєР°Рє РµСЃС‚СЊ.
  static Future<String> ping() async {
    final lines = <String>[
      'РЎР±РѕСЂРєР°: ${BuildInfo.tag}',
      'РђРґСЂРµСЃ: $effectiveUrl',
      'Р”Р»РёРЅР° Р°РґСЂРµСЃР°: ${effectiveUrl.length}',
      'РћС‚РїРµС‡Р°С‚РѕРє Р°РґСЂРµСЃР°: ${urlFingerprint()}',
    ];

    final problem = validateUrl();
    if (problem != null) {
      lines.add('РџСЂРѕР±Р»РµРјР° Р°РґСЂРµСЃР°: $problem');
      return lines.join('\n');
    }

    try {
      final response = await http
          .get(Uri.parse('$effectiveUrl/rest/v1/'), headers: _baseHeaders())
          .timeout(const Duration(seconds: 15));
      lines.add('РЎРІСЏР·СЊ РµСЃС‚СЊ. HTTP ${response.statusCode}');
      final body = response.body;
      lines.add(body.length > 240 ? '${body.substring(0, 240)}вЂ¦' : body);
    } catch (e) {
      lines.add('РСЃРєР»СЋС‡РµРЅРёРµ: ${e.runtimeType}');
      lines.add(e.toString());
    }

    return lines.join('\n');
  }

  /// РЇРІРЅРѕ Р·Р°РґР°С‚СЊ Р°РґСЂРµСЃ Рё РєР»СЋС‡ РЅР° СѓСЃС‚СЂРѕР№СЃС‚РІРµ вЂ” Р±РµР· РїРµСЂРµСЃР±РѕСЂРєРё APK.
  /// РџСѓСЃС‚Р°СЏ СЃС‚СЂРѕРєР° СЃР±СЂР°СЃС‹РІР°РµС‚ РїРµСЂРµРѕРїСЂРµРґРµР»РµРЅРёРµ.
  static Future<void> saveConnection({
    required String url,
    required String anonKey,
  }) async {
    final prefs = await SharedPreferences.getInstance();

    var cleanUrl = url.trim();
    while (cleanUrl.endsWith('/')) {
      cleanUrl = cleanUrl.substring(0, cleanUrl.length - 1);
    }
    final cleanKey = anonKey.trim();

    if (cleanUrl.isEmpty) {
      await prefs.remove(_kUrlOverride);
    } else {
      await prefs.setString(_kUrlOverride, cleanUrl);
    }

    if (cleanKey.isEmpty) {
      await prefs.remove(_kKeyOverride);
    } else {
      await prefs.setString(_kKeyOverride, cleanKey);
    }

    _urlOverride = cleanUrl.isEmpty ? null : cleanUrl;
    _keyOverride = cleanKey.isEmpty ? null : cleanKey;
    SupabaseConfig.ready = isConfigured;
  }

  static bool get isConfigured =>
      effectiveUrl.isNotEmpty && effectiveAnonKey.isNotEmpty;

  static bool get isSignedIn => isConfigured && (_accessToken ?? '').isNotEmpty;

  static String? get currentEmail => _email;

  static Future<void> _persistSession() async {
    final prefs = await SharedPreferences.getInstance();
    if (_accessToken != null) {
      await prefs.setString(_kAccess, _accessToken!);
    } else {
      await prefs.remove(_kAccess);
    }
    if (_refreshToken != null) {
      await prefs.setString(_kRefresh, _refreshToken!);
    } else {
      await prefs.remove(_kRefresh);
    }
    await prefs.setInt(_kExpires, _expiresAtMs);
    if (_email != null) {
      await prefs.setString(_kEmail, _email!);
    }
  }

  // ---------------------------------------------------------------------------
  // РђРєРєР°СѓРЅС‚ СЃРµРјСЊРё (РѕРґРёРЅ РѕР±С‰РёР№ Р»РѕРіРёРЅ РЅР° РІСЃСЋ СЃРµРјСЊСЋ)
  // ---------------------------------------------------------------------------

  static Future<void> signIn(String email, String password) async {
    if (!isConfigured) {
      throw const SyncException('РЎРёРЅС…СЂРѕРЅРёР·Р°С†РёСЏ РЅРµ РЅР°СЃС‚СЂРѕРµРЅР° РЅР° СЌС‚РѕР№ СЃР±РѕСЂРєРµ.');
    }
    final uri = Uri.parse('${effectiveUrl}/auth/v1/token?grant_type=password');
    _ensureUrlValid();
    final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: _baseHeaders(),
            body: jsonEncode({'email': email.trim(), 'password': password}),
          )
          .timeout(_timeout);
    } catch (e) {
      throw SyncException(_networkErrorText(e));
    }

    _applyAuthResponse(response, fallbackEmail: email.trim());
    await _persistSession();
  }

  static Future<void> signUp(String email, String password) async {
    if (!isConfigured) {
      throw const SyncException('РЎРёРЅС…СЂРѕРЅРёР·Р°С†РёСЏ РЅРµ РЅР°СЃС‚СЂРѕРµРЅР° РЅР° СЌС‚РѕР№ СЃР±РѕСЂРєРµ.');
    }
    final uri = Uri.parse('${effectiveUrl}/auth/v1/signup');
    _ensureUrlValid();
    final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: _baseHeaders(),
            body: jsonEncode({'email': email.trim(), 'password': password}),
          )
          .timeout(_timeout);
    } catch (e) {
      throw SyncException(_networkErrorText(e));
    }

    _applyAuthResponse(
      response,
      fallbackEmail: email.trim(),
      missingTokenHint: 'РђРєРєР°СѓРЅС‚ СЃРѕР·РґР°РЅ, РЅРѕ Supabase С‚СЂРµР±СѓРµС‚ РїРѕРґС‚РІРµСЂР¶РґРµРЅРёРµ '
          'РїРѕС‡С‚С‹. Р’ Supabase РѕС‚РєСЂРѕР№С‚Рµ Authentication в†’ Sign In / Up в†’ Email '
          'Рё РІС‹РєР»СЋС‡РёС‚Рµ В«Confirm emailВ», Р·Р°С‚РµРј РІРѕР№РґРёС‚Рµ.',
    );
    await _persistSession();
  }

  static Future<void> signOut() async {
    _accessToken = null;
    _refreshToken = null;
    _expiresAtMs = 0;
    _email = null;
    await _persistSession();
  }

  /// РњРµРЅСЏРµС‚ РїР°СЂРѕР»СЊ РІРѕС€РµРґС€РµРіРѕ РїРѕР»СЊР·РѕРІР°С‚РµР»СЏ (Supabase Auth).
  static Future<void> changePassword(String newPassword) async {
    if (!isConfigured) {
      throw const SyncException('РЎРёРЅС…СЂРѕРЅРёР·Р°С†РёСЏ РЅРµ РЅР°СЃС‚СЂРѕРµРЅР°');
    }
    if ((_accessToken ?? '').isEmpty) {
      throw const SyncException('РЎРЅР°С‡Р°Р»Р° РІРѕР№РґРёС‚Рµ РІ Р°РєРєР°СѓРЅС‚ СЃРµРјСЊРё');
    }

    final response = await http
        .put(
          Uri.parse('${effectiveUrl}/auth/v1/user'),
          headers: _authHeaders(),
          body: jsonEncode(<String, dynamic>{'password': newPassword}),
        )
        .timeout(const Duration(seconds: 25));

    if (response.statusCode >= 200 && response.statusCode < 300) return;

    final body = _decodeMap(response.body);
    final message = body['msg'] ?? body['error_description'] ?? body['message'];
    throw SyncException(
      message is String && message.isNotEmpty
          ? 'РќРµ СѓРґР°Р»РѕСЃСЊ СЃРјРµРЅРёС‚СЊ РїР°СЂРѕР»СЊ: $message'
          : 'РќРµ СѓРґР°Р»РѕСЃСЊ СЃРјРµРЅРёС‚СЊ РїР°СЂРѕР»СЊ (РєРѕРґ ${response.statusCode})',
    );
  }

  /// РџСЂРѕСЃРёС‚ Supabase РѕС‚РїСЂР°РІРёС‚СЊ РїРёСЃСЊРјРѕ РґР»СЏ РІРѕСЃСЃС‚Р°РЅРѕРІР»РµРЅРёСЏ РїР°СЂРѕР»СЏ.
  static Future<void> requestPasswordReset(String email) async {
    if (!isConfigured) {
      throw const SyncException('РЎРёРЅС…СЂРѕРЅРёР·Р°С†РёСЏ РЅРµ РЅР°СЃС‚СЂРѕРµРЅР°');
    }

    final response = await http
        .post(
          Uri.parse('${effectiveUrl}/auth/v1/recover'),
          headers: _baseHeaders(),
          body: jsonEncode(<String, dynamic>{'email': email}),
        )
        .timeout(const Duration(seconds: 25));

    if (response.statusCode >= 200 && response.statusCode < 300) return;

    final body = _decodeMap(response.body);
    final message = body['msg'] ?? body['error_description'] ?? body['message'];
    throw SyncException(
      message is String && message.isNotEmpty
          ? 'РџРёСЃСЊРјРѕ РЅРµ РѕС‚РїСЂР°РІР»РµРЅРѕ: $message'
          : 'РџРёСЃСЊРјРѕ РЅРµ РѕС‚РїСЂР°РІР»РµРЅРѕ (РєРѕРґ ${response.statusCode})',
    );
  }

  static Map<String, String> _baseHeaders() {
    return <String, String>{
      'apikey': effectiveAnonKey,
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
  }

  static Map<String, String> _authHeaders() {
    return <String, String>{
      'apikey': effectiveAnonKey,
      'Authorization': 'Bearer ${_accessToken ?? ''}',
      'Content-Type': 'application/json',
      'Accept': 'application/json',
    };
  }

  /// Р—Р°РіСЂСѓР¶Р°РµС‚ С„Р°Р№Р» (С„РѕС‚Рѕ, РіРёС„РєСѓ) РІ РїСѓР±Р»РёС‡РЅС‹Р№ bucket В«chatВ» Supabase
  /// Storage Рё РІРѕР·РІСЂР°С‰Р°РµС‚ СЃСЃС‹Р»РєСѓ РІРёРґР° .../object/public/chat/xxx.jpg.
  ///
  /// Р’РѕР·РІСЂР°С‰Р°РµС‚ null, РµСЃР»Рё РЅРµ РЅР°СЃС‚СЂРѕРµРЅРѕ РѕР±Р»Р°РєРѕ РёР»Рё bucket РµС‰С‘ РЅРµ СЃРѕР·РґР°РЅ вЂ”
  /// С‚РѕРіРґР° СЃРѕРѕР±С‰РµРЅРёРµ РѕСЃС‚Р°РЅРµС‚СЃСЏ СЃ Р»РѕРєР°Р»СЊРЅРѕР№ РєРѕРїРёРµР№ РєР°СЂС‚РёРЅРєРё.
  static Future<String?> uploadChatFile(
    File file, {
    String? contentType,
  }) async {
    if (!isConfigured || (_accessToken ?? '').isEmpty) return null;

    final base = effectiveUrl;
    final extension = p.extension(file.path);
    final name = 'chat/${DateTime.now().millisecondsSinceEpoch}-'
        '${file.path.hashCode.abs()}$extension';

    try {
      final bytes = await file.readAsBytes();
      final response = await http
          .post(
            Uri.parse('$base/storage/v1/object/$name'),
            headers: <String, String>{
              'apikey': effectiveAnonKey,
              'Authorization': 'Bearer ${_accessToken ?? ''}',
              'Content-Type': contentType ?? _contentTypeFor(extension),
              'x-upsert': 'true',
            },
            body: bytes,
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode != 200 && response.statusCode != 201) {
        return null;
      }
      return '$base/storage/v1/object/public/$name';
    } catch (_) {
      return null;
    }
  }

  static String _contentTypeFor(String extension) {
    switch (extension.toLowerCase()) {
      case '.png':
        return 'image/png';
      case '.gif':
        return 'image/gif';
      case '.webp':
        return 'image/webp';
      default:
        return 'image/jpeg';
    }
  }

  static void _applyAuthResponse(
    http.Response response, {
    required String fallbackEmail,
    String? missingTokenHint,
  }) {
    final body = _decodeMap(response.body);

    if (response.statusCode >= 200 && response.statusCode < 300) {
      final token = body['access_token'];
      if (token is! String || token.isEmpty) {
        throw SyncException(
          missingTokenHint ??
              'Supabase РЅРµ РІРµСЂРЅСѓР» С‚РѕРєРµРЅ РґРѕСЃС‚СѓРїР°. Р’РєР»СЋС‡РµРЅРѕ РїРѕРґС‚РІРµСЂР¶РґРµРЅРёРµ РїРѕС‡С‚С‹? '
                  'Р’С‹РєР»СЋС‡РёС‚Рµ В«Confirm emailВ» РІ Authentication в†’ Sign In / Up.',
        );
      }

      _accessToken = token;
      final refresh = body['refresh_token'];
      _refreshToken = refresh is String ? refresh : null;

      final expiresIn = body['expires_in'];
      final seconds = expiresIn is num ? expiresIn.toInt() : 3600;
      _expiresAtMs =
          DateTime.now().millisecondsSinceEpoch + seconds * 1000;

      _email = _extractEmail(body) ?? fallbackEmail;
      return;
    }

    throw SyncException(_authErrorText(response, body));
  }

  static String? _extractEmail(Map<String, dynamic> body) {
    final direct = body['email'];
    if (direct is String && direct.isNotEmpty) return direct;

    final user = body['user'];
    if (user is Map) {
      final email = user['email'];
      if (email is String && email.isNotEmpty) return email;
    }
    return null;
  }

  static String _authErrorText(
    http.Response response,
    Map<String, dynamic> body,
  ) {
    final raw = body['error_description'] ??
        body['msg'] ??
        body['message'] ??
        body['error'];
    final text = raw is String ? raw : '';

    if (text.contains('Invalid login credentials')) {
      return 'РќРµРІРµСЂРЅС‹Р№ e-mail РёР»Рё РїР°СЂРѕР»СЊ.';
    }
    if (text.contains('already registered') ||
        text.contains('User already registered')) {
      return 'РўР°РєР°СЏ РїРѕС‡С‚Р° СѓР¶Рµ Р·Р°СЂРµРіРёСЃС‚СЂРёСЂРѕРІР°РЅР° вЂ” РЅР°Р¶РјРёС‚Рµ В«Р’РѕР№С‚РёВ» СЃ СЌС‚РёРј РїР°СЂРѕР»РµРј.';
    }
    if (text.contains('Password should be')) {
      return 'РЎР»РёС€РєРѕРј РїСЂРѕСЃС‚РѕР№ РїР°СЂРѕР»СЊ: РЅСѓР¶РЅРѕ РЅРµ РјРµРЅСЊС€Рµ 6 СЃРёРјРІРѕР»РѕРІ.';
    }
    if (text.contains('Email not confirmed')) {
      return 'РџРѕС‡С‚Р° РЅРµ РїРѕРґС‚РІРµСЂР¶РґРµРЅР°. РћС‚РєР»СЋС‡РёС‚Рµ В«Confirm emailВ» РІ Supabase.';
    }
    if (text.contains('Invalid API key') || response.statusCode == 401) {
      return 'РќРµРІРµСЂРЅС‹Р№ anon-РєР»СЋС‡ (SUPABASE_ANON_KEY). РџСЂРѕРІРµСЂСЊС‚Рµ СЃРµРєСЂРµС‚ РІ GitHub.';
    }

    if (text.isNotEmpty) return text;
    return 'РћС€РёР±РєР° ${response.statusCode}. РџСЂРѕРІРµСЂСЊС‚Рµ SUPABASE_URL Рё anon-РєР»СЋС‡.';
  }

  // ---------------------------------------------------------------------------
  // РћР±РјРµРЅ РґР°РЅРЅС‹РјРё
  // ---------------------------------------------------------------------------

  /// РџРѕР»РЅС‹Р№ С†РёРєР»: Р·Р°Р±СЂР°С‚СЊ РѕР±Р»Р°РєРѕ в†’ РѕС‚РїСЂР°РІРёС‚СЊ Р»РѕРєР°Р»СЊРЅС‹Рµ РёР·РјРµРЅРµРЅРёСЏ.
  static Future<SyncResult> syncAll({bool full = false}) async {
    if (!isSignedIn) {
      throw const SyncException('РЎРЅР°С‡Р°Р»Р° РІРѕР№РґРёС‚Рµ РІ Р°РєРєР°СѓРЅС‚ СЃРµРјСЊРё.');
    }
    _ensureUrlValid();

    final db = await DatabaseHelper.instance.database;
    final errors = <String>[];

    final sincePull = full ? 0 : await _readMeta(db, 'last_pull');
    final sincePush = full ? 0 : await _readMeta(db, 'last_push');

    final pulled = await _pull(db, sincePull, errors);
    final pushed = await _push(db, sincePush, errors);

    return SyncResult(pulled: pulled, pushed: pushed, errors: errors);
  }

  /// РўРёС…Р°СЏ Р°РІС‚РѕСЃРёРЅС…СЂРѕРЅРёР·Р°С†РёСЏ: РІС‹РїРѕР»РЅСЏРµС‚СЃСЏ РїРѕСЃР»Рµ Р·Р°РїСѓСЃРєР° РїСЂРёР»РѕР¶РµРЅРёСЏ Рё РїСЂРё
  /// РІРѕР·РІСЂР°С‚Рµ РІ РЅРµРіРѕ. РћС€РёР±РєРё РЅРµ РїРѕРєР°Р·С‹РІР°СЋС‚СЃСЏ, СЂСѓС‡РЅР°СЏ РєРЅРѕРїРєР° РѕСЃС‚Р°С‘С‚СЃСЏ.
  static Future<void> autoSync() async {
    if (!isSignedIn) return;
    try {
      final result = await syncAll();
      if (result.hadChanges) {
        AppEvents.dataChanged();
      }
    } catch (_) {
      // Р°РІС‚РѕСЃРёРЅС…СЂРѕРЅРёР·Р°С†РёСЏ РЅРµ РґРѕР»Р¶РЅР° РјРµС€Р°С‚СЊ СЂР°Р±РѕС‚Рµ РїСЂРёР»РѕР¶РµРЅРёСЏ
    }
  }

  /// РЎР±СЂР°СЃС‹РІР°РµС‚ РїСЂРѕРіСЂРµСЃСЃ вЂ” СЃР»РµРґСѓСЋС‰РёР№ РѕР±РјРµРЅ РїРѕР№РґС‘С‚ В«СЃ РЅСѓР»СЏВ».
  static Future<void> resetProgress() async {
    final db = await DatabaseHelper.instance.database;
    await _writeMeta(db, 'last_pull', 0);
    await _writeMeta(db, 'last_push', 0);
  }

  static Future<void> _refreshIfNeeded() async {
    if ((_accessToken ?? '').isEmpty) {
      throw const SyncException('РќСѓР¶РЅРѕ РІРѕР№С‚Рё РІ Р°РєРєР°СѓРЅС‚ СЃРµРјСЊРё.');
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    if (_expiresAtMs - now > 60000) return;

    final refresh = _refreshToken;
    if (refresh == null || refresh.isEmpty) {
      await signOut();
      throw const SyncException('РЎРµСЃСЃРёСЏ РёСЃС‚РµРєР»Р° вЂ” РІРѕР№РґРёС‚Рµ Р·Р°РЅРѕРІРѕ.');
    }

    final uri =
        Uri.parse('${effectiveUrl}/auth/v1/token?grant_type=refresh_token');
    final http.Response response;
    try {
      response = await http
          .post(
            uri,
            headers: _baseHeaders(),
            body: jsonEncode({'refresh_token': refresh}),
          )
          .timeout(_timeout);
    } catch (e) {
      throw SyncException(_networkErrorText(e));
    }
    _applyAuthResponse(
      response,
      fallbackEmail: _email ?? '',
      missingTokenHint: 'РќРµ СѓРґР°Р»РѕСЃСЊ РїСЂРѕРґР»РёС‚СЊ СЃРµСЃСЃРёСЋ вЂ” РІРѕР№РґРёС‚Рµ Р·Р°РЅРѕРІРѕ.',
    );
    await _persistSession();
  }

  static Future<int> _pull(Database db, int since, List<String> errors) async {
    // Комната из настроек могла исчезнуть (слияние комнат) — чиним заранее.\r
    await _ensureRoomSelected(db);

    var processed = 0;

    try {
      await _refreshIfNeeded();

      final uri = Uri.parse(
        '${effectiveUrl}/rest/v1/$_remoteTable?select=*',
      );
      final http.Response response;
      try {
        response =
            await http.get(uri, headers: _authHeaders()).timeout(_timeout);
      } catch (e) {
        throw SyncException(_networkErrorText(e));
      }

      if (response.statusCode != 200) {
        throw SyncException(_restErrorText(response));
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final rows = <Map<String, dynamic>>[];
      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map<String, dynamic>) rows.add(item);
        }
      }

      var maxUpdated = since;
      for (final row in rows) {
        try {
          await _applyRemoteRow(db, row);
        } catch (e) {
          errors.add('РџРѕР»СѓС‡РµРЅРёРµ: $e');
        }
        final updated = row['updated_at'];
        if (updated is int && updated > maxUpdated) maxUpdated = updated;
        processed++;
      }

      await _writeMeta(db, 'last_pull', maxUpdated);
      await _ensureRoomSelected(db);
    } catch (e) {
      errors.add(e is SyncException ? e.message : _networkErrorText(e));
    }

    return processed;
  }

  /// РќР° РЅРѕРІРѕРј СѓСЃС‚СЂРѕР№СЃС‚РІРµ РєРѕРјРЅР°С‚Р° РµС‰С‘ РЅРµ РІС‹Р±СЂР°РЅР°. РџРѕСЃР»Рµ СЃРёРЅС…СЂРѕРЅРёР·Р°С†РёРё
  /// РїРѕРґСЃС‚Р°РІР»СЏРµРј РєРѕРјРЅР°С‚Сѓ, Рє РєРѕС‚РѕСЂРѕР№ РѕС‚РЅРѕСЃРёС‚СЃСЏ Р±РѕР»СЊС€Рµ РІСЃРµРіРѕ РґРµР», РёРЅР°С‡Рµ
  /// С„РёР»СЊС‚СЂ РїРѕ РєРѕРјРЅР°С‚Рµ СЃРїСЂСЏС‡РµС‚ РїСЂРёРµС…Р°РІС€РёРµ РёР· РѕР±Р»Р°РєР° Р·Р°РїРёСЃРё.
  static Future<void> _ensureRoomSelected(Database db) async {
    final rooms = await db.query('rooms', orderBy: 'id ASC');
    if (rooms.isEmpty) return;

    final current = await AppSettings.myRoomSyncId();
    if (current != null && rooms.any((room) => room['sync_id'] == current)) {
      return;
    }

    final counts = await db.rawQuery(
      'SELECT room_id, COUNT(*) AS cnt FROM tasks '
      'WHERE room_id IS NOT NULL GROUP BY room_id ORDER BY cnt DESC LIMIT 1',
    );

    String? chosen = counts.isNotEmpty ? counts.first['room_id'] as String? : null;
    chosen ??= rooms.first['sync_id'] as String?;
    if (chosen == null) return;

    Map<String, dynamic> roomRow = rooms.first;
    for (final room in rooms) {
      if (room['sync_id'] == chosen) {
        roomRow = room;
        break;
      }
    }

    await AppSettings.setMyRoom(chosen, (roomRow['name'] as String?) ?? '');
    AppEvents.dataChanged();
  }

  static Future<int> _push(Database db, int since, List<String> errors) async {
    // Перед отправкой проверяем, что комната из настроек существует.\r
    await _ensureRoomSelected(db);

    final collected = <Map<String, dynamic>>[];

    try {
      for (final table in DatabaseHelper.syncTables) {
        await _collectLocalChanges(db, table, since, collected);
      }
      await _collectTombstones(db, since, collected);

      if (collected.isEmpty) return 0;

      // Postgres РЅРµ СЂР°Р·СЂРµС€Р°РµС‚ РґРІР°Р¶РґС‹ РѕР±РЅРѕРІР»СЏС‚СЊ РѕРґРЅСѓ СЃС‚СЂРѕРєСѓ РІ РѕРґРЅРѕРј Р·Р°РїСЂРѕСЃРµ
      // (В«ON CONFLICT DO UPDATE command cannot affect row a second timeВ»).
      // РўР°РєРѕРµ СЃР»СѓС‡Р°РµС‚СЃСЏ, РµСЃР»Рё РІ Р±Р°Р·Рµ РѕСЃС‚Р°Р»РёСЃСЊ РґРІРµ Р·Р°РїРёСЃРё СЃ РѕРґРёРЅР°РєРѕРІС‹Рј sync_id:
      // РѕС‚РїСЂР°РІР»СЏРµРј РїРѕ РѕРґРЅРѕР№ вЂ” СЃР°РјСѓСЋ СЃРІРµР¶СѓСЋ.
      final bySyncId = <String, Map<String, dynamic>>{};
      for (final item in collected) {
        final key = item['sync_id'];
        if (key is! String || key.isEmpty) continue;
        final existing = bySyncId[key];
        if (existing == null) {
          bySyncId[key] = item;
          continue;
        }
        final existingTime = existing['updated_at'];
        final newTime = item['updated_at'];
        final existingDeleted = existing['deleted'] == true;
        final newDeleted = item['deleted'] == true;
        // РЈРґР°Р»РµРЅРёРµ РІР°Р¶РЅРµРµ РёР·РјРµРЅРµРЅРёСЏ, РёРЅР°С‡Рµ Р±РѕР»РµРµ СЃРІРµР¶Р°СЏ РїСЂР°РІРєР°.
        if (newDeleted && !existingDeleted) {
          bySyncId[key] = item;
        } else if (newDeleted == existingDeleted &&
            newTime is int &&
            existingTime is int &&
            newTime > existingTime) {
          bySyncId[key] = item;
        }
      }

      final outgoing = bySyncId.values.toList();

      await _refreshIfNeeded();

      final uri = Uri.parse(
        '${effectiveUrl}/rest/v1/$_remoteTable?on_conflict=sync_id',
      );

      for (var index = 0; index < outgoing.length; index += 200) {
        final end =
            index + 200 <= outgoing.length ? index + 200 : outgoing.length;
        final chunk = outgoing.sublist(index, end);

        final http.Response response;
        try {
          response = await http
              .post(
                uri,
                headers: <String, String>{
                  ..._authHeaders(),
                  'Prefer': 'resolution=merge-duplicates,return=minimal',
                },
                body: jsonEncode(chunk),
              )
              .timeout(_timeout);
        } catch (e) {
          throw SyncException(_networkErrorText(e));
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw SyncException(_restErrorText(response));
        }
      }

      var maxLocal = since;
      for (final item in outgoing) {
        final timestamp = item['updated_at'];
        if (timestamp is int && timestamp > maxLocal) maxLocal = timestamp;
      }
      await _writeMeta(db, 'last_push', maxLocal);

      return outgoing.length;
    } catch (e) {
      errors.add(e is SyncException ? e.message : _networkErrorText(e));
      return 0;
    }
  }

  /// РџРѕРЅСЏС‚РЅС‹Р№ С‚РµРєСЃС‚ РґР»СЏ СЃРµС‚РµРІС‹С… РѕС€РёР±РѕРє (DNS, С‚Р°Р№РјР°СѓС‚, РѕС‚РєР°Р· РїРѕРґРєР»СЋС‡РµРЅРёСЏ).
  /// Р’ СЃРѕРѕР±С‰РµРЅРёРµ РІСЃРµРіРґР° РїРѕРїР°РґР°РµС‚ Р°РґСЂРµСЃ, СЃ РєРѕС‚РѕСЂС‹Рј С€Р»Р° РїРѕРїС‹С‚РєР° вЂ” С‡С‚РѕР±С‹
  /// РѕРїРµС‡Р°С‚РєСѓ РІ URL Р±С‹Р»Рѕ РІРёРґРЅРѕ СЃСЂР°Р·Сѓ.
  static String _networkErrorText(Object error) {
    final text = error.toString();

    if (text.contains('Failed host lookup') ||
        text.contains('No address associated') ||
        text.contains('nodename nor servname')) {
      return 'РќРµ СѓРґР°Р»РѕСЃСЊ РЅР°Р№С‚Рё СЃРµСЂРІРµСЂ РїРѕ Р°РґСЂРµСЃСѓ "${effectiveUrl}". '
          'РџСЂРѕРІРµСЂСЊС‚Рµ Р°РґСЂРµСЃ (С‡Р°СЃС‚Р°СЏ РїСЂРёС‡РёРЅР° вЂ” РѕРїРµС‡Р°С‚РєР° РІ project ref).';
    }
    if (text.contains('Connection refused')) {
      return 'РЎРµСЂРІРµСЂ РѕС‚РєР»РѕРЅРёР» РїРѕРґРєР»СЋС‡РµРЅРёРµ: ${effectiveUrl}';
    }
    if (text.contains('Timeout')) {
      return 'РЎРµСЂРІРµСЂ РЅРµ РѕС‚РІРµС‚РёР» Р·Р° 30 СЃРµРєСѓРЅРґ: ${effectiveUrl}';
    }
    if (text.contains('SocketException') || text.contains('ClientException')) {
      return 'РќРµС‚ СЃРІСЏР·Рё СЃ СЃРµСЂРІРµСЂРѕРј "${effectiveUrl}". '
          'РџСЂРѕРІРµСЂСЊС‚Рµ РёРЅС‚РµСЂРЅРµС‚ Рё Р°РґСЂРµСЃ.';
    }
    return 'РћС€РёР±РєР° СЃРµС‚Рё: $text';
  }

  static String _restErrorText(http.Response response) {
    final body = _decodeMap(response.body);
    final raw = body['message'] ?? body['error_description'] ?? body['hint'];
    final text = raw is String ? raw : '';

    if (response.statusCode == 401 || response.statusCode == 403) {
      return 'РќРµС‚ РґРѕСЃС‚СѓРїР° Рє РґР°РЅРЅС‹Рј: РІРѕР№РґРёС‚Рµ РІ Р°РєРєР°СѓРЅС‚ Р·Р°РЅРѕРІРѕ.';
    }
    if (response.statusCode == 404) {
      return 'РўР°Р±Р»РёС†Р° family_data РЅРµ РЅР°Р№РґРµРЅР°. Р’С‹РїРѕР»РЅРёС‚Рµ supabase/schema.sql '
          'РІ Supabase в†’ SQL Editor.';
    }
    if (text.contains('row-level security') ||
        text.contains('new row violates row-level security')) {
      return 'RLS Р·Р°Р±Р»РѕРєРёСЂРѕРІР°Р» Р·Р°РїРёСЃСЊ. РџСЂРѕРІРµСЂСЊС‚Рµ РїРѕР»РёС‚РёРєРё РёР· supabase/schema.sql.';
    }
    if (text.isNotEmpty) return text;
    return 'РћС€РёР±РєР° ${response.statusCode} РїСЂРё РѕР±СЂР°С‰РµРЅРёРё Рє РѕР±Р»Р°РєСѓ.';
  }

  // ---------------------------------------------------------------------------
  // РЎР±РѕСЂРєР° РёСЃС…РѕРґСЏС‰РёС… СЃС‚СЂРѕРє
  // ---------------------------------------------------------------------------

  static Future<void> _collectLocalChanges(
    Database db,
    String table,
    int since,
    List<Map<String, dynamic>> out,
  ) async {
    final rows = await db.query(
      table,
      where: 'updated_at > ?',
      whereArgs: [since],
    );

    for (final row in rows) {
      final syncId = row['sync_id'];
      if (syncId is! String || syncId.isEmpty) continue;

      final payload = <String, dynamic>{};
      for (final column in _payloadColumns[table] ?? const <String>[]) {
        payload[column] = row[column];
      }

      // Р’РЅРµС€РЅРёРµ РєР»СЋС‡Рё РїРµСЂРµРґР°С‘Рј РєР°Рє sync_id СЃРІСЏР·Р°РЅРЅРѕР№ Р·Р°РїРёСЃРё:
      // Р»РѕРєР°Р»СЊРЅС‹Рµ INTEGER id РЅР° СЂР°Р·РЅС‹С… СѓСЃС‚СЂРѕР№СЃС‚РІР°С… СЂР°Р·РЅС‹Рµ, Р° sync_id вЂ” РѕР±С‰РёР№.
      if (table == 'family_members') {
        payload['birthday_sync_id'] =
            await _syncIdFor(db, 'birthdays', row['birthday_id']);
      } else if (table == 'meter_readings') {
        payload['task_sync_id'] =
            await _syncIdFor(db, 'tasks', row['task_id']);
      } else if (table == 'relations') {
        payload['a_sync_id'] =
            await _syncIdFor(db, 'family_members', row['a_id']);
        payload['b_sync_id'] =
            await _syncIdFor(db, 'family_members', row['b_id']);
      }

      // РћС‚РїСЂР°РІР»СЏРµРј С‚РѕР»СЊРєРѕ В«СЃРІРѕС‘В»: Р·Р°РїРёСЃРё СЃРІРѕРµР№ РєРѕРјРЅР°С‚С‹ Рё РѕР±С‰РёРµ РґР°РЅРЅС‹Рµ.
      if (!await _belongsToMyRoom(table, payload)) continue;

      out.add(<String, dynamic>{
        'sync_id': syncId,
        'table_name': table,
        'updated_at': row['updated_at'],
        'deleted': false,
        'payload': payload,
      });
    }
  }

  static Future<void> _collectTombstones(
    Database db,
    int since,
    List<Map<String, dynamic>> out,
  ) async {
    final rows = await db.query(
      'sync_tombstones',
      where: 'deleted_at > ?',
      whereArgs: [since],
    );

    for (final row in rows) {
      final syncId = row['sync_id'];
      if (syncId is! String || syncId.isEmpty) continue;
      final tableName = row['table_name'];

      out.add(<String, dynamic>{
        'sync_id': syncId,
        'table_name': tableName is String ? tableName : '',
        'updated_at': row['deleted_at'],
        'deleted': true,
        'payload': <String, dynamic>{},
      });
    }
  }

  // ---------------------------------------------------------------------------
  // РџСЂРёРјРµРЅРµРЅРёРµ РІС…РѕРґСЏС‰РёС… СЃС‚СЂРѕРє
  // ---------------------------------------------------------------------------

  static Future<void> _applyRemoteRow(
    Database db,
    Map<String, dynamic> remoteRow,
  ) async {
    final table = remoteRow['table_name'];
    final syncId = remoteRow['sync_id'];
    if (table is! String || syncId is! String || syncId.isEmpty) return;
    if (!_payloadColumns.containsKey(table)) return;

    final local = await _findLocalBySyncId(db, table, syncId);

    // Р§РёСЃС‚РёРј Р»РѕРєР°Р»СЊРЅС‹Рµ РєРѕРїРёРё СЃ С‚РµРј Р¶Рµ sync_id (РїРѕСЏРІР»СЏР»РёСЃСЊ РїРѕСЃР»Рµ СЃС‚Р°СЂС‹С… СЃР±РѕСЂРѕРє):
    // РёРЅР°С‡Рµ РѕРґРЅР° Рё С‚Р° Р¶Рµ СЃС‚СЂРѕРєР° РїСЂРёРµР·Р¶Р°РµС‚ РґРІР°Р¶РґС‹ Рё Р»РѕРјР°РµС‚ РѕС‚РїСЂР°РІРєСѓ РІ РѕР±Р»Р°РєРѕ.
    if (local != null) {
      await db.delete(
        table,
        where: 'sync_id = ? AND id != ?',
        whereArgs: [syncId, local['id']],
      );
    }

    // РЈРґР°Р»РµРЅРёРµ СЃ РґСЂСѓРіРѕРіРѕ СѓСЃС‚СЂРѕР№СЃС‚РІР°.
    if (remoteRow['deleted'] == true) {
      if (local != null) {
        await db.delete(table, where: 'id = ?', whereArgs: [local['id']]);
      }
      return;
    }

    final timestamp = _asInt(remoteRow['updated_at']);
    final payloadRaw = remoteRow['payload'];
    final payload = payloadRaw is Map<String, dynamic>
        ? payloadRaw
        : (payloadRaw is Map
            ? Map<String, dynamic>.from(payloadRaw)
            : const <String, dynamic>{});

    // Р—Р°РїРёСЃРё С‡СѓР¶РёС… РєРѕРјРЅР°С‚ Рє РЅР°Рј РЅРµ РїСЂРёРјРµРЅСЏРµРј вЂ” РѕРЅРё РЅРµ РґР»СЏ СЌС‚РѕРіРѕ СѓСЃС‚СЂРѕР№СЃС‚РІР°.
    if (!await _belongsToMyRoom(table, payload)) return;

    final values = <String, dynamic>{};
    for (final column in _payloadColumns[table] ?? const <String>[]) {
      if (payload.containsKey(column)) {
        values[column] = payload[column];
      }
    }

    // Р’РЅРµС€РЅРёРµ РєР»СЋС‡Рё: sync_id в†’ Р»РѕРєР°Р»СЊРЅС‹Р№ id.
    if (table == 'family_members') {
      values['birthday_id'] =
          await _localIdFor(db, 'birthdays', payload['birthday_sync_id']);
    } else if (table == 'meter_readings') {
      final taskId = await _localIdFor(db, 'tasks', payload['task_sync_id']);
      if (taskId == null) return; // Р±РµР· Р·Р°РґР°С‡Рё РїРѕРєР°Р·Р°РЅРёРµ Р±РµСЃСЃРјС‹СЃР»РµРЅРЅРѕ
      values['task_id'] = taskId;
    } else if (table == 'relations') {
      final aId = await _localIdFor(db, 'family_members', payload['a_sync_id']);
      final bId = await _localIdFor(db, 'family_members', payload['b_sync_id']);
      if (aId == null || bId == null) return;
      values['a_id'] = aId;
      values['b_id'] = bId;
    }

    if (local == null) {
      values['sync_id'] = syncId;
      values['updated_at'] = timestamp > 0 ? timestamp : 1;

      // РЈ РєР°С‚РµРіРѕСЂРёР№ СѓРЅРёРєР°Р»СЊРЅРѕ РёРјСЏ: РЅР° СЂР°Р·РЅС‹С… СѓСЃС‚СЂРѕР№СЃС‚РІР°С… РѕРґРЅР° Рё С‚Р° Р¶Рµ
      // РєР°С‚РµРіРѕСЂРёСЏ РёРјРµРµС‚ СЂР°Р·РЅС‹Рµ sync_id. РС‰РµРј СЃРѕРІРїР°РґРµРЅРёРµ РїРѕ РёРјРµРЅРё, РёРЅР°С‡Рµ
      // INSERT СѓРїР°РґС‘С‚ РЅР° UNIQUE constraint.
      if (table == 'categories') {
        final name = values['name'];
        if (name is String && name.isNotEmpty) {
          final byName = await db.query(
            'categories',
            where: 'name = ?',
            whereArgs: [name],
            limit: 1,
          );
          if (byName.isNotEmpty) {
            // РџСЂРёСЃРІР°РёРІР°РµРј РѕР±С‰РµР№ Р·Р°РїРёСЃРё РёРґРµРЅС‚РёС„РёРєР°С‚РѕСЂ РёР· РѕР±Р»Р°РєР°.
            await db.update(
              'categories',
              <String, dynamic>{
                'sync_id': syncId,
                'updated_at': timestamp > 0 ? timestamp : 1,
              },
              where: 'id = ?',
              whereArgs: [byName.first['id']],
            );
            return;
          }
        }
      }

      // REPLACE, Р° РЅРµ INSERT: Сѓ СЃРІСЏР·РµР№ СѓРЅРёРєР°Р»СЊРЅР° С‚СЂРѕР№РєР° В«РєС‚Рѕ-РєРѕРјСѓ-С‚РёРїВ».
      // РРЅР°С‡Рµ РїСЂРёРµР·Рґ РёР· РѕР±Р»Р°РєР° РїР°РґР°Р» Р±С‹ РЅР° РєРѕРЅС„Р»РёРєС‚Рµ.
      await db.insert(table, values, conflictAlgorithm: ConflictAlgorithm.replace);
      return;
    }

    final localTimestamp = _asInt(local['updated_at']);
    if (timestamp > localTimestamp) {
      // updated_at РїРµСЂРµРґР°С‘Рј СЏРІРЅРѕ вЂ” С‚СЂРёРіРіРµСЂ СЃРѕС…СЂР°РЅРёС‚ РµРіРѕ РєР°Рє РµСЃС‚СЊ.
      values['updated_at'] = timestamp;
      await db.update(
        table,
        values,
        where: 'id = ?',
        whereArgs: [local['id']],
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Р’СЃРїРѕРјРѕРіР°С‚РµР»СЊРЅС‹Рµ Р·Р°РїСЂРѕСЃС‹
  // ---------------------------------------------------------------------------

  static Map<String, dynamic> _decodeMap(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // С‚РµР»Рѕ РЅРµ JSON вЂ” РЅРёС‡РµРіРѕ СЃС‚СЂР°С€РЅРѕРіРѕ
    }
    return <String, dynamic>{};
  }

  static int _asInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  static Future<Map<String, dynamic>?> _findLocalBySyncId(
    Database db,
    String table,
    String syncId,
  ) async {
    final rows = await db.query(
      table,
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first;
  }

  static Future<String?> _syncIdFor(
    Database db,
    String table,
    Object? localId,
  ) async {
    if (localId == null) return null;
    final rows = await db.query(
      table,
      columns: ['sync_id'],
      where: 'id = ?',
      whereArgs: [localId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final value = rows.first['sync_id'];
    if (value is String && value.isNotEmpty) return value;
    return null;
  }

  static Future<int?> _localIdFor(
    Database db,
    String table,
    Object? syncId,
  ) async {
    if (syncId is! String || syncId.isEmpty) return null;
    final rows = await db.query(
      table,
      columns: ['id'],
      where: 'sync_id = ?',
      whereArgs: [syncId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['id'] as int?;
  }

  static Future<int> _readMeta(Database db, String key) async {
    final rows = await db.query(
      'sync_meta',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return 0;
    return _asInt(rows.first['value']);
  }

  static Future<void> _writeMeta(Database db, String key, int value) async {
    await db.insert(
      'sync_meta',
      <String, dynamic>{'key': key, 'value': value.toString()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }
}
