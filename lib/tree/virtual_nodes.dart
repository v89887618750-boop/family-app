/// Пустые ячейки для неизвестных предков.
///
/// Это не записи в базе: объект существует только между загрузкой данных
/// и отрисовкой. Как только у человека появляется настоящий родитель,
/// ячейка исчезает.
library;

/// Роль недостающего родителя.
enum VirtualParentRole { father, mother }

/// Одна пустая ячейка над конкретным человеком.
class VirtualParent {
  const VirtualParent({required this.childId, required this.role});

  final int childId;
  final VirtualParentRole role;

  /// Ключ для позиций и для AnimatedSwitcher.
  String get key => 'v-$childId-${role.name}';

  String get label =>
      role == VirtualParentRole.father ? 'Добавить отца' : 'Добавить мать';
}

/// Какие ячейки показать.
///
/// Правила:
///   * только для людей самого верхнего ряда — иначе пустые ячейки
///     появились бы над каждым, у кого почему-то не указан родитель;
///   * нет родителей — две ячейки, один родитель — одна;
///   * виртуальные ячейки не порождают новых виртуальных (глубина ограничена
///     самим фактом: следующий уровень появится, когда появится настоящий
///     человек).
List<VirtualParent> buildVirtualParents({
  required Map<int, int> generations,
  required Map<int, List<int>> parentsOf,
}) {
  if (generations.isEmpty) return const <VirtualParent>[];

  var top = generations.values.reduce((a, b) => a < b ? a : b);

  final result = <VirtualParent>[];
  for (final entry in generations.entries) {
    if (entry.value != top) continue;

    final known = parentsOf[entry.key]?.length ?? 0;
    if (known >= 2) continue;

    if (known == 0) {
      result.add(VirtualParent(
        childId: entry.key,
        role: VirtualParentRole.father,
      ));
    }
    result.add(VirtualParent(
      childId: entry.key,
      role: VirtualParentRole.mother,
    ));
  }

  return result;
}
