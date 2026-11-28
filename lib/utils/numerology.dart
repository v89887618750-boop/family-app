/// Нумерология: расчёты по дате рождения.
///
/// Всё считается локально, без интернета и без внешних библиотек.
/// Формулы классические: «квадрат Пифагора» (психоматрица) и число
/// жизненного пути (сумма цифр даты, приведённая к одной цифре).
library;

class NumerologyResult {
  const NumerologyResult({
    required this.birthDate,
        required this.lifePath,
    required this.birthdayNumber,
    required this.personalYear,
    required this.matrix,
    required this.matrixDigits,
    this.isMasterNumber = false,
  });

  final DateTime birthDate;

  /// Число жизненного пути (1–9, либо 11/22/33 — «мастер-числа»).
  final int lifePath;

  /// Число дня рождения (только день месяца, приведённый к цифре).
  final int birthdayNumber;

  /// Личный год — сумма дня и месяца рождения с текущим годом.
  final int personalYear;

  /// Психоматрица: сколько раз встречается каждая цифра 1–9.
  final Map<int, int> matrix;

  /// Цифры, из которых построена матрица (для показа «откуда взялось»).
  final String matrixDigits;

  /// Число жизненного пути оказалось мастер-числом (11/22/33).
  final bool isMasterNumber;

  int get filledCells => matrix.values.where((count) => count > 0).length;

  /// Самая сильная ячейка матрицы (по количеству повторов).
  int get strongestDigit {
    var bestDigit = 1;
    var bestCount = -1;
    for (var digit = 1; digit <= 9; digit++) {
      final count = matrix[digit] ?? 0;
      if (count > bestCount) {
        bestCount = count;
        bestDigit = digit;
      }
    }
    return bestDigit;
  }

  /// Самая слабая ячейка (ноль повторов).
  int get weakestDigit {
    var worstDigit = 1;
    var worstCount = 99;
    for (var digit = 1; digit <= 9; digit++) {
      final count = matrix[digit] ?? 0;
      if (count < worstCount) {
        worstCount = count;
        worstDigit = digit;
      }
    }
    return worstDigit;
  }
}

class Numerology {
  Numerology._();

  /// Сумма цифр числа (без приведения к одной цифре).
  static int digitSum(int value) {
    var rest = value.abs();
    var sum = 0;
    while (rest > 0) {
      sum += rest % 10;
      rest ~/= 10;
    }
    return sum;
  }

  static const Set<int> _masterNumbers = <int>{11, 22, 33};

  /// Приведение к одной цифре. Мастер-числа (11/22/33) сохраняются.
  static int reduce(int value, {bool keepMaster = false}) {
    var current = value.abs();
    while (current > 9) {
      if (keepMaster && _masterNumbers.contains(current)) return current;
      current = digitSum(current);
    }
    return current;
  }

  /// Полный расчёт по дате рождения.
  static NumerologyResult compute(DateTime birthDate) {
    final day = birthDate.day;
    final month = birthDate.month;
    final year = birthDate.year;

    final dayDigits = _digitsOf(day);
    final monthDigits = _digitsOf(month);
    final yearDigits = _digitsOf(year);

    // --- Квадрат Пифагора ---
    // 1-е рабочее число: сумма всех цифр даты.
    final first = _sumDigits(<int>[...dayDigits, ...monthDigits, ...yearDigits]);
    // 2-е: сумма цифр первого.
    final second = digitSum(first);
    // 3-е: первое минус удвоенная первая цифра дня.
    final third = first - 2 * dayDigits.first;
    // 4-е: сумма цифр третьего.
    final fourth = digitSum(third);

    final allDigits = <int>[
      ...dayDigits,
      ...monthDigits,
      ...yearDigits,
      ..._digitsOf(first),
      ..._digitsOf(second),
      ..._digitsOf(third),
      ..._digitsOf(fourth.abs()),
    ];

    final matrix = <int, int>{for (var i = 1; i <= 9; i++) i: 0};
    for (final digit in allDigits) {
      if (digit >= 1 && digit <= 9) {
        matrix[digit] = (matrix[digit] ?? 0) + 1;
      }
    }

    final lifePathRaw = first;
    final lifePath = reduce(lifePathRaw, keepMaster: true);

    final now = DateTime.now();
    final personalYearRaw = digitSum(day) + digitSum(month) + digitSum(now.year);
    final personalYear = reduce(personalYearRaw);

    return NumerologyResult(
      birthDate: birthDate,
      lifePath: lifePath,
      birthdayNumber: reduce(digitSum(day)),
      personalYear: personalYear,
      matrix: matrix,
      matrixDigits: allDigits.join(),
      isMasterNumber: _masterNumbers.contains(lifePath),
    );
  }

