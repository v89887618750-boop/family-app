import 'dart:async';

/// Отложенная синхронизация: если сеть пропала, пробуем снова
/// с нарастающей паузой, пока не получится.
///
/// Очередь «операций» не нужна: изменения уже лежат в локальной базе
/// с меткой `updated_at`, а отправка идёт по watermark (last_push).
/// Поэтому повтор — это просто ещё один запуск синхронизации.
class DeferredSync {
  DeferredSync({
    required this.attempt,
    this.backoff = const <Duration>[
      Duration(seconds: 20),
      Duration(minutes: 1),
      Duration(minutes: 5),
      Duration(minutes: 15),
    ],
    this.onScheduled,
    this.onRecovered,
  });

  /// Что именно повторяем (обычно `SyncService.syncAll`).
  final Future<bool> Function() attempt;

  /// Паузы между попытками. Когда список исчерпан — используем последнюю.
  final List<Duration> backoff;

  /// Вызывается при планировании повтора: (номер попытки, пауза, ошибка).
  final void Function(int attemptNumber, Duration delay, Object? error)?
      onScheduled;

  /// Вызывается, когда после серии неудач синхронизация прошла.
  final void Function()? onRecovered;

  Timer? _timer;
  int _failures = 0;
  bool _running = false;

  bool get isPending => _timer?.isActive ?? false;
  int get failures => _failures;

  /// Запускает попытку; при неудаче планирует следующую.
  Future<void> run({Object? cause}) async {
    if (_running) return;
    _running = true;
    _timer?.cancel();

    var ok = false;
    Object? error = cause;

    try {
      ok = await attempt();
    } catch (e) {
      ok = false;
      error = e;
    } finally {
      _running = false;
    }

    if (ok) {
      if (_failures > 0) onRecovered?.call();
      _failures = 0;
      return;
    }

    _failures++;
    final delay = backoff[(_failures - 1).clamp(0, backoff.length - 1)];
    onScheduled?.call(_failures, delay, error);

    _timer?.cancel();
    _timer = Timer(delay, () => run());
  }

  /// Ручной повтор (кнопка «Повторить»): без ожидания паузы.
  Future<void> retryNow() async {
    _failures = 0;
    await run();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    _failures = 0;
  }
}
