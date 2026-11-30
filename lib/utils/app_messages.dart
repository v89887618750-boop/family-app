import 'package:flutter/material.dart';

/// Единая точка показа сообщений пользователю.
///
/// Можно звать без BuildContext (например, из фоновой синхронизации):
/// используется глобальный [ScaffoldMessengerState], подключённый в MaterialApp.
class AppMessages {
  AppMessages._();

  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  /// Последнее показанное сообщение — чтобы не дублировать одинаковые
  /// снекбары при повторных попытках синхронизации.
  static String? _lastMessage;
  static DateTime? _lastShownAt;

  static void show(
    String text, {
    bool isError = false,
    SnackBarAction? action,
    bool dedupe = true,
  }) {
    final messenger = messengerKey.currentState;
    if (messenger == null) return;

    if (dedupe && _isDuplicate(text)) return;

    _lastMessage = text;
    _lastShownAt = DateTime.now();

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          backgroundColor: isError ? const Color(0xFFB71C1C) : null,
          action: action,
          duration: Duration(seconds: isError ? 6 : 3),
        ),
      );
  }

  static void showError(String text, {SnackBarAction? action}) =>
      show(text, isError: true, action: action);

  static void showInfo(String text) => show(text);

  static bool _isDuplicate(String text) {
    final shownAt = _lastShownAt;
    if (shownAt == null || _lastMessage != text) return false;
    // Одинаковый текст не чаще раза в 10 секунд.
    return DateTime.now().difference(shownAt) < const Duration(seconds: 10);
  }
}
