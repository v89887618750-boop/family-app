import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/sync/deferred_sync.dart';

void main() {
  group('DeferredSync', () {
    test('при неудаче планирует повтор с первой паузой', () async {
      final scheduled = <int>[];
      final delays = <Duration>[];
      var calls = 0;

      final sync = DeferredSync(
        attempt: () async {
          calls++;
          return false;
        },
        backoff: const <Duration>[
          Duration(milliseconds: 20),
          Duration(milliseconds: 40),
        ],
        onScheduled: (n, delay, error) {
          scheduled.add(n);
          delays.add(delay);
        },
      );

      await sync.run();

      expect(calls, 1);
      expect(scheduled, <int>[1]);
      expect(delays.first, const Duration(milliseconds: 20));
      expect(sync.isPending, isTrue);
      expect(sync.failures, 1);

      await Future<void>.delayed(const Duration(milliseconds: 5));
      sync.cancel();
    });

    test('вторая неудача берёт следующую паузу, затем успех сбрасывает счёт',
        () async {
      final scheduled = <int>[];
      final recovered = <int>[];
      var calls = 0;

      final sync = DeferredSync(
        attempt: () async {
          calls++;
          // первые две попытки — неудача, третья успешна
          return calls >= 3;
        },
        backoff: const <Duration>[
          Duration(milliseconds: 10),
          Duration(milliseconds: 10),
        ],
        onScheduled: (n, delay, error) => scheduled.add(n),
        onRecovered: () => recovered.add(calls),
      );

      await sync.run();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(calls, 3);
      expect(scheduled, <int>[1, 2]);
      expect(recovered, hasLength(1));
      expect(sync.failures, 0);
      expect(sync.isPending, isFalse);

      sync.cancel();
    });

    test('исключение внутри попытки считается неудачей', () async {
      var scheduled = 0;

      final sync = DeferredSync(
        attempt: () async => throw StateError('нет сети'),
        backoff: const <Duration>[Duration(milliseconds: 10)],
        onScheduled: (n, delay, error) {
          scheduled++;
          expect(error, isA<StateError>());
        },
      );

      await sync.run();

      expect(scheduled, 1);
      expect(sync.failures, 1);

      sync.cancel();
    });

    test('retryNow запускает попытку сразу и сбрасывает счётчик', () async {
      var calls = 0;
      final sync = DeferredSync(
        attempt: () async {
          calls++;
          return true;
        },
        backoff: const <Duration>[Duration(seconds: 30)],
      );

      await sync.retryNow();

      expect(calls, 1);
      expect(sync.isPending, isFalse);
      sync.cancel();
    });

    test('cancel останавливает запланированный повтор', () async {
      var calls = 0;
      final sync = DeferredSync(
        attempt: () async {
          calls++;
          return false;
        },
        backoff: const <Duration>[Duration(milliseconds: 20)],
      );

      await sync.run();
      sync.cancel();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(calls, 1, reason: 'после cancel попыток больше нет');
    });
  });
}
