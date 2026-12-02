import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/tree/virtual_nodes.dart';

void main() {
  group('buildVirtualParents', () {
    test('человек без родителей получает две ячейки', () {
      final nodes = buildVirtualParents(
        generations: <int, int>{1: 0},
        parentsOf: const <int, List<int>>{},
      );

      expect(nodes, hasLength(2));
      expect(nodes.map((n) => n.role), containsAll(<VirtualParentRole>[
        VirtualParentRole.father,
        VirtualParentRole.mother,
      ]));
    });

    test('если известен один родитель — одна ячейка', () {
      final nodes = buildVirtualParents(
        generations: <int, int>{1: 0},
        parentsOf: <int, List<int>>{
          1: <int>[2],
        },
      );

      expect(nodes, hasLength(1));
      expect(nodes.single.role, VirtualParentRole.mother);
    });

    test('у людей с двумя родителями ячеек нет', () {
      final nodes = buildVirtualParents(
        generations: <int, int>{1: 1},
        parentsOf: <int, List<int>>{
          1: <int>[2, 3],
        },
      );

      expect(nodes, isEmpty);
    });

    test('ячейки только над верхним рядом', () {
      final nodes = buildVirtualParents(
        generations: <int, int>{1: 0, 2: 1},
        parentsOf: const <int, List<int>>{},
      );

      expect(nodes.every((n) => n.childId == 1), isTrue);
    });

    test('пустое дерево — без ячеек', () {
      expect(
        buildVirtualParents(
          generations: const <int, int>{},
          parentsOf: const <int, List<int>>{},
        ),
        isEmpty,
      );
    });
  });
}
