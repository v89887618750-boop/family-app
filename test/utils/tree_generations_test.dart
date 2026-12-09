import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/utils/tree_generations.dart';

void main() {
  group('computeGenerations', () {
    test('родитель всегда выше ребёнка', () {
      final levels = computeGenerations(
        ids: <int>[1, 2, 3],
        parentsOf: <int, List<int>>{
          2: <int>[1],
          3: <int>[2],
        },
        spouseOf: const <int, List<int>>{},
      );

      expect(levels[1], 0);
      expect(levels[2], 1);
      expect(levels[3], 2);
    });

    test('цепочка супругов не схлопывает древо в одну линию', () {
      // Супруг(а) ребёнка связывает всех в одну цепочку: если выравнивать
      // только по супругам, все окажутся в поколении 0.
      final levels = computeGenerations(
        ids: <int>[1, 2, 3, 4],
        parentsOf: <int, List<int>>{
          2: <int>[1],
          3: <int>[2],
        },
        spouseOf: <int, List<int>>{
          1: <int>[2],
          2: <int>[1, 3],
          3: <int>[2, 4],
          4: <int>[3],
        },
      );

      expect(levels[2], 1);
      expect(levels[3], greaterThan(levels[2]!));
      expect(levels.values.toSet().length, greaterThan(1));
    });
    test('супруги оказываются на одном уровне', () {
      final levels = computeGenerations(
        ids: <int>[1, 2, 3],
        parentsOf: <int, List<int>>{3: <int>[2]},
        spouseOf: <int, List<int>>{
          1: <int>[2],
          2: <int>[1],
        },
      );

      expect(levels[1], levels[2]);
      expect(levels[3], greaterThan(levels[2]!));
    });

    test('дети одного родителя на одном уровне', () {
      final levels = computeGenerations(
        ids: <int>[1, 2, 3],
        parentsOf: <int, List<int>>{
          2: <int>[1],
          3: <int>[1],
        },
        spouseOf: const <int, List<int>>{},
      );

      expect(levels[2], levels[3]);
      expect(levels[1], lessThan(levels[2]!));
    });

    test('не зацикливается на испорченных данных', () {
      final levels = computeGenerations(
        ids: <int>[1, 2],
        parentsOf: <int, List<int>>{
          1: <int>[2],
          2: <int>[1],
        },
        spouseOf: const <int, List<int>>{},
      );

      expect(levels.length, 2);
      expect(levels.values.every((level) => level >= 0 && level <= 2), isTrue);
    });

    test('пустой граф — пустая карта', () {
      expect(
        computeGenerations(
          ids: const <int>[],
          parentsOf: const <int, List<int>>{},
          spouseOf: const <int, List<int>>{},
        ),
        isEmpty,
      );
    });
  });
}
