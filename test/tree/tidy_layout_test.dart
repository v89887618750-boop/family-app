import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/tree/tidy_layout.dart';

void main() {
  group('tidyX', () {
    test('родитель стоит по центру над детьми', () {
      final x = tidyX(
        gap: 20,
        nodes: const <TidyNode>[
          TidyNode(id: 1, generation: 0, width: 100, childIds: <int>[2, 3]),
          TidyNode(id: 2, generation: 1, width: 100),
          TidyNode(id: 3, generation: 1, width: 100),
        ],
      );

      final parentCenter = x[1]! + 50;
      final childrenCenter = ((x[2]! + 50) + (x[3]! + 50)) / 2;

      expect((parentCenter - childrenCenter).abs(), lessThan(1));
    });

    test('соседние блоки не наезжают друг на друга', () {
      final x = tidyX(
        gap: 20,
        nodes: const <TidyNode>[
          TidyNode(id: 1, generation: 0, width: 100, childIds: <int>[2]),
          TidyNode(id: 3, generation: 0, width: 100, childIds: <int>[4]),
          TidyNode(id: 2, generation: 1, width: 100),
          TidyNode(id: 4, generation: 1, width: 100),
        ],
      );

      expect(x[3]! - (x[1]! + 100), greaterThanOrEqualTo(19.9));
    });

    test('пара шире одиночной карточки и учитывается', () {
      final x = tidyX(
        gap: 20,
        nodes: const <TidyNode>[
          TidyNode(id: 1, generation: 0, width: 220, childIds: <int>[2, 3]),
          TidyNode(id: 2, generation: 1, width: 100),
          TidyNode(id: 3, generation: 1, width: 100),
        ],
      );

      final parentCenter = x[1]! + 110;
      final childrenCenter = ((x[2]! + 50) + (x[3]! + 50)) / 2;
      expect((parentCenter - childrenCenter).abs(), lessThan(1));
    });

    test('пустой граф — пустая карта', () {
      expect(tidyX(nodes: const <TidyNode>[], gap: 10), isEmpty);
    });
  });
}
