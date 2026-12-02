/// Расчёт уровней поколений.
///
/// Инварианты:
///   * родитель всегда строго выше ребёнка (уровень меньше);
///   * супруги всегда на одном уровне: иначе пара «разъедется» по разным рядам
///     и линия брака пойдёт через полдерева.
///
/// Функция чистая и не зависит от Flutter — поэтому её поведение
/// проверяется юнит-тестами без виджетов.
library;

/// Считает уровень каждого человека.
///
/// [parentsOf] — ребёнок → родители, [spouseOf] — человек → партнёры.
Map<int, int> computeGenerations({
  required Iterable<int> ids,
  required Map<int, List<int>> parentsOf,
  required Map<int, List<int>> spouseOf,
}) {
  final generations = <int, int>{for (final id in ids) id: 0};
  if (generations.isEmpty) return generations;

  // Ограничение на число проходов: защита от циклов в данных
  // (например, если в базе ребёнок оказался родителем своего родителя).
  final iterations = generations.length + 3;

  for (var step = 0; step < iterations; step++) {
    var changed = false;

    // Родители опускают детей ниже себя.
    for (final entry in parentsOf.entries) {
      var maxParent = -1;
      for (final parentId in entry.value) {
        final level = generations[parentId] ?? 0;
        if (level > maxParent) maxParent = level;
      }
      final current = generations[entry.key] ?? 0;
      if (maxParent >= 0 && current < maxParent + 1) {
        generations[entry.key] = maxParent + 1;
        changed = true;
      }
    }

    // Супруги выравниваются по самому глубокому из пары.
    for (final entry in spouseOf.entries) {
      var maxLevel = 0;
      for (final id in <int>[entry.key, ...entry.value]) {
        final level = generations[id] ?? 0;
        if (level > maxLevel) maxLevel = level;
      }
      for (final id in <int>[entry.key, ...entry.value]) {
        if ((generations[id] ?? 0) != maxLevel) {
          generations[id] = maxLevel;
          changed = true;
        }
      }
    }

    if (!changed) break;
  }

  // Страховка: значения не должны уехать в бесконечность из-за цикла.
  final limit = generations.length;
  for (final id in generations.keys.toList()) {
    if ((generations[id] ?? 0) > limit) generations[id] = 0;
  }

  return generations;
}