  static List<int> _digitsOf(int value) {
    final text = value.abs().toString();
    return text.split('').map(int.parse).toList();
  }

  static int _sumDigits(List<int> digits) =>
      digits.fold(0, (sum, digit) => sum + digit);

  // ---------------------------------------------------------------------------
  // Расшифровки
  // ---------------------------------------------------------------------------

  /// Название числа жизненного пути.
  static String lifePathTitle(int value) {
    switch (value) {
      case 1:
        return 'Лидер';
      case 2:
        return 'Дипломат';
      case 3:
        return 'Творец';
      case 4:
        return 'Строитель';
      case 5:
        return 'Искатель свободы';
      case 6:
        return 'Хранитель';
      case 7:
        return 'Мыслитель';
      case 8:
        return 'Управляющий';
      case 9:
        return 'Гуманист';
      case 11:
        return 'Вдохновитель';
      case 22:
        return 'Мастер-строитель';
      case 33:
        return 'Учитель';
      default:
        return 'Число $value';
    }
  }

  static String lifePathText(int value) {
    switch (value) {
      case 1:
        return 'Самостоятельность и воля. Вы задаёте направление и не любите '
            'ждать указаний. Сильная сторона — решительность, слабая — '
            'нетерпимость к чужому темпу.';
      case 2:
        return 'Чувствительность и умение договариваться. Вы чувствуете '
            'настроение людей и сглаживаете конфликты. Учитесь говорить «нет».';
      case 3:
        return 'Выражение себя: слово, творчество, общение. Вы заражаете '
            'идеями, но склонны распыляться — доводите начатое до конца.';
      case 4:
        return 'Порядок, надёжность, дело. Вы строите прочную основу, '
            'любите систему. Осторожнее с упрямством и жёсткостью.';
      case 5:
        return 'Свобода и движение. Вам тесно в рамках, вы быстро учитесь '
            'новому. Задача — не убегать от обязательств, а выбирать свои.';
      case 6:
        return 'Забота и ответственность за близких. Дом, семья, поддержка — '
            'ваша сила. Следите, чтобы забота не превращалась в контроль.';
      case 7:
        return 'Анализ, глубина, поиск смысла. Вам нужны тишина и время на '
            'размышления. Доверяйте и людям, а не только логике.';
      case 8:
        return 'Масштаб, управление, результат. Вы умеете держать ресурсы и '
            'брать ответственность. Баланс между властью и великодушием.';
      case 9:
        return 'Широта взглядов и служение. Вы видите картину целиком и '
            'помогаете другим. Учитесь не растворяться в чужих проблемах.';
      case 11:
        return 'Мастер-число: сильная интуиция и вдохновение. Вы чувствуете '
            'больше, чем говорите. Нужно учиться заземляться и отдыхать.';
      case 22:
        return 'Мастер-число: способность воплощать большие замыслы. '
            'Вы связываете мечту и практику. Не бойтесь масштаба.';
      case 33:
        return 'Мастер-число: учитель и целитель. Вы ведёте людей личным '
            'примером. Важно беречь себя, а не только других.';
      default:
        return 'Число $value несёт свою задачу — прислушивайтесь к себе.';
    }
  }

  /// Что означает цифра в психоматрице.
  static String matrixCellTitle(int digit) {
    switch (digit) {
      case 1:
        return 'Характер, воля';
      case 2:
        return 'Энергия';
      case 3:
        return 'Интерес, познание';
      case 4:
        return 'Здоровье';
      case 5:
        return 'Логика, интуиция';
      case 6:
        return 'Труд, быт';
      case 7:
        return 'Удача, талант';
      case 8:
        return 'Долг, ответственность';
      case 9:
        return 'Память, ум';
      default:
        return 'Ячейка $digit';
    }
  }

