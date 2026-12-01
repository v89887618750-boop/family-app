import 'dart:convert';

/// Восстановление текста, который записали в UTF-8, а прочитали как
/// Windows-1251. Так выглядят строки вроде «РЎРµРјСЊСЏ» вместо «Семья».
///
/// Исправление намеренно строгое: строка меняется только если обратное
/// преобразование даёт корректный UTF-8 и в результате не остаётся мусора.
/// Поэтому обычные слова («Ремонт», «Работа», «Семья») не трогаются — их
/// байты не складываются в валидный UTF-8.
class EncodingFix {
  const EncodingFix._();

  /// Коды символов Windows-1251 для байтов 0x80–0xBF (по порядку).
  /// Таблица сверена с реальным декодером: байт 0x98 в кодировке не определён
  /// и отдаётся как управляющий U+0098, 0x99 — это ™, а не наоборот.
  static const List<int> _highCodes = <int>[
    0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021, // 80–87
    0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, 0x040B, 0x040F, // 88–8F
    0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, // 90–97
    0x0098, 0x2122, 0x0459, 0x203A, 0x045A, 0x045C, 0x045B, 0x045F, // 98–9F
    0x00A0, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7, // A0–A7
    0x0401, 0x00A9, 0x0404, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x0407, // A8–AF
    0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7, // B0–B7
    0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457, // B8–BF
  ];

  static final Map<int, int> _charToByte = _buildCharToByte();

  static Map<int, int> _buildCharToByte() {
    final map = <int, int>{};
    // ASCII — байт равен коду символа.
    for (var code = 0x20; code < 0x7F; code++) {
      map[code] = code;
    }
    // Кириллица А–я лежит в Windows-1251 подряд, начиная с 0xC0.
    for (var code = 0x0410; code <= 0x044F; code++) {
      map[code] = 0xC0 + (code - 0x0410);
    }
    // Спецсимволы и ё/Ё.
    for (var index = 0; index < _highCodes.length; index++) {
      final code = _highCodes[index];
      if (code == 0) continue;
      map[code] = 0x80 + index;
    }
    return map;
  }

  /// Признак «это может быть испорчено»: «Р» или «С» перед нелатинским
  /// символом — характерная пара испорченной кириллицы.
  static final RegExp _suspicious =
      RegExp(r'[\u0420\u0421][\u0080-\u00BF\u0402-\u045F]');

  static final RegExp _cyrillic = RegExp(r'[\u0410-\u044F]');

  /// Мусор, который не должен остаться после починки.
  static final RegExp _leftover =
      RegExp(r'[\u0080-\u00BF\u0402-\u040F\u0452-\u045F]');

  /// Возвращает исправленную строку или null, если строку трогать не нужно
  /// либо безопасно исправить нельзя.
  ///
  /// Проходов несколько: часть старых записей испорчена дважды (текст успел
  /// пройти перекодировку два раза), и одного прохода им не хватает.
  ///
  /// Проверка «не осталось ли мусора» делается только на финальном
  /// результате: после первого прохода двойного искажения в строке ещё
  /// законно остаются символы вроде «Ў», «Њ», «Џ» — это часть следующего шага,
  /// а не признак неудачи.
  static String? repair(String value) {
    var current = value;
    var changed = false;
    for (var pass = 0; pass < 3; pass++) {
      final next = _decodeOnce(current);
      if (next == null) break;
      current = next;
      changed = true;
    }

    if (!changed) return null;
    if (_leftover.hasMatch(current)) return null;
    if (!_cyrillic.hasMatch(current)) return null;
    return current;
  }

  /// Один проход: байты Windows-1251 → UTF-8. null — строку менять не нужно
  /// или она не складывается в корректный UTF-8.
  static String? _decodeOnce(String value) {
    if (value.isEmpty) return null;
    if (!_suspicious.hasMatch(value)) return null;

    final bytes = <int>[];
    for (final rune in value.runes) {
      final byte = _charToByte[rune];
      if (byte == null) return null;
      bytes.add(byte);
    }

    String fixed;
    try {
      fixed = utf8.decode(bytes);
    } on FormatException {
      return null;
    }

    if (fixed == value) return null;
    return fixed;
  }
}
