/// Знаки зодиака и словарь для перевода структурных данных CosmyDay.
///
/// Сервис отдаёт тексты только на английском, но позиции планет, фазы Луны
/// и знаки — это конечный словарь, поэтому их подписываем по-русски сами.
class ZodiacSign {
  const ZodiacSign({
    required this.key,
    required this.ru,
    required this.emoji,
  });

  /// Ключ в API: `leo`.
  final String key;

  /// Русское название: «Лев».
  final String ru;

  final String emoji;
}

const List<ZodiacSign> zodiacSigns = <ZodiacSign>[
  ZodiacSign(key: 'aries', ru: 'Овен', emoji: '♈'),
  ZodiacSign(key: 'taurus', ru: 'Телец', emoji: '♉'),
  ZodiacSign(key: 'gemini', ru: 'Близнецы', emoji: '♊'),
  ZodiacSign(key: 'cancer', ru: 'Рак', emoji: '♋'),
  ZodiacSign(key: 'leo', ru: 'Лев', emoji: '♌'),
  ZodiacSign(key: 'virgo', ru: 'Дева', emoji: '♍'),
  ZodiacSign(key: 'libra', ru: 'Весы', emoji: '♎'),
  ZodiacSign(key: 'scorpio', ru: 'Скорпион', emoji: '♏'),
  ZodiacSign(key: 'sagittarius', ru: 'Стрелец', emoji: '♐'),
  ZodiacSign(key: 'capricorn', ru: 'Козерог', emoji: '♑'),
  ZodiacSign(key: 'aquarius', ru: 'Водолей', emoji: '♒'),
  ZodiacSign(key: 'pisces', ru: 'Рыбы', emoji: '♓'),
];

/// Границы знаков: день месяца, с которого начинается знак.
const List<({int month, int day, String key})> _boundaries = [
  (month: 1, day: 20, key: 'aquarius'),
  (month: 2, day: 19, key: 'pisces'),
  (month: 3, day: 21, key: 'aries'),
  (month: 4, day: 20, key: 'taurus'),
  (month: 5, day: 21, key: 'gemini'),
  (month: 6, day: 21, key: 'cancer'),
  (month: 7, day: 23, key: 'leo'),
  (month: 8, day: 23, key: 'virgo'),
  (month: 9, day: 23, key: 'libra'),
  (month: 10, day: 23, key: 'scorpio'),
  (month: 11, day: 22, key: 'sagittarius'),
  (month: 12, day: 22, key: 'capricorn'),
];

/// Знак по дате рождения. null — если дата не разобралась.
ZodiacSign? signForDate(DateTime? date) {
  if (date == null) return null;

  // Идём с конца: если день меньше границы месяца — знак предыдущий.
  var key = 'capricorn';
  for (final boundary in _boundaries) {
    if (date.month > boundary.month ||
        (date.month == boundary.month && date.day >= boundary.day)) {
      key = boundary.key;
    }
  }
  // Для января до 20-го цикл не сработал — остаётся Козерог, и это верно.
  return zodiacSigns.firstWhere((sign) => sign.key == key);
}

/// Английский ключ из API (`Cancer`) → русское название.
String signRu(String? english) {
  final key = (english ?? '').trim().toLowerCase();
  for (final sign in zodiacSigns) {
    if (sign.key == key) return sign.ru;
  }
  return english ?? '';
}

/// Названия планет для блока «Небо сегодня».
String planetRu(String key) {
  const names = <String, String>{
    'sun': 'Солнце',
    'moon': 'Луна',
    'mercury': 'Меркурий',
    'venus': 'Венера',
    'mars': 'Марс',
    'jupiter': 'Юпитер',
    'saturn': 'Сатурн',
    'uranus': 'Уран',
    'neptune': 'Нептун',
    'pluto': 'Плутон',
  };
  return names[key.toLowerCase()] ?? key;
}

/// Фазы Луны.
String moonPhaseRu(String? key) {
  switch ((key ?? '').toLowerCase()) {
    case 'new_moon':
      return 'Новолуние';
    case 'waxing_crescent':
      return 'Растущий серп';
    case 'first_quarter':
      return 'Первая четверть';
    case 'waxing_gibbous':
      return 'Растущая Луна';
    case 'full_moon':
      return 'Полнолуние';
    case 'waning_gibbous':
      return 'Убывающая Луна';
    case 'last_quarter':
      return 'Последняя четверть';
    case 'waning_crescent':
      return 'Убывающий серп';
    default:
      return '';
  }
}