  /// Текст для конкретного количества повторов в ячейке.
  static String matrixCellText(int digit, int count) {
    if (count == 0) {
      return 'Качества мало — их стоит развивать сознательно.';
    }
    if (count == 1) {
      return 'Присутствует, но не ярко: проявляется по желанию.';
    }
    if (count == 2) {
      return 'Хорошо выражено: на это можно опираться.';
    }
    if (count == 3) {
      return 'Сильная сторона — может переходить в крайность.';
    }
    if (count == 4) {
      return 'Очень много: качество доминирует, важно держать баланс.';
    }
    return 'Максимум: качество задаёт характер, но требует осознанности.';
  }

  /// Стихия числа — для совместимости.
  static String elementOf(int value) {
    final reduced = reduce(value);
    if (reduced == 1 || reduced == 9) return 'Огонь';
    if (reduced == 2 || reduced == 7) return 'Вода';
    if (reduced == 3 || reduced == 5) return 'Воздух';
    return 'Земля';
  }

  /// Совместимость двух чисел жизненного пути.
  static Compatibility compatibility(int first, int second) {
    final a = reduce(first);
    final b = reduce(second);
    final elementA = elementOf(a);
    final elementB = elementOf(b);

    var level = 2; // 1 — непросто, 2 — средне, 3 — хорошо, 4 — отлично
    var text = '';

    if (a == b) {
      level = 4;
      text = 'Одно и то же число: вы понимаете друг друга без слов, '
          'но и слабые стороны у вас общие — их легко усилить вдвоём.';
    } else if (elementA == elementB) {
      level = 3;
      text = 'Одна стихия ($elementA): похожий ритм и ценности. '
          'Хорошо для быта и планов, но нужны новые впечатления.';
    } else if (_areSupportive(elementA, elementB)) {
      level = 4;
      text = 'Стихии $elementA и $elementB поддерживают друг друга: '
          'один даёт идею, другой — опору. Естественный союз.';
    } else if (_areTense(elementA, elementB)) {
      level = 1;
      text = 'Стихии $elementA и $elementB тянут в разные стороны. '
          'Союз возможен, но потребует договорённостей и уважения к темпу '
          'друг друга.';
    } else {
      level = 2;
      text = 'Стихии $elementA и $elementB разные: интересно, но нужно '
          'договариваться о правилах и не ждать одинаковых реакций.';
    }

    final numbersText = '${lifePathTitle(a)} ($a) и ${lifePathTitle(b)} ($b): '
        '${_pairHint(a, b)}';

    return Compatibility(
      score: level,
      title: _scoreTitle(level),
      text: text,
      numbersText: numbersText,
      elementsText: '$elementA + $elementB',
    );
  }

  static String _scoreTitle(int score) {
    switch (score) {
      case 4:
        return 'Отличная совместимость';
      case 3:
        return 'Хорошая совместимость';
      case 2:
        return 'Средняя совместимость';
      default:
        return 'Требует работы';
    }
  }

  static bool _areSupportive(String first, String second) {
    const pairs = <String>{
      'Огонь+Воздух',
      'Воздух+Огонь',
      'Земля+Вода',
      'Вода+Земля',
    };
    return pairs.contains('$first+$second');
  }

  static bool _areTense(String first, String second) {
    const pairs = <String>{
      'Огонь+Вода',
      'Вода+Огонь',
      'Воздух+Земля',
      'Земля+Воздух',
    };
    return pairs.contains('$first+$second');
  }

  static String _pairHint(int a, int b) {
    if (a == 1 && b == 2) return 'лидер и дипломат — классический тандем.';
    if (a == 1 && b == 8) return 'две сильные воли — важно делить решения.';
    if (a == 2 && b == 6) return 'забота и поддержка — тёплый союз.';
    if (a == 3 && b == 5) return 'два искателя — много движения и идей.';
    if (a == 4 && b == 8) return 'практичность и масштаб — крепкий быт.';
    if (a == 7 && b == 9) return 'глубина и широта — интересные разговоры.';
    if (a == 5 && b == 7) return 'свобода и уединение — нужен баланс.';
    return 'смотрите, что каждый приносит в союз — и договаривайтесь.';
  }
}

class Compatibility {
  const Compatibility({
    required this.score,
    required this.title,
    required this.text,
    required this.numbersText,
    required this.elementsText,
  });

  final int score;
  final String title;
  final String text;
  final String numbersText;
  final String elementsText;
}
