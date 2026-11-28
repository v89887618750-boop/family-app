import 'package:flutter/foundation.dart';

/// Счётчик изменений данных.
///
/// Экраны подписываются на него и перезагружают свои списки, когда данные
/// поменялись «за их спиной»: пришла автосинхронизация из облака или профиль
/// отредактировали на другом экране.
class AppEvents {
  AppEvents._();

  static final ValueNotifier<int> dataVersion = ValueNotifier<int>(0);

  /// Сообщить всем экранам, что данные изменились.
  static void dataChanged() {
    dataVersion.value = dataVersion.value + 1;
  }
}
