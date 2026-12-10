import 'package:shared_preferences/shared_preferences.dart';

import '../sync/supabase_client.dart';
import 'rooms_service.dart';
import '../sync/sync_service.dart';

/// Семья (домохозяйство) пользователя: имя, код приглашения, роль.
class FamilyInfo {
  const FamilyInfo({
    required this.id,
    required this.name,
    required this.inviteCode,
    required this.role,
  });

  final String id;
  final String name;
  final String inviteCode;
  final String role;

  bool get isOwner => role == 'owner';

  static FamilyInfo fromRow(Map<String, dynamic> row) {
    return FamilyInfo(
      id: (row['id'] ?? row['family_id'] ?? '').toString(),
      name: (row['name'] as String?) ?? 'Семья',
      inviteCode: (row['invite_code'] as String?) ?? '',
      role: (row['role'] as String?) ?? 'member',
    );
  }
}

/// Создание семьи, вступление по коду и кэш текущей семьи.
///
/// Доступ к данным семьи решает сервер (RLS): приглашённые видят древо,
/// дни рождения и вишлисты, а дела и покупки остаются личными, пока
/// владелец сам не поделится пространством.
class FamilyService {
  FamilyService._();

  static const String _kFamilyId = 'family_id';
  static const String _kFamilyName = 'family_name';
  static const String _kInviteCode = 'family_invite_code';
  static const String _kRole = 'family_role';

  static SupabaseClient? _clientOverride;

  /// Подмена клиента в тестах.
  static void useClient(SupabaseClient client) => _clientOverride = client;

  /// Тот же клиент, что и у синхронизации: в нём уже загружена сессия
  /// (иначе RPC уходит без Authorization и Supabase отвечает «Empty JWT»).
  static SupabaseClient get _client =>
      _clientOverride ?? SyncService.supabaseClient;

  /// Создать семью и стать её владельцем. Возвращает код приглашения.
  static Future<FamilyInfo> create(String name) async {
    await _client.loadSession();
    final dynamic result = await _client.rpc(
      'create_family',
      <String, dynamic>{'p_name': name.trim()},
    );

    final familyId = _extractId(result);
    if (familyId == null) {
      throw const SupabaseException(
        'Сервер не вернул id семьи',
        kind: SupabaseErrorKind.invalidData,
      );
    }

    final info = await _fetchFamily(familyId);
    await _cache(info);
    return info;
  }

  /// Вступить в семью по коду приглашения.
  static Future<FamilyInfo> join(String code) async {
    await _client.loadSession();
    final dynamic result = await _client.rpc(
      'join_family',
      <String, dynamic>{'p_code': code.trim().toUpperCase()},
    );

    final familyId = _extractId(result);
    if (familyId == null) {
      throw const SupabaseException(
        'Код приглашения не подошёл',
        kind: SupabaseErrorKind.invalidData,
      );
    }

    final info = await _fetchFamily(familyId);
    await _cache(info);
    return info;
  }

  /// Текущая семья: сначала из кэша, затем с сервера.
  static Future<FamilyInfo?> current({bool refresh = false}) async {
    final prefs = await SharedPreferences.getInstance();

    if (!refresh) {
      final cachedId = prefs.getString(_kFamilyId);
      final cachedName = prefs.getString(_kFamilyName);
      if (cachedId != null &&
          cachedId.isNotEmpty &&
          cachedName != null &&
          cachedName.isNotEmpty) {
        final info = FamilyInfo(
          id: cachedId,
          name: cachedName,
          inviteCode: prefs.getString(_kInviteCode) ?? '',
          role: prefs.getString(_kRole) ?? 'member',
        );
        // Код мог ещё не сохраниться — дотянем с сервера.
        if (info.inviteCode.isNotEmpty) return info;
        try {
          final fresh = await _fetchFamily(cachedId);
          await _cache(fresh);
          return fresh;
        } catch (_) {
          return info;
        }
      }
    }

    try {
      await _client.loadSession();
    final dynamic result = await _client.rpc('my_family');
      final list = _asList(result);
      if (list.isEmpty) {
        await clearCache();
        return null;
      }
      final info = FamilyInfo.fromRow(list.first);
      await _cache(info);
      return info;
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kFamilyId);
    await prefs.remove(_kFamilyName);
    await prefs.remove(_kInviteCode);
    await prefs.remove(_kRole);
  }

  static Future<String?> familyId() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString(_kFamilyId);
    return (id == null || id.isEmpty) ? null : id;
  }

  static Future<void> _cache(FamilyInfo info) async {
    await RoomsService.attachToFamily(info.id);
    await RoomsService.ensureSharedSpace(info.id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kFamilyId, info.id);
    await prefs.setString(_kFamilyName, info.name);
    await prefs.setString(_kInviteCode, info.inviteCode);
    await prefs.setString(_kRole, info.role);
  }

  static Future<FamilyInfo> _fetchFamily(String familyId) async {
    final rows = await _client.selectRows(
      '/rest/v1/families',
      query: <String, String>{
        'select': 'id,name,invite_code,created_by',
        'id': 'eq.$familyId',
        'limit': '1',
      },
    );
    if (rows.isEmpty) {
      throw const SupabaseException(
        'Семья не найдена',
        kind: SupabaseErrorKind.invalidData,
      );
    }
    return FamilyInfo.fromRow(rows.first);
  }

  static String? _extractId(dynamic result) {
    if (result is String && result.isNotEmpty) return result;
    if (result is List && result.isNotEmpty) {
      final first = result.first;
      if (first is String && first.isNotEmpty) return first;
      if (first is Map && first['create_family'] != null) {
        return first['create_family'].toString();
      }
    }
    if (result is Map) {
      return result['create_family']?.toString() ??
          result['join_family']?.toString();
    }
    return null;
  }

  static List<Map<String, dynamic>> _asList(dynamic result) {
    if (result is List) {
      return result
          .whereType<Map>()
          .map((row) => row.map((key, value) => MapEntry('$key', value)))
          .toList();
    }
    if (result is Map) {
      return <Map<String, dynamic>>[
        result.map((key, value) => MapEntry('$key', value)),
      ];
    }
    return <Map<String, dynamic>>[];
  }
}
