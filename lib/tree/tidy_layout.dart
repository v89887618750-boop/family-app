/// Иерархическая укладка ряда: родители по центру над своими детьми.
///
/// Это упрощённый Tidy Tree: ряды уже упорядочены барицентром, здесь
/// вычисляются X так, чтобы блок супругов стоял по центру над блоком детей,
/// а соседние блоки не наезжали друг на друга.
library;

/// Блок дерева: один человек или супружеская пара (стоят рядом).
class TidyNode {
  const TidyNode({
    required this.id,
    required this.generation,
    required this.width,
    this.childIds = const <int>[],
  });

  final int id;
  final int generation;

  /// Ширина блока: для пары — две карточки с зазором между ними.
  final double width;

  /// Блоки детей (следующее колено).
  final List<int> childIds;
}

/// Возвращает X левого края каждого блока.
Map<int, double> tidyX({
  required List<TidyNode> nodes,
  required double gap,
  int passes = 4,
}) {
  if (nodes.isEmpty) return <int, double>{};

  final byId = <int, TidyNode>{for (final node in nodes) node.id: node};
  final rows = <int, List<int>>{};
  for (final node in nodes) {
    rows.putIfAbsent(node.generation, () => <int>[]).add(node.id);
  }

  final generations = rows.keys.toList()..sort();
  final x = <int, double>{};

  // Стартовая раскладка: подряд в порядке ряда.
  for (final generation in generations) {
    var cursor = 0.0;
    for (final id in rows[generation]!) {
      x[id] = cursor;
      cursor += byId[id]!.width + gap;
    }
  }

  void separate(int generation) {
    final row = rows[generation]!;
    row.sort((a, b) => x[a]!.compareTo(x[b]!));
    for (var index = 1; index < row.length; index++) {
      final previous = byId[row[index - 1]]!;
      final current = byId[row[index]]!;
      final minimum = x[previous.id]! + previous.width + gap;
      if (x[current.id]! < minimum) x[current.id] = minimum;
    }
  }

  for (var pass = 0; pass < passes; pass++) {
    // Снизу вверх: блок встаёт по центру своих детей.
    for (final generation in generations.reversed) {
      for (final id in rows[generation]!) {
        final node = byId[id]!;
        if (node.childIds.isEmpty) continue;

        final centers = <double>[];
        for (final childId in node.childIds) {
          final child = byId[childId];
          if (child == null) continue;
          centers.add(x[childId]! + child.width / 2);
        }
        if (centers.isEmpty) continue;

        final mean = centers.reduce((a, b) => a + b) / centers.length;
        x[id] = mean - node.width / 2;
      }
      separate(generation);
    }
  }

  // Нормализуем: самый левый блок начинается с нуля.
  final minimum = x.values.reduce((a, b) => a < b ? a : b);
  if (minimum != 0) {
    for (final id in x.keys.toList()) {
      x[id] = x[id]! - minimum;
    }
  }

  return x;
}
