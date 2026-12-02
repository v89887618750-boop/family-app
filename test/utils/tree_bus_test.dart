import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/utils/tree_bus.dart';

void main() {
  group('busYFor', () {
    test('разные семьи получают разные шины', () {
      final first = busYFor(200, 0);
      final second = busYFor(200, 1);
      final third = busYFor(200, 2);

      expect(first, isNot(second));
      expect(second, isNot(third));
      expect(first, lessThan(second));
      expect(second, lessThan(third));
    });

    test('шина всегда ниже карточек родителей', () {
      expect(busYFor(200, 0), greaterThan(200));
      expect(busYFor(200, 5), greaterThan(200));
    });

    test('отрицательный индекс считается нулевым', () {
      expect(busYFor(100, -3), busYFor(100, 0));
    });
  });
}
