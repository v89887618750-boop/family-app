import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:family_lists/sync/supabase_client.dart';

/// Хелпер: собирает HTTP-ответ с JSON-телом.
http.Response _json(Object body, int status) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: <String, String>{'content-type': 'application/json'},
  );
}

Map<String, dynamic> _authBody({
  String access = 'access-1',
  String refresh = 'refresh-1',
  int expiresIn = 3600,
  String email = 'family@example.com',
}) {
  return <String, dynamic>{
    'access_token': access,
    'refresh_token': refresh,
    'expires_in': expiresIn,
    'user': <String, dynamic>{'email': email},
  };
}

SupabaseClient _client(
  MockClient httpClient, {
  InMemoryTokenStorage? storage,
  int maxRetries = 0,
}) {
  return SupabaseClient(
    baseUrl: 'https://demo.supabase.co',
    anonKey: 'anon-key',
    httpClient: httpClient,
    storage: storage ?? InMemoryTokenStorage(),
    timeout: const Duration(seconds: 2),
    maxRetries: maxRetries,
  );
}

void main() {
  group('SupabaseClient: авторизация и токены', () {
    test('signIn сохраняет сессию и e-mail', () async {
      final storage = InMemoryTokenStorage();
      final client = _client(
        MockClient((request) async {
          expect(request.url.path, '/auth/v1/token');
          expect(request.url.queryParameters['grant_type'], 'password');
          return _json(_authBody(), 200);
        }),
        storage: storage,
      );

      await client.signIn('family@example.com', 'secret123');

      expect(client.isSignedIn, isTrue);
      expect(client.email, 'family@example.com');
      expect((await storage.load()).accessToken, 'access-1');
    });

    test('signIn с неверным паролем бросает unauthorized', () async {
      final client = _client(
        MockClient((request) async {
          return _json(<String, dynamic>{'msg': 'Invalid login credentials'}, 400);
        }),
      );

      await expectLater(
        client.signIn('family@example.com', 'bad'),
        throwsA(
          isA<SupabaseException>().having(
            (e) => e.kind,
            'kind',
            SupabaseErrorKind.badRequest,
          ),
        ),
      );
      expect(client.isSignedIn, isFalse);
    });

    test('signUp без токена подсказывает про Confirm email', () async {
      final client = _client(
        MockClient((request) async {
          return _json(<String, dynamic>{'user': <String, dynamic>{}}, 200);
        }),
      );

      await expectLater(
        client.signUp('family@example.com', 'secret123'),
        throwsA(
          isA<SupabaseException>().having(
            (e) => e.message,
            'message',
            contains('Confirm email'),
          ),
        ),
      );
    });

    test('signOut очищает сессию и хранилище', () async {
      final storage = InMemoryTokenStorage();
      await storage.save(
        const SupabaseSession(
          accessToken: 'a',
          refreshToken: 'r',
          expiresAtMs: 1,
          email: 'x@y.z',
        ),
      );

      final client = _client(MockClient((_) async => _json(<String, dynamic>{}, 200)), storage: storage);
      await client.loadSession();
      expect(client.isSignedIn, isTrue);

      await client.signOut();

      expect(client.isSignedIn, isFalse);
      expect((await storage.load()).accessToken, isNull);
    });

    test('истёкший токен обновляется через refresh_token', () async {
      final storage = InMemoryTokenStorage();
      await storage.save(
        SupabaseSession(
          accessToken: 'old',
          refreshToken: 'refresh-old',
          expiresAtMs: DateTime.now().millisecondsSinceEpoch - 1000,
          email: 'family@example.com',
        ),
      );

      var refreshCalls = 0;
      final client = _client(
        MockClient((request) async {
          if (request.url.path == '/auth/v1/token') {
            refreshCalls++;
            expect(request.url.queryParameters['grant_type'], 'refresh_token');
            return _json(_authBody(access: 'fresh', refresh: 'refresh-new'), 200);
          }
          return _json(<String, dynamic>{}, 200);
        }),
        storage: storage,
      );

      await client.loadSession();
      await client.ensureFreshToken();

      expect(refreshCalls, 1);
      expect(client.session.accessToken, 'fresh');
    });
  });

  group('SupabaseClient: ошибки и повторы', () {
    test('401 обновляет токен и повторяет запрос один раз', () async {
      final storage = InMemoryTokenStorage();
      await storage.save(
        const SupabaseSession(
          accessToken: 'stale',
          refreshToken: 'refresh-old',
          expiresAtMs: 9999999999999,
          email: 'family@example.com',
        ),
      );

      final calls = <String>[];
      final client = _client(
        MockClient((request) async {
          calls.add('${request.method} ${request.url.path}');
          if (request.url.path == '/auth/v1/token') {
            return _json(_authBody(access: 'fresh'), 200);
          }
          final auth = request.headers['Authorization'];
          if (auth == 'Bearer stale') {
            return _json(<String, dynamic>{'msg': 'JWT expired'}, 401);
          }
          return _json(<String, dynamic>{}, 200);
        }),
        storage: storage,
      );
      await client.loadSession();

      await client.upsertRows('/rest/v1/family_data', <Map<String, dynamic>>[
        <String, dynamic>{
          'sync_id': 's1',
          'table_name': 'tasks',
          'updated_at': 1,
          'deleted': false,
          'payload': <String, dynamic>{'title': 'x'},
        },
      ]);

      // Первый POST получил 401, второй — после обновления токена.
      expect(calls.where((c) => c.startsWith('POST /rest/v1')), hasLength(2));
    });

    test('5xx повторяется maxRetries раз, затем успех', () async {
      var attempts = 0;
      final client = _client(
        MockClient((request) async {
          attempts++;
          if (attempts < 3) {
            return http.Response('boom', 500);
          }
          return _json(<String, dynamic>{}, 200);
        }),
        maxRetries: 2,
      );

      await client.upsertRows('/rest/v1/family_data', <Map<String, dynamic>>[
        <String, dynamic>{
          'sync_id': 's1',
          'table_name': 'tasks',
          'updated_at': 1,
          'deleted': false,
          'payload': <String, dynamic>{},
        },
      ]);

      expect(attempts, 3);
    });

    test('сетевая ошибка превращается в SupabaseException.network', () async {
      final client = _client(
        MockClient((request) async {
          throw const SocketException('no internet');
        }),
      );

      await expectLater(
        client.selectRows('/rest/v1/family_data'),
        throwsA(
          isA<SupabaseException>().having(
            (e) => e.kind,
            'kind',
            SupabaseErrorKind.network,
          ),
        ),
      );
    });

    test('не-JSON ответ помечается как invalidData', () async {
      final client = _client(
        MockClient((request) async => http.Response('<html>oops</html>', 200)),
      );

      await expectLater(
        client.selectRows('/rest/v1/family_data'),
        throwsA(
          isA<SupabaseException>().having(
            (e) => e.kind,
            'kind',
            SupabaseErrorKind.invalidData,
          ),
        ),
      );
    });

    test('selectRows отбрасывает строки неверного типа', () async {
      final client = _client(
        MockClient((request) async {
          return _json(<dynamic>[
            <String, dynamic>{'sync_id': 'a'},
            42,
            <String, dynamic>{'sync_id': 'b'},
          ], 200);
        }),
      );

      final rows = await client.selectRows('/rest/v1/family_data');
      expect(rows, hasLength(2));
    });
  });

  group('SupabaseClient: валидация и Storage', () {
    test('строка без sync_id не отправляется', () async {
      var called = false;
      final client = _client(
        MockClient((request) async {
          called = true;
          return _json(<String, dynamic>{}, 200);
        }),
      );

      await expectLater(
        client.upsertRows('/rest/v1/family_data', <Map<String, dynamic>>[
          <String, dynamic>{'table_name': 'tasks', 'payload': <String, dynamic>{}},
        ]),
        throwsA(
          isA<SupabaseException>().having(
            (e) => e.kind,
            'kind',
            SupabaseErrorKind.invalidData,
          ),
        ),
      );
      expect(called, isFalse);
    });

    test('uploadObject возвращает публичную ссылку', () async {
      final client = _client(
        MockClient((request) async {
          expect(request.headers['x-upsert'], 'true');
          expect(request.headers['Content-Type'], 'image/png');
          return http.Response('', 200);
        }),
      );

      final url = await client.uploadObject(
        bucket: 'chat',
        objectPath: 'chat/1.png',
        bytes: <int>[1, 2, 3],
        contentType: 'image/png',
      );

      expect(url, 'https://demo.supabase.co/storage/v1/object/public/chat/chat/1.png');
    });

    test('uploadObject бросает SupabaseException при отказе сервера', () async {
      final client = _client(
        MockClient((request) async => http.Response('nope', 403)),
      );

      // Раньше здесь ожидался молчаливый null, из-за чего вызывающий код
      // не мог отличить «нет бакета» от «нет прав» и «протух токен».
      await expectLater(
        client.uploadObject(
          bucket: 'chat',
          objectPath: 'chat/2.png',
          bytes: <int>[1],
          contentType: 'image/png',
        ),
        throwsA(
          isA<SupabaseException>()
              .having((e) => e.kind, 'kind', SupabaseErrorKind.forbidden)
              .having((e) => e.statusCode, 'statusCode', 403),
        ),
      );
    });

    test('changePassword без входа бросает unauthorized', () async {
      final client = _client(
        MockClient((request) async => _json(<String, dynamic>{}, 200)),
      );

      await expectLater(
        client.changePassword('newpass123'),
        throwsA(
          isA<SupabaseException>().having(
            (e) => e.kind,
            'kind',
            SupabaseErrorKind.unauthorized,
          ),
        ),
      );
    });
  });
}
