import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:family_lists/services/family_service.dart';
import 'package:family_lists/sync/supabase_client.dart';

http.Response _json(Object body, [int status = 200]) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: <String, String>{'content-type': 'application/json'},
  );
}

const String _familyId = '11111111-1111-1111-1111-111111111111';

SupabaseClient _client(MockClientHandler handler) {
  return SupabaseClient(
    baseUrl: 'https://test.supabase.co',
    anonKey: 'anon-test',
    httpClient: MockClient(handler),
    storage: InMemoryTokenStorage(),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() {
    FamilyService.useClient(
      SupabaseClient(
        baseUrl: 'https://test.supabase.co',
        anonKey: 'anon-test',
        httpClient: MockClient((_) async => _json(<String, dynamic>{})),
        storage: InMemoryTokenStorage(),
      ),
    );
  });

  group('создание семьи', () {
    test('возвращает имя и код приглашения, кэширует', () async {
      FamilyService.useClient(_client((request) async {
        if (request.url.path.contains('/rpc/create_family')) {
          expect(request.method, 'POST');
          return _json(_familyId);
        }
        if (request.url.path.contains('/rest/v1/families')) {
          return _json(<Map<String, dynamic>>[
            <String, dynamic>{
              'id': _familyId,
              'name': 'Ивановы',
              'invite_code': 'ABCD1234',
            },
          ]);
        }
        return _json(<String, dynamic>{}, 404);
      }));

      final family = await FamilyService.create('Ивановы');

      expect(family.name, 'Ивановы');
      expect(family.inviteCode, 'ABCD1234');
      expect(await FamilyService.familyId(), _familyId);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('family_invite_code'), 'ABCD1234');
    });

    test('ошибка сервера превращается в понятный текст', () async {
      FamilyService.useClient(_client((request) async {
        return _json(<String, dynamic>{'message': 'row-level security'}, 403);
      }));

      await expectLater(
        FamilyService.create('Ивановы'),
        throwsA(isA<SupabaseException>()),
      );
    });
  });

  group('вступление по коду', () {
    test('код нормализуется в верхний регистр', () async {
      String? sentCode;
      FamilyService.useClient(_client((request) async {
        if (request.url.path.contains('/rpc/join_family')) {
          sentCode = (jsonDecode(request.body) as Map)['p_code'] as String?;
          return _json(_familyId);
        }
        return _json(<Map<String, dynamic>>[
          <String, dynamic>{
            'id': _familyId,
            'name': 'Ивановы',
            'invite_code': 'ABCD1234',
          },
        ]);
      }));

      await FamilyService.join(' abcd1234 ');

      expect(sentCode, 'ABCD1234');
    });

    test('неверный код — ошибка', () async {
      FamilyService.useClient(_client((request) async {
        return _json(
          <String, dynamic>{'message': 'Код приглашения не найден'},
          400,
        );
      }));

      await expectLater(
        FamilyService.join('WRONG'),
        throwsA(isA<SupabaseException>()),
      );
    });
  });

  group('текущая семья', () {
    test('my_family отдаёт строку — возвращаем её', () async {
      FamilyService.useClient(_client((request) async {
        if (request.url.path.contains('/rpc/my_family')) {
          return _json(<Map<String, dynamic>>[
            <String, dynamic>{
              'id': _familyId,
              'name': 'Ивановы',
              'invite_code': 'ABCD1234',
              'role': 'owner',
            },
          ]);
        }
        return _json(<String, dynamic>{}, 404);
      }));

      final family = await FamilyService.current(refresh: true);

      expect(family, isNotNull);
      expect(family!.name, 'Ивановы');
      expect(family.isOwner, isTrue);
    });

    test('пустой ответ — семьи нет', () async {
      FamilyService.useClient(_client((request) async {
        return _json(<Map<String, dynamic>>[]);
      }));

      final family = await FamilyService.current(refresh: true);

      expect(family, isNull);
      expect(await FamilyService.familyId(), isNull);
    });

    test('clearCache стирает сохранённое', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('family_id', _familyId);
      await prefs.setString('family_name', 'Ивановы');

      await FamilyService.clearCache();

      expect(await FamilyService.familyId(), isNull);
    });
  });
}
