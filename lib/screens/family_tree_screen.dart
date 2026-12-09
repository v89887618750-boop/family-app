import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../utils/app_events.dart';
import 'family_screen.dart';
import '../tree/tidy_layout.dart';
import '../tree/virtual_nodes.dart';
import '../utils/app_settings.dart';
import '../utils/person_utils.dart';
import '../utils/tree_bus.dart';
import '../utils/tree_generations.dart';
import 'gifts_screen.dart';

/// Кем приходится новый человек тому, чей узел нажали.
enum _RelativeKind { child, spouse, parent, godparent }

/// Фамильное древо: узлы-родственники раскладываются по поколениям,
/// связи рисуются через CustomPaint, зум и сдвиг — InteractiveViewer.
///
/// Связи берутся из таблицы `relations`:
///   * `father` / `mother` — `a_id` родитель `b_id`;
///   * `spouse` — `a_id` и `b_id` супруги.
class FamilyTreeScreen extends StatefulWidget {
  const FamilyTreeScreen({super.key});

  @override
  State<FamilyTreeScreen> createState() => _FamilyTreeScreenState();
}

/// Узел дерева.
class _TreePerson {
  _TreePerson({
    required this.id,
    required this.fullName,
    required this.relation,
    required this.photoPath,
    required this.birthDate,
    this.deathDate,
    this.syncId,
  });

  final int id;
  final String fullName;
  final String relation;
  final String? photoPath;
  final String? birthDate;

  /// Идентификатор для сверки с «кто я на этом устройстве».
  final String? syncId;

  /// Дата смерти: если заполнена — человек в древе помечается как ушедший.
  final String? deathDate;

  bool get isDeceased => deathDate != null && deathDate!.isNotEmpty;

  int generation = 0;
}

/// Связь между узлами.
class _TreeLink {
  _TreeLink({required this.fromId, required this.toId, required this.type});

  final int fromId;
  final int toId;
  final String type;

  bool get isSpouse => type == 'spouse' || type == 'ex_spouse';

  /// Бывший супруг(а): рисуется пунктиром — брак был, но расторгнут.
  bool get isFormerSpouse => type == 'ex_spouse';

  /// Неродной ребёнок (падчерица, приёмный): линия светлее и тоньше.
  bool get isStepParent => type == 'parent_step';

  bool get isGodparent => type == 'godfather' || type == 'godmother';
}

/// Шина детей одного союза.
///
/// Без неё все линии «родитель → ребёнок» шли на одной высоте и сливались
/// в общую горизонталь: дети разных семей выглядели родными братьями.
class _FamilyBus {
  _FamilyBus({
    required this.children,
    required this.junctionX,
    required this.parentBottom,
    required this.bottomY,
  });

  /// Дети союза с признаком «неродной».
  final List<({int childId, bool step})> children;

  /// Середина между партнёрами: отсюда идёт ствол вниз.
  final double junctionX;

  /// Низ карточек партнёров.
  final double parentBottom;

  /// Своя высота горизонтальной шины у каждой семьи.
  final double bottomY;
}

/// Готовая раскладка дерева.
class _TreeLayout {
  _TreeLayout({
    required this.persons,
    required this.links,
    required this.positions,
    required this.width,
    required this.height,
    required this.siblings,
    required this.partners,
    required this.children,
    required this.buses,
    required this.virtuals,
    required this.virtualPositions,
  });

  final List<_TreePerson> persons;
  final List<_TreeLink> links;
  final Map<int, Offset> positions;
  final double width;
  final double height;

  /// Братья и сёстры по общим родителям — для карточки человека.
  final Map<int, List<String>> siblings;

  /// Партнёры человека с пометкой о типе союза.
  final Map<int, List<String>> partners;

  /// Дети человека по всем его союзам.
  final Map<int, List<String>> children;

  /// Шины детей по союзам: у каждой семьи своя высота.
  final List<_FamilyBus> buses;

  /// Пустые ячейки «Добавить отца/мать» над верхним рядом.
  final List<VirtualParent> virtuals;

  /// Координаты пустых ячеек по их ключу.
  final Map<String, Offset> virtualPositions;
}

/// Образец линии в легенде: сплошной или пунктирный.
///
/// Пунктир нужен там, где и на холсте связь пунктирная: бывшие супруги
/// и крёстные. Иначе легенда обещает одно, а дерево рисует другое.
class _LegendLine extends StatelessWidget {
  const _LegendLine({super.key, required this.color, this.dashed = false});

  final Color color;
  final bool dashed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 14,
      height: 2,
      child: dashed
          ? CustomPaint(painter: _DashedLineSample(color))
          : ColoredBox(color: color),
    );
  }
}

class _DashedLineSample extends CustomPainter {
  _DashedLineSample(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;

    const dash = 3.0;
    const gap = 2.0;
    var x = 0.0;
    while (x < size.width) {
      final end = (x + dash) > size.width ? size.width : x + dash;
      canvas.drawLine(
        Offset(x, size.height / 2),
        Offset(end, size.height / 2),
        paint,
      );
      x = end + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _DashedLineSample oldDelegate) =>
      oldDelegate.color != color;
}

/// Короткая вспышка конфетти поверх экрана после добавления человека.
class _ConfettiBurst extends StatefulWidget {
  const _ConfettiBurst({required this.onDone});

  final VoidCallback onDone;

  @override
  State<_ConfettiBurst> createState() => _ConfettiBurstState();
}

class _ConfettiBurstState extends State<_ConfettiBurst>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1500),
  );

  late final List<_ConfettiParticle> _particles;

  @override
  void initState() {
    super.initState();
    final random = math.Random();
    const palette = <Color>[
      Colors.teal,
      Colors.orange,
      Colors.pinkAccent,
      Colors.amber,
      Colors.purpleAccent,
    ];

    _particles = List<_ConfettiParticle>.generate(40, (index) {
      return _ConfettiParticle(
        x: random.nextDouble(),
        delay: random.nextDouble() * 0.4,
        speed: 0.5 + random.nextDouble() * 0.7,
        size: 4 + random.nextDouble() * 5,
        drift: (random.nextDouble() - 0.5) * 0.25,
        color: palette[random.nextInt(palette.length)],
      );
    });

    _controller.forward().whenComplete(widget.onDone);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) => CustomPaint(
          painter: _ConfettiPainter(
            particles: _particles,
            progress: _controller.value,
          ),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _ConfettiParticle {
  const _ConfettiParticle({
    required this.x,
    required this.delay,
    required this.speed,
    required this.size,
    required this.drift,
    required this.color,
  });

  final double x;
  final double delay;
  final double speed;
  final double size;
  final double drift;
  final Color color;
}

class _ConfettiPainter extends CustomPainter {
  _ConfettiPainter({required this.particles, required this.progress});

  final List<_ConfettiParticle> particles;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();

    for (final particle in particles) {
      final span = 1 - particle.delay;
      if (span <= 0) continue;

      final local = ((progress - particle.delay) / span).clamp(0.0, 1.0);
      if (local <= 0) continue;

      final x = size.width * (particle.x + particle.drift * local);
      final y = size.height * (local * particle.speed) - 20;
      if (y > size.height) continue;

      paint.color = particle.color.withOpacity(1 - local * 0.7);
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(local * 6 + particle.drift);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset.zero,
            width: particle.size,
            height: particle.size * 0.6,
          ),
          const Radius.circular(1),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

/// Пунктирная рамка пустой ячейки.
class _DashedBorderPainter extends CustomPainter {
  _DashedBorderPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(1, 1, size.width - 2, size.height - 2),
      const Radius.circular(12),
    );
    final path = Path()..addRRect(rect);

    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final next = math.min(distance + 7, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + 5;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorderPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _FamilyTreeScreenState extends State<FamilyTreeScreen>
    with SingleTickerProviderStateMixin {
  static const double _nodeWidth = 132;
  static const double _nodeHeight = 128;
  static const double _gapX = 24;
  static const double _rowHeight = 210;
  static const double _padding = 48;

  bool _loading = true;
  _TreeLayout? _layout;

  /// Управляет зумом и сдвигом холста дерева.
  final TransformationController _transform = TransformationController();

  /// Одна анимация появления на весь экран: узлы проявляются волнами
  /// по поколениям, а не одновременно.
  late final AnimationController _entrance = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  /// Дерево подгоняется под экран один раз за загрузку: иначе оно
  /// открывалось в масштабе 1:1, и на телефоне был виден только угол.
  bool _fitted = false;

  /// Кто из семьи — владелец этого телефона. Локальная метка, не синхронизируется.
  String? _mySyncId;

  /// Размер видимой области: нужен, чтобы центрировать дерево на найденном.
  Size? _viewport;

  /// Когда холст в последний раз двигали или масштабировали.
  /// После жеста короткие тапы по узлам игнорируются — иначе зум
  /// открывает карточку человека, на который никто не нажимал.
  DateTime? _lastTransformAt;

  /// Кого выбрали для боковой панели (широкий экран).
  int? _selectedId;

  /// Показывать ли пустые ячейки (переключатель в настройках).
  bool _showEmptyCells = true;

  /// Карточка, на которую сейчас нажали (пружинка).
  int? _pressedId;

  /// Узел, к которому перескочили поиском: подсвечивается и гаснет.
  int? _highlightId;
  Timer? _highlightTimer;

  void _onNodeTap(_TreePerson person) {
    final last = _lastTransformAt;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(milliseconds: 250)) {
      return;
    }
    if (MediaQuery.of(context).size.width >= 720) {
      setState(() => _selectedId = person.id);
      return;
    }
    _showPersonSheet(person);
  }

  @override
  void initState() {
    super.initState();
    _loadTree();
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _entrance.dispose();
    _transform.dispose();
    super.dispose();
  }

  /// Подгоняет всё дерево под размер экрана — один раз за загрузку.
  ///
  /// Без этого InteractiveViewer открывался в масштабе 1:1, и на телефоне
  /// был виден только левый верхний угол: со стороны это выглядит как
  /// «дерево обрезано и уехало за край».
  void _scheduleFit(Size viewport, _TreeLayout layout) {
    _viewport = viewport;
    if (_fitted || layout.width <= 0 || layout.height <= 0) return;
    if (viewport.width <= 0 || viewport.height <= 0) return;
    _fitted = true;

    // Минимальный масштаб InteractiveViewer — 0.3: если подгонка попросит
    // меньше, виджет всё равно прижмёт к 0.3, и дерево «уедет» за правый
    // край. Поэтому ограничиваем и центрируем так, чтобы левый край был виден.
    final fitted = math.min(
      math.min(viewport.width / layout.width, viewport.height / layout.height),
      1.0,
    );
    final scale = math.max(0.3, fitted);
    final dx = math.max(0.0, (viewport.width - layout.width * scale) / 2);
    final dy = math.max(0.0, (viewport.height - layout.height * scale) / 2);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _transform.value = Matrix4.identity()
        ..translate(dx, dy)
        ..scale(scale);
    });
  }

  /// Ставит найденного человека в центр экрана.
  void _centerOn(int id) {
    final layout = _layout;
    final position = layout?.positions[id];
    final viewport = _viewport;
    if (layout == null || position == null) return;
    if (viewport == null || viewport.isEmpty) return;

    // Оставляем текущий масштаб, но не даём узлу стать нечитаемо мелким.
    final current = _transform.value.getMaxScaleOnAxis();
    final scale = current < 0.6 ? 0.6 : (current > 1.4 ? 1.4 : current);
    final centerX = position.dx + _nodeWidth / 2;
    final centerY = position.dy + _nodeHeight / 2;

    _transform.value = Matrix4.identity()
      ..translate(
        viewport.width / 2 - scale * centerX,
        viewport.height / 2 - scale * centerY,
      )
      ..scale(scale);

    // Короткая вспышка: видно, куда именно перескочил экран.
    if (mounted) setState(() => _highlightId = id);
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) setState(() => _highlightId = null);
    });
  }

  /// Поиск по имени или году рождения с переходом к найденному.
  Future<void> _searchPerson() async {
    final layout = _layout;
    if (layout == null || layout.persons.isEmpty) return;

    final controller = TextEditingController();
    final picked = await showDialog<int>(
      context: context,
      builder: (dialogContext) {
        var query = '';
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final needle = query.trim().toLowerCase();
            final matches = layout.persons.where((person) {
              if (needle.isEmpty) return true;
              final year =
                  parseFlexibleDate(person.birthDate)?.year.toString() ?? '';
              return person.fullName.toLowerCase().contains(needle) ||
                  year.contains(needle);
            }).take(60).toList();

            return AlertDialog(
              title: const Text('Поиск по древу'),
              content: SizedBox(
                width: double.maxFinite,
                height: 380,
                child: Column(
                  children: [
                    TextField(
                      controller: controller,
                      autofocus: true,
                      decoration: const InputDecoration(
                        hintText: 'Имя или год рождения',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (value) => setDialogState(() => query = value),
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: matches.isEmpty
                          ? const Center(child: Text('Никого не нашли'))
                          : ListView.builder(
                              itemCount: matches.length,
                              itemBuilder: (context, index) {
                                final person = matches[index];
                                final subtitle = <String>[
                                  if (person.relation.isNotEmpty)
                                    person.relation,
                                  if (person.birthDate != null &&
                                      person.birthDate!.isNotEmpty)
                                    person.birthDate!,
                                ].join(' · ');
                                return ListTile(
                                  dense: true,
                                  title: Text(person.fullName),
                                  subtitle:
                                      subtitle.isEmpty ? null : Text(subtitle),
                                  onTap: () =>
                                      Navigator.pop(dialogContext, person.id),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Закрыть'),
                ),
              ],
            );
          },
        );
      },
    );

    if (picked != null) _centerOn(picked);
  }

  Future<void> _loadTree() async {
    // После обновления данных дерево подгоняется под экран заново.
    _fitted = false;
    _showEmptyCells = await AppSettings.showEmptyCells();
    if (!_loading) {
      setState(() => _loading = true);
    }

    final db = await DatabaseHelper.instance.database;
    final memberRows = await db.rawQuery('''
      SELECT fm.*, b.date AS bday_date, b.death_date AS death_date
      FROM family_members fm
      LEFT JOIN birthdays b ON fm.birthday_id = b.id
      ORDER BY fm.id ASC
    ''');
    final relationRows = await db.query('relations');
    final familyRows = await db.query('families');
    final childRows = await db.query('family_children');
    final myId = await AppSettings.myMemberSyncId();

    if (!mounted) return;
    setState(() {
      _mySyncId = myId;
      _layout = _buildLayout(
        memberRows,
        relationRows,
        familyRows,
        childRows,
        includeVirtuals: _showEmptyCells,
      );
      _loading = false;
    });

    // Волна появления: каждый раз после перестроения дерева.
    _entrance.forward(from: 0);
  }

  _TreeLayout _buildLayout(
    List<Map<String, dynamic>> memberRows,
    List<Map<String, dynamic>> relationRows,
    List<Map<String, dynamic>> familyRows,
    List<Map<String, dynamic>> childRows, {
    bool includeVirtuals = true,
  }) {
    final persons = <_TreePerson>[];
    final byId = <int, _TreePerson>{};

    for (final row in memberRows) {
      final id = row['id'] as int?;
      if (id == null) continue;

      final person = _TreePerson(
        id: id,
        fullName: (row['name'] as String?) ?? '',
        relation: (row['relation'] as String?) ?? '',
        photoPath: row['photo_path'] as String?,
        birthDate: row['bday_date'] as String?,
        deathDate: row['death_date'] as String?,
        syncId: row['sync_id'] as String?,
      );
      persons.add(person);
      byId[id] = person;
    }

    if (persons.isEmpty) {
      return _TreeLayout(
        persons: persons,
        links: <_TreeLink>[],
        positions: <int, Offset>{},
        width: 0,
        height: 0,
        siblings: <int, List<String>>{},
        partners: <int, List<String>>{},
        children: <int, List<String>>{},
        buses: const <_FamilyBus>[],
        virtuals: const <VirtualParent>[],
        virtualPositions: const <String, Offset>{},
      );
    }

    final links = <_TreeLink>[];
    final parentsOf = <int, List<int>>{};
    final spouseOf = <int, List<int>>{};

    // Родители и супруги теперь берутся из союзов: ребёнок принадлежит
    // семье, а не отдельному родителю (идея из Gramps, код наш).
    // Отношение к каждому партнёру своё: ребёнок может быть родным для одного
    // и приёмным для другого (падчерица отчима — родная дочь матери).
    final childrenByFamily =
        <int, List<({int id, String relToA, String relToB})>>{};
    for (final row in childRows) {
      final familyId = row['family_id'] as int?;
      final childId = row['child_id'] as int?;
      if (familyId == null || childId == null) continue;
      if (!byId.containsKey(childId)) continue;

      final fallback = (row['relation_type'] as String?) ?? 'birth';
      childrenByFamily.putIfAbsent(familyId, () => []).add((
        id: childId,
        relToA: (row['relation_to_a'] as String?) ?? fallback,
        relToB: (row['relation_to_b'] as String?) ?? fallback,
      ));
    }

    // Союзы одной и той же пары могут дублироваться (например, «женаты»
    // и «разведены» после правки партнёра). Сводим их в один: иначе дерево
    // рисует две шины и две линии, а в шторке супруг и дети повторяются.
    final unions = <String, ({
      int? a,
      int? b,
      bool divorced,
      String start,
      List<int> familyIds,
    })>{};

    for (final row in familyRows) {
      final familyId = row['id'] as int?;
      if (familyId == null) continue;

      final a = row['partner_a_id'] as int?;
      final b = row['partner_b_id'] as int?;
      if (a == null && b == null) continue;

      final key = (a == null || b == null)
          ? 'one:${a ?? b}'
          : 'pair:${a < b ? a : b}-${a < b ? b : a}';
      final divorced = (row['type'] as String?) == 'divorced';
      final start = ((row['start_date'] as String?) ?? '').trim();

      final existing = unions[key];
      if (existing == null) {
        unions[key] = (
          a: a,
          b: b,
          divorced: divorced,
          start: start,
          familyIds: <int>[familyId],
        );
      } else {
        unions[key] = (
          a: existing.a,
          b: existing.b,
          divorced: existing.divorced || divorced,
          start: existing.start.isEmpty ? start : existing.start,
          familyIds: <int>[...existing.familyIds, familyId],
        );
      }
    }

    // Шины детей: ключ союза → дети с признаком «неродной».
    final busDraft = <String, List<({int childId, bool step})>>{};
    final unionKids = <String, List<({int childId, bool step})>>{};
    final unionPartners = <String, ({int? a, int? b})>{};

    for (final entry in unions.entries) {
      final aId = entry.value.a;
      final bId = entry.value.b;

      if (aId != null &&
          bId != null &&
          byId.containsKey(aId) &&
          byId.containsKey(bId)) {
        links.add(_TreeLink(
          fromId: aId,
          toId: bId,
          type: entry.value.divorced ? 'ex_spouse' : 'spouse',
        ));
        spouseOf.putIfAbsent(aId, () => <int>[]).add(bId);
        spouseOf.putIfAbsent(bId, () => <int>[]).add(aId);
      }

      // Дети союза: строки из всех продублированных family_id.
      final kids = <int, ({int id, String relToA, String relToB})>{};
      for (final familyId in entry.value.familyIds) {
        for (final child in childrenByFamily[familyId] ??
            const <({int id, String relToA, String relToB})>[]) {
          kids[child.id] = child;
        }
      }

      // Дети рисуются не отдельными линиями, а через шину союза:
      // у каждой семьи своя высота, иначе горизонтали разных семей
      // сливаются в одну общую линию.
      final busKids = <({int childId, bool step})>[];
      for (final child in kids.values) {
        final relations = <String>[
          if (aId != null && aId != child.id) child.relToA,
          if (bId != null && bId != child.id) child.relToB,
        ];

        var attached = false;
        for (final parentId in <int?>[aId, bId]) {
          if (parentId == null || !byId.containsKey(parentId)) continue;
          if (parentId == child.id) continue;
          parentsOf.putIfAbsent(child.id, () => <int>[]).add(parentId);
          attached = true;
        }
        if (!attached) continue;

        final isStep = relations.isNotEmpty &&
            relations.every((r) => r == 'step' || r == 'foster');
        busKids.add((childId: child.id, step: isStep));
      }

      if (busKids.isNotEmpty) unionKids[entry.key] = busKids;
    }

    // Каждый ребёнок рисуется только на одной шине. Иначе союз
    // «Владимир + Татьяна» и одиночный союз «Владимир» дают две шины
    // на одних и тех же детей, и линии двоятся.
    final claimed = <int>{};
    final orderedUnionKeys = unions.keys.toList()
      ..sort((first, second) {
        final firstPair = unions[first]!.b != null ? 0 : 1;
        final secondPair = unions[second]!.b != null ? 0 : 1;
        return firstPair.compareTo(secondPair);
      });

    for (final key in orderedUnionKeys) {
      final kids = unionKids[key];
      if (kids == null) continue;

      final unique = <({int childId, bool step})>[];
      for (final child in kids) {
        if (claimed.contains(child.childId)) continue;
        claimed.add(child.childId);
        unique.add(child);
      }
      if (unique.isEmpty) continue;

      busDraft[key] = unique;
      unionPartners[key] = (a: unions[key]!.a, b: unions[key]!.b);
    }

    // Крёстные остаются в старой таблице: к союзам они не относятся.
    for (final row in relationRows) {
      final aId = row['a_id'] as int?;
      final bId = row['b_id'] as int?;
      final type = row['type'] as String?;
      if (aId == null || bId == null || type == null) continue;
      if (!byId.containsKey(aId) || !byId.containsKey(bId)) continue;

      if (type == 'godfather' || type == 'godmother') {
        links.add(_TreeLink(fromId: aId, toId: bId, type: type));
        // Крёстные на схеме стоят на поколение выше ребёнка,
        // как и родители — иначе линия ушла бы вбок через все ряды.
        parentsOf.putIfAbsent(bId, () => <int>[]).add(aId);
      }
    }

    // --- Поколения: чистая функция с юнит-тестами (tree_generations.dart) ---
    final generations = computeGenerations(
      ids: persons.map((person) => person.id),
      parentsOf: parentsOf,
      spouseOf: spouseOf,
    );

    for (final person in persons) {
      person.generation = generations[person.id] ?? 0;
    }

    // --- Группы супругов, чтобы в ряду они стояли рядом (union-find) ---
    final groupParent = <int, int>{for (final person in persons) person.id: person.id};

    int findRoot(int id) {
      var current = id;
      var guard = 0;
      while (guard++ < 1000) {
        final parent = groupParent[current];
        if (parent == null || parent == current) return current;
        current = parent;
      }
      return current;
    }

    void unite(int first, int second) {
      final rootFirst = findRoot(first);
      final rootSecond = findRoot(second);
      if (rootFirst != rootSecond) groupParent[rootSecond] = rootFirst;
    }

    for (final link in links) {
      if (link.isSpouse) unite(link.fromId, link.toId);
    }

    final byGeneration = <int, List<_TreePerson>>{};
    for (final person in persons) {
      byGeneration.putIfAbsent(person.generation, () => <_TreePerson>[]).add(person);
    }

    // Исходный порядок: супруги рядом (у них общий корень), дальше по id.
    for (final row in byGeneration.values) {
      row.sort((first, second) {
        final rootFirst = findRoot(first.id);
        final rootSecond = findRoot(second.id);
        if (rootFirst != rootSecond) return rootFirst.compareTo(rootSecond);
        return first.id.compareTo(second.id);
      });
    }

    // --- Порядок внутри поколения: дети под своими родителями ---
    //
    // Раньше ряд шёл просто по id, и линия от родителя к ребёнку пересекала
    // весь ряд. Несколько проходов сверху вниз ставят человека под средним
    // положением его родителей (метод барицентра). Супругов двигаем группой,
    // иначе пара разъезжается по разным краям ряда.
    final generationKeys = byGeneration.keys.toList()..sort();
    final indexInRow = <int, Map<int, int>>{
      for (final generation in generationKeys)
        generation: <int, int>{
          for (var i = 0; i < byGeneration[generation]!.length; i++)
            byGeneration[generation]![i].id: i,
        },
    };

    for (var pass = 0; pass < 3; pass++) {
      for (final generation in generationKeys.skip(1)) {
        final row = byGeneration[generation]!;

        final barycenter = <int, double>{};
        for (var index = 0; index < row.length; index++) {
          final person = row[index];
          final parentIndexes = <double>[];
          for (final parentId in parentsOf[person.id] ?? const <int>[]) {
            final parentGeneration = generations[parentId];
            if (parentGeneration == null || parentGeneration == generation) {
              continue;
            }
            final position = indexInRow[parentGeneration]?[parentId];
            if (position != null) parentIndexes.add(position.toDouble());
          }
          barycenter[person.id] = parentIndexes.isEmpty
              ? index.toDouble()
              : parentIndexes.reduce((a, b) => a + b) / parentIndexes.length;
        }

        final clusters = <int, List<_TreePerson>>{};
        for (final person in row) {
          clusters.putIfAbsent(findRoot(person.id), () => <_TreePerson>[]).add(person);
        }

        double clusterScore(int root) {
          final members = clusters[root]!;
          final total = members
              .map((person) => barycenter[person.id] ?? 0.0)
              .reduce((a, b) => a + b);
          return total / members.length;
        }

        final roots = clusters.keys.toList()
          ..sort((a, b) {
            final byScore = clusterScore(a).compareTo(clusterScore(b));
            if (byScore != 0) return byScore;
            return a.compareTo(b);
          });

        byGeneration[generation] = <_TreePerson>[
          for (final root in roots) ...clusters[root]!,
        ];
        indexInRow[generation] = <int, int>{
          for (var i = 0; i < byGeneration[generation]!.length; i++)
            byGeneration[generation]![i].id: i,
        };
      }
    }

    // --- Блоки (одиночка или пара) и иерархическая укладка ---
    //
    // Блок супругов встаёт по центру над блоком своих детей, а не просто
    // «следующим по порядку»: так линии не тянутся через полдерева.
    final unitOf = <int, int>{};
    final unitMembers = <int, List<int>>{};
    var nextUnit = 0;

    for (final generation in generationKeys) {
      int? currentUnit;
      int? currentRoot;
      for (final person in byGeneration[generation]!) {
        final root = findRoot(person.id);
        if (currentUnit == null || root != currentRoot) {
          currentUnit = nextUnit++;
          currentRoot = root;
        }
        unitOf[person.id] = currentUnit;
        unitMembers.putIfAbsent(currentUnit, () => <int>[]).add(person.id);
      }
    }

    final unitChildren = <int, Set<int>>{};
    for (final entry in parentsOf.entries) {
      final childUnit = unitOf[entry.key];
      if (childUnit == null) continue;
      for (final parentId in entry.value) {
        final parentUnit = unitOf[parentId];
        if (parentUnit == null || parentUnit == childUnit) continue;
        unitChildren.putIfAbsent(parentUnit, () => <int>{}).add(childUnit);
      }
    }

    final unitGeneration = <int, int>{};
    final tidyNodes = <TidyNode>[];
    for (final entry in unitMembers.entries) {
      final first = byId[entry.value.first];
      if (first == null) continue;
      unitGeneration[entry.key] = first.generation;
      tidyNodes.add(TidyNode(
        id: entry.key,
        generation: first.generation,
        width: entry.value.length * _nodeWidth +
            (entry.value.length - 1) * _gapX,
        childIds: (unitChildren[entry.key] ?? const <int>{}).toList(),
      ));
    }

    final tidy = tidyX(nodes: tidyNodes, gap: _gapX, passes: 4);

    // --- Координаты узлов ---
    final positions = <int, Offset>{};
    var maxGeneration = 0;
    var contentWidth = 0.0;

    for (final entry in unitMembers.entries) {
      final unitX = tidy[entry.key];
      if (unitX == null) continue;

      final members = entry.value;
      final generation = unitGeneration[entry.key] ?? 0;
      if (generation > maxGeneration) maxGeneration = generation;

      for (var index = 0; index < members.length; index++) {
        positions[members[index]] = Offset(
          _padding + unitX + index * (_nodeWidth + _gapX),
          _padding + generation * _rowHeight,
        );
      }

      final right = unitX +
          members.length * _nodeWidth +
          (members.length - 1) * _gapX;
      if (right > contentWidth) contentWidth = right;
    }

    var width = _padding * 2 + contentWidth;
    var height = _padding * 2 + maxGeneration * _rowHeight + _nodeHeight;
    // Пустые ячейки над верхним рядом: если они есть, всё дерево
    // опускается на ряд вниз, а ячейки занимают освободившееся место.
    final virtuals = includeVirtuals
        ? buildVirtualParents(
            generations: generations,
            parentsOf: parentsOf,
          )
        : const <VirtualParent>[];
    final virtualPositions = <String, Offset>{};
    if (virtuals.isNotEmpty) {
      for (final id in positions.keys.toList()) {
        positions[id] = positions[id]! + const Offset(0, _rowHeight);
      }
      height += _rowHeight;

      for (final virtual in virtuals) {
        final childPosition = positions[virtual.childId];
        if (childPosition == null) continue;
        final shift = virtual.role == VirtualParentRole.father
            ? -(_nodeWidth + _gapX) / 2
            : (_nodeWidth + _gapX) / 2;
        virtualPositions[virtual.key] = Offset(
          math.max(_padding / 2, childPosition.dx + shift),
          childPosition.dy - _rowHeight,
        );
      }

      // Ячейки не должны вставать друг на друга: у пары супругов «мать
      // одного» и «отец другого» иначе попадают в одну точку и текст двоится.
      final ordered = virtualPositions.entries.toList()
        ..sort((a, b) => a.value.dx.compareTo(b.value.dx));
      var cursor = _padding / 2;
      for (final entry in ordered) {
        final x = math.max(entry.value.dx, cursor);
        virtualPositions[entry.key] = Offset(x, entry.value.dy);
        cursor = x + _nodeWidth + _gapX;
      }

      final rightmost = virtualPositions.values
          .map((position) => position.dx + _nodeWidth)
          .fold<double>(0, (a, b) => a > b ? a : b);
      if (rightmost + _padding > width) width = rightmost + _padding;
    }

    // Братья и сёстры: люди, у которых есть общий родитель с этим человеком.
    final childrenOf = <int, List<int>>{};
    for (final entry in parentsOf.entries) {
      for (final parentId in entry.value) {
        childrenOf.putIfAbsent(parentId, () => <int>[]).add(entry.key);
      }
    }
    final siblings = <int, List<String>>{};
    for (final person in persons) {
      final ids = <int>{};
      for (final parentId in parentsOf[person.id] ?? const <int>[]) {
        ids.addAll(childrenOf[parentId] ?? const <int>[]);
      }
      ids.remove(person.id);
      if (ids.isEmpty) continue;
      final names = <String>[
        for (final id in ids) (byId[id]?.fullName ?? '').trim(),
      ]..removeWhere((name) => name.isEmpty);
      if (names.isNotEmpty) {
        names.sort();
        siblings[person.id] = names;
      }
    }

    // Партнёры и дети — для карточки человека: так видны множественные браки.
    final partnerEntries =
        <int, List<({String name, bool former, String start})>>{};
    final childrenMap = <int, List<String>>{};
    for (final entry in unions.entries) {
      final aId = entry.value.a;
      final bId = entry.value.b;
      final divorced = entry.value.divorced;
      final start = entry.value.start;

      String nameOf(int? id) => (byId[id]?.fullName ?? '').trim();

      if (aId != null && bId != null) {
        final aName = nameOf(aId);
        final bName = nameOf(bId);
        if (aName.isNotEmpty && bName.isNotEmpty) {
          partnerEntries
              .putIfAbsent(aId, () => [])
              .add((name: bName, former: divorced, start: start));
          partnerEntries
              .putIfAbsent(bId, () => [])
              .add((name: aName, former: divorced, start: start));
        }
      }

      final kids = <int, ({int id, String relToA, String relToB})>{};
      for (final familyId in entry.value.familyIds) {
        for (final child in childrenByFamily[familyId] ??
            const <({int id, String relToA, String relToB})>[]) {
          kids[child.id] = child;
        }
      }

      for (final child in kids.values) {
        final childName = nameOf(child.id);
        if (childName.isEmpty) continue;
        for (final parentId in <int?>[aId, bId]) {
          if (parentId == null) continue;
          childrenMap.putIfAbsent(parentId, () => <String>[]).add(childName);
        }
      }
    }

    // Порядок супругов: текущие, затем бывшие; внутри — по дате начала союза.
    final partnersMap = <int, List<String>>{};
    partnerEntries.forEach((id, couples) {
      couples.sort((a, b) {
        if (a.former != b.former) return a.former ? 1 : -1;
        if (a.start != b.start) {
          if (a.start.isEmpty) return 1;
          if (b.start.isEmpty) return -1;
          return a.start.compareTo(b.start);
        }
        return a.name.compareTo(b.name);
      });
      partnersMap[id] = <String>[
        for (final couple in couples)
          couple.former ? '${couple.name} (бывш.)' : couple.name,
      ];
    });

    // Собираем шины: под каждой парой своя горизонталь на своей высоте.
    final drafts = <_FamilyBus>[];
    for (final entry in busDraft.entries) {
      final kids = entry.value;
      if (kids.isEmpty) continue;

      final partners = unionPartners[entry.key];
      final partnerIds = <int>[
        if (partners?.a != null) partners!.a!,
        if (partners?.b != null) partners!.b!,
      ].where(byId.containsKey).toList();
      if (partnerIds.isEmpty) continue;

      final partnerPositions = <Offset>[
        for (final id in partnerIds)
          if (positions[id] != null) positions[id]!,
      ];
      if (partnerPositions.isEmpty) continue;

      final junctionX = partnerPositions
              .map((p) => p.dx + _nodeWidth / 2)
              .reduce((a, b) => a + b) /
          partnerPositions.length;
      final parentBottom = partnerPositions
          .map((p) => p.dy + _nodeHeight)
          .reduce((a, b) => a > b ? a : b);

      drafts.add(_FamilyBus(
        children: kids,
        junctionX: junctionX,
        parentBottom: parentBottom,
        bottomY: 0,
      ));
    }

    // Слева направо: у первой семьи шина выше, у следующей — ниже.
    drafts.sort((a, b) => a.junctionX.compareTo(b.junctionX));
    final buses = <_FamilyBus>[];
    final rowCounters = <double, int>{};
    for (final draft in drafts) {
      final index = rowCounters[draft.parentBottom] ?? 0;
      rowCounters[draft.parentBottom] = index + 1;
      buses.add(_FamilyBus(
        children: draft.children,
        junctionX: draft.junctionX,
        parentBottom: draft.parentBottom,
        bottomY: busYFor(draft.parentBottom, index),
      ));
    }

    return _TreeLayout(
      persons: persons,
      links: links,
      positions: positions,
      width: width,
      height: height,
      siblings: siblings,
      partners: partnersMap,
      children: childrenMap,
      buses: buses,
      virtuals: virtuals,
      virtualPositions: virtualPositions,
    );
  }

  void _showPersonSheet(_TreePerson person) {
    final birthDate = parseFlexibleDate(person.birthDate);
    final age = ageText(person.birthDate);
    final nextBirthday = nextBirthdayText(person.birthDate);
    final memorial = lifespanText(person.birthDate, person.deathDate);
    final siblings = _layout?.siblings[person.id] ?? const <String>[];
    final partners = _layout?.partners[person.id] ?? const <String>[];
    final children = _layout?.children[person.id] ?? const <String>[];

    showModalBottomSheet(
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (person.photoPath != null &&
                  File(person.photoPath!).existsSync())
                CircleAvatar(
                  radius: 40,
                  backgroundImage: FileImage(File(person.photoPath!)),
                )
              else
                CircleAvatar(
                  radius: 40,
                  backgroundColor: Colors.teal.shade100,
                  child: Text(
                    person.fullName.isEmpty
                        ? '?'
                        : person.fullName[0].toUpperCase(),
                    style: const TextStyle(fontSize: 24, color: Colors.teal),
                  ),
                ),
              const SizedBox(height: 12),
              Text(
                person.fullName,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: person.isDeceased ? Colors.grey.shade700 : null,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                person.relation,
                style: const TextStyle(
                  color: Colors.teal,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (siblings.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Братья и сёстры: ${siblings.join(', ')}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13),
                ),
              ],
              if (partners.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Супруги: ${partners.join(', ')}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13),
                ),
              ],
              if (children.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  'Дети: ${children.join(', ')}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13),
                ),
              ],
              if (birthDate != null) ...[
                const SizedBox(height: 8),
                Text(
                  '🎂 ${formatShortDate(birthDate)}',
                  style: const TextStyle(fontSize: 15),
                ),
                if (person.isDeceased && memorial.isNotEmpty)
                  Text(
                    memorial,
                    style: const TextStyle(
                      fontSize: 14,
                      color: Colors.brown,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                else ...[
                  if (age.isNotEmpty)
                    Text(
                      'Возраст: $age',
                      style: const TextStyle(color: Colors.grey),
                    ),
                  if (nextBirthday.isNotEmpty)
                    Text(
                      nextBirthday,
                      style: const TextStyle(fontSize: 12, color: Colors.teal),
                    ),
                ],
              ],
              const SizedBox(height: 16),
              ElevatedButton.icon(
                icon: const Icon(Icons.card_giftcard),
                label: Text('Wishlist: ${shortName(person.fullName)}'),
                onPressed: () {
                  Navigator.pop(sheetContext);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (context) => GiftsScreen(
                        filterForWhom: person.fullName,
                        avatarPath: person.photoPath,
                      ),
                    ),
                  );
                },
              ),
              const SizedBox(height: 12),
              const Divider(),
              const Text(
                'Добавить родственника',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.center,
                children: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.child_care, size: 18),
                    label: const Text('Ребёнка'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _addRelative(person, _RelativeKind.child);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.favorite_border, size: 18),
                    label: const Text('Супруга(у)'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _addRelative(person, _RelativeKind.spouse);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.arrow_upward, size: 18),
                    label: const Text('Родителя'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _addRelative(person, _RelativeKind.parent);
                    },
                  ),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.water_drop, size: 18),
                    label: const Text('Крёстного(ую)'),
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      _addRelative(person, _RelativeKind.godparent);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Диалог добавления родственника из древа: сразу с правильной связью.
  Future<void> _addRelative(_TreePerson anchor, _RelativeKind kind) async {
    final surnameController = TextEditingController();
    final nameController = TextEditingController();

    // Значения по умолчанию заданы сразу: ветки switch ниже их только меняют,
    // так что переменные точно инициализированы.
    List<String> relationOptions = <String>['Сын', 'Дочь'];
    String relation = 'Сын';

    switch (kind) {
      case _RelativeKind.child:
        relationOptions = <String>['Сын', 'Дочь'];
        relation = 'Сын';
        break;
      case _RelativeKind.spouse:
        relationOptions = <String>['Муж', 'Жена'];
        relation = 'Жена';
        break;
      case _RelativeKind.parent:
        relationOptions = <String>['Отец', 'Мать'];
        relation = 'Отец';
        break;
      case _RelativeKind.godparent:
        relationOptions = <String>['Крёстный отец', 'Крёстная мать'];
        relation = 'Крёстный отец';
        break;
    }

    int? day;
    int? month;
    int? year;

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          const border = OutlineInputBorder();

          return AlertDialog(
            title: Text('Добавить ${_kindTitle(kind)} для ${shortName(anchor.fullName)}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: surnameController,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Фамилия',
                            border: border,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: nameController,
                          textCapitalization: TextCapitalization.words,
                          decoration: const InputDecoration(
                            labelText: 'Имя',
                            border: border,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: relation,
                    decoration: const InputDecoration(
                      labelText: 'Родство',
                      border: border,
                    ),
                    items: relationOptions
                        .map((r) => DropdownMenuItem(value: r, child: Text(r)))
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => relation = value);
                      }
                    },
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Дата рождения (можно пропустить)',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<int>(
                          value: day,
                          decoration: const InputDecoration(
                            labelText: 'День',
                            border: border,
                          ),
                          items: List.generate(31, (i) => i + 1)
                              .map((d) => DropdownMenuItem(
                                    value: d,
                                    child: Text('$d'),
                                  ))
                              .toList(),
                          onChanged: (value) =>
                              setDialogState(() => day = value),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<int>(
                          value: month,
                          decoration: const InputDecoration(
                            labelText: 'Месяц',
                            border: border,
                          ),
                          items: List.generate(12, (i) => i + 1)
                              .map((m) => DropdownMenuItem(
                                    value: m,
                                    child: Text('$m'),
                                  ))
                              .toList(),
                          onChanged: (value) =>
                              setDialogState(() => month = value),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<int>(
                          value: year,
                          decoration: const InputDecoration(
                            labelText: 'Год',
                            border: border,
                          ),
                          items: List.generate(
                            100,
                            (i) => DateTime.now().year - i,
                          )
                              .map((y) => DropdownMenuItem(
                                    value: y,
                                    child: Text('$y'),
                                  ))
                              .toList(),
                          onChanged: (value) =>
                              setDialogState(() => year = value),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Добавить'),
              ),
            ],
          );
        },
      ),
    );

    if (saved != true) return;

    final surname = surnameController.text.trim();
    final name = nameController.text.trim();
    if (surname.isEmpty && name.isEmpty) return;

    final fullName = [surname, name].where((p) => p.isNotEmpty).join(' ');
    String? dateStr;
    if (day != null && month != null && year != null) {
      dateStr = storageDate(DateTime(year!, month!, day!));
    }

    try {
      final db = await DatabaseHelper.instance.database;

      // Не создаём двойника: если человек с таким именем уже есть, предлагаем
      // использовать существующую запись. Иначе в древе появляются два
      // одинаковых узла — ровно то, что видно как «это один и тот же человек».
      final twinId = await _findSamePerson(fullName, dateStr);
      if (twinId != null && mounted) {
        final reuse = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Такой человек уже есть'),
            content: Text(
              '«$fullName» уже есть в семье. Использовать существующую '
              'запись вместо создания новой?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Создать нового'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Использовать'),
              ),
            ],
          ),
        );

        if (reuse == true) {
          await _linkRelative(db, anchor, twinId, kind, relation);
          AppEvents.dataChanged();
          await _loadTree();
          _celebrate();
          return;
        }
      }

      int? birthdayId;
      if (dateStr != null) {
        birthdayId = await db.insert('birthdays', {
          'name': fullName,
          'date': dateStr,
          'category': 'Семья',
          'remind_days': 1,
        });
      }

      final newId = await db.insert('family_members', {
        'name': fullName,
        'relation': relation,
        'birthday_id': birthdayId,
      });

      await _linkRelative(db, anchor, newId, kind, relation);

      AppEvents.dataChanged();
      await _loadTree();
      _celebrate();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Ошибка добавления: $e')),
        );
      }
    }
  }

  /// Спрашивает, использовать ли уже существующего тёзку.
  ///
  /// Возвращает его id, если пользователь согласился, иначе null.
  Future<int?> _askReuseTwin(String fullName, String? date) async {
    final twinId = await _findSamePerson(fullName, date);
    if (twinId == null || !mounted) return null;

    final reuse = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Такой человек уже есть'),
        content: Text(
          '«$fullName» уже есть в семье. Использовать существующую '
          'запись вместо создания новой?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Создать нового'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Использовать'),
          ),
        ],
      ),
    );

    return reuse == true ? twinId : null;
  }

  /// Ищет уже существующего человека с тем же именем (и датой, если она есть).
  ///
  /// Дата сравнивается только когда она указана у обеих записей: пустая дата
  /// не должна мешать найти тёзку.
  Future<int?> _findSamePerson(String fullName, String? date) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(
      'SELECT m.id AS id, b.date AS bdate FROM family_members m '
      'LEFT JOIN birthdays b ON b.id = m.birthday_id '
      'WHERE lower(trim(m.name)) = ? LIMIT 5',
      <Object?>[fullName.trim().toLowerCase()],
    );
    if (rows.isEmpty) return null;

    if (date == null) return rows.first['id'] as int;

    for (final row in rows) {
      final stored = row['bdate'] as String?;
      if (stored == null || stored == date) return row['id'] as int;
    }
    return null;
  }

  /// Записывает связи между новым человеком и тем, чей узел нажали.
  Future<void> _linkRelative(
    Database db,
    _TreePerson anchor,
    int newId,
    _RelativeKind kind,
    String newRelation,
  ) async {
    switch (kind) {
      case _RelativeKind.child:
        // Новый человек — ребёнок: у него есть родитель (этот узел),
        // а если у узла есть супруг(а) — и второй родитель.
        final parentType =
            genderOfRelation(anchor.relation) == 'f' ? 'mother' : 'father';
        await db.insert('relations', {
          'a_id': anchor.id,
          'b_id': newId,
          'type': parentType,
        });

        final spouses = await db.query(
          'relations',
          where: "type = 'spouse' AND (a_id = ? OR b_id = ?)",
          whereArgs: [anchor.id, anchor.id],
        );
        if (spouses.isNotEmpty) {
          final row = spouses.first;
          final aId = row['a_id'] as int?;
          final bId = row['b_id'] as int?;
          final spouseId = aId == anchor.id ? bId : aId;
          if (spouseId != null && spouseId != anchor.id) {
            final otherType = parentType == 'father' ? 'mother' : 'father';
            await db.insert('relations', {
              'a_id': spouseId,
              'b_id': newId,
              'type': otherType,
            });
          }
        }
        break;

      case _RelativeKind.spouse:
        await db.insert('relations', {
          'a_id': anchor.id,
          'b_id': newId,
          'type': 'spouse',
        });
        break;

      case _RelativeKind.parent:
        // Ветки switch в Dart делят одну область видимости, поэтому имя
        // переменной отличается от ветки child выше.
        final newParentType = newRelation == 'Мать' ? 'mother' : 'father';
        await db.insert('relations', {
          'a_id': newId,
          'b_id': anchor.id,
          'type': newParentType,
        });
        break;

      case _RelativeKind.godparent:
        final godType =
            newRelation == 'Крёстная мать' ? 'godmother' : 'godfather';
        await db.insert('relations', {
          'a_id': newId,
          'b_id': anchor.id,
          'type': godType,
        });
        break;
    }
  }

  static String _kindTitle(_RelativeKind kind) {
    if (kind == _RelativeKind.child) return 'ребёнка';
    if (kind == _RelativeKind.spouse) return 'супруга(у)';
    if (kind == _RelativeKind.godparent) return 'крёстного(ую)';
    return 'родителя';
  }

  /// Каскадное появление: чем ниже поколение, тем позже проявляется узел.
  ///
  /// Анимация одна на экран — отдельные контроллеры на каждый узел
  /// перегрузили бы процессор при 50+ карточках.
  Widget _buildAnimatedNode(_TreePerson person) {
    final start = (person.generation * 0.15).clamp(0.0, 0.6);
    final animation = CurvedAnimation(
      parent: _entrance,
      curve: Interval(start, 1, curve: Curves.easeOut),
    );

    return FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.85, end: 1).animate(animation),
        child: _buildNode(person),
      ),
    );
  }

  Widget _buildNode(_TreePerson person) {
    final displayName = shortName(person.fullName);
    final label = displayName.isEmpty ? person.fullName : displayName;
    final age = ageText(person.birthDate);
    final hasPhoto =
        person.photoPath != null && File(person.photoPath!).existsSync();

    final myId = _mySyncId;
    final isMe = myId != null && myId.isNotEmpty && person.syncId == myId;

    // Ушедшие люди показываются приглушённо, с крестом и без возраста.
    final deceased = person.isDeceased;
    final birthYear = parseFlexibleDate(person.birthDate)?.year;
    final deathYear = parseFlexibleDate(person.deathDate)?.year;

    final pressed = _pressedId == person.id;
    final highlighted = _highlightId == person.id;
    final selected = _selectedId == person.id;

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onLongPress: () => _openNodeMenu(person),
      onTapDown: (_) => setState(() => _pressedId = person.id),
      onTapCancel: () => setState(() => _pressedId = null),
      onTap: () {
        setState(() => _pressedId = null);
        _onNodeTap(person);
      },
      child: AnimatedScale(
        // Пружинка при нажатии: карточка слегка проседает и возвращается.
        scale: pressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: Card(
          clipBehavior: Clip.antiAlias,
          elevation: deceased ? 0 : 2,
          // В тёмной теме светло-серая карточка ушедшего выглядела белым пятном.
          color: deceased
              ? (Theme.of(context).brightness == Brightness.dark
                  ? Colors.grey.shade800
                  : Colors.grey.shade200)
              : null,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: highlighted
                ? const BorderSide(color: Colors.teal, width: 3)
                : selected
                    ? BorderSide(
                        color: Colors.teal.withOpacity(0.7),
                        width: 2,
                      )
                    : deceased
                        ? BorderSide(color: Colors.grey.shade400, width: 1)
                        : BorderSide.none,
          ),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (hasPhoto)
                CircleAvatar(
                  radius: 18,
                  backgroundImage: FileImage(File(person.photoPath!)),
                )
              else
                CircleAvatar(
                  radius: 18,
                  backgroundColor:
                      deceased ? Colors.grey.shade400 : Colors.teal.shade100,
                  child: Text(
                    label.isEmpty ? '?' : label[0].toUpperCase(),
                    style: TextStyle(
                      color: deceased ? Colors.white : Colors.teal,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                deceased ? '† $label' : label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: deceased ? Colors.grey.shade700 : null,
                ),
              ),
              if (isMe)
                const Text(
                  'это вы',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: Colors.teal,
                    fontWeight: FontWeight.bold,
                  ),
                )
              else if (person.relation.isNotEmpty)
                Text(
                  person.relation,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: Colors.grey),
                ),
              if (deceased)
                Text(
                  birthYear != null && deathYear != null
                      ? '$birthYear — $deathYear'
                      : (deathYear != null ? '† $deathYear' : ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: Colors.brown.shade400),
                )
              else if (age.isNotEmpty)
                Text(
                  age,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: Colors.teal),
                ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  /// Короткое конфетти после успешного добавления родственника.
  void _celebrate() {
    if (!mounted) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _ConfettiBurst(onDone: () => entry.remove()),
    );
    overlay.insert(entry);
  }

  /// Форма добавления родителя прямо из пустой ячейки.
  ///
  /// Тип связи уже выбран, остаётся ввести имя. Человек пишется в базу,
  /// дерево перестраивается, камера остаётся на новом узле, а над ним
  /// сразу появляются подсказки для следующего колена.
  Future<void> _openAddParent(VirtualParent virtual) async {
    _TreePerson? child;
    for (final person in _layout?.persons ?? const <_TreePerson>[]) {
      if (person.id == virtual.childId) {
        child = person;
        break;
      }
    }
    if (child == null) return;

    final isFather = virtual.role == VirtualParentRole.father;
    final controller = TextEditingController();
    final childName = shortName(child.fullName);

    final name = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(
          left: 24,
          right: 24,
          top: 24,
          bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isFather ? 'Добавить отца' : 'Добавить мать',
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Для $childName',
              style: const TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Имя и фамилия',
                border: OutlineInputBorder(),
              ),
              onSubmitted: (value) =>
                  Navigator.of(sheetContext).pop(value.trim()),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () =>
                    Navigator.of(sheetContext).pop(controller.text.trim()),
                child: const Text('Сохранить'),
              ),
            ),
          ],
        ),
      ),
    );

    final trimmed = (name ?? '').trim();
    if (trimmed.isEmpty) return;

    final db = await DatabaseHelper.instance.database;
    final twin = await _askReuseTwin(trimmed, null);
    final newId = twin ??
        await db.insert('family_members', <String, dynamic>{
          'name': trimmed,
          'relation': isFather ? 'Отец' : 'Мать',
        });

    // Если у ребёнка уже есть союз с одним родителем — дополняем его,
    // иначе создаём новый союз с единственным партнёром.
    int? targetFamily;
    final childLinks = await db.query(
      'family_children',
      where: 'child_id = ?',
      whereArgs: <Object?>[virtual.childId],
    );
    for (final link in childLinks) {
      final families = await db.query(
        'families',
        where: 'id = ?',
        whereArgs: <Object?>[link['family_id']],
        limit: 1,
      );
      if (families.isEmpty) continue;
      final row = families.first;
      if (row['partner_a_id'] == null || row['partner_b_id'] == null) {
        targetFamily = row['id'] as int;
        await db.update(
          'families',
          <String, dynamic>{
            if (row['partner_a_id'] == null)
              'partner_a_id': newId
            else
              'partner_b_id': newId,
          },
          where: 'id = ?',
          whereArgs: <Object?>[row['id']],
        );
        break;
      }
    }

    if (targetFamily == null) {
      final familyId = await db.insert('families', <String, dynamic>{
        'partner_a_id': newId,
        'type': 'married',
      });
      await db.insert('family_children', <String, dynamic>{
        'family_id': familyId,
        'child_id': virtual.childId,
        'relation_type': 'birth',
        'relation_to_a': 'birth',
        'relation_to_b': 'birth',
      });
    }

    AppEvents.dataChanged();
    await _loadTree();
    if (!mounted) return;
    _centerOn(newId);
    _celebrate();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Колено открыто! Продолжайте в том же духе.'),
      ),
    );
  }

  /// Контекстное меню по долгому нажатию: добавить родственника или открыть
  /// профиль, не уходя с экрана дерева.
  Future<void> _openNodeMenu(_TreePerson person) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(
                shortName(person.fullName),
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text('Добавить родственника'),
            ),
            ListTile(
              leading: const Icon(Icons.arrow_upward),
              title: const Text('Добавить родителя'),
              onTap: () => Navigator.of(sheetContext).pop('parent'),
            ),
            ListTile(
              leading: const Icon(Icons.favorite_border),
              title: const Text('Добавить супруга'),
              onTap: () => Navigator.of(sheetContext).pop('spouse'),
            ),
            ListTile(
              leading: const Icon(Icons.arrow_downward),
              title: const Text('Добавить ребёнка'),
              onTap: () => Navigator.of(sheetContext).pop('child'),
            ),
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('Редактировать профиль'),
              onTap: () => Navigator.of(sheetContext).pop('edit'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || choice == null) return;
    if (choice == 'edit') {
      // Ведём в редактор профиля, а не в карточку просмотра: оттуда
      // можно исправить дату рождения или указать дату смерти.
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => FamilyScreen(openMemberId: person.id),
        ),
      );
      return;
    }

    final kind = choice == 'parent'
        ? _RelativeKind.parent
        : (choice == 'spouse' ? _RelativeKind.spouse : _RelativeKind.child);
    await _addRelative(person, kind);
  }

  /// Пустая ячейка: пунктирная карточка «Добавить отца/мать».
  ///
  /// Нажатие открывает карточку ребёнка — там уже есть кнопка «Родителя»,
  /// поэтому отдельная форма не нужна и поведение остаётся привычным.
  Widget _buildVirtualCard(VirtualParent virtual) {
    _TreePerson? child;
    for (final person in _layout?.persons ?? const <_TreePerson>[]) {
      if (person.id == virtual.childId) {
        child = person;
        break;
      }
    }

    final childName = child == null ? '' : shortName(child.fullName);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => _openAddParent(virtual),
      child: CustomPaint(
        painter: _DashedBorderPainter(
          color: Colors.teal.withOpacity(0.55),
        ),
        child: Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor.withOpacity(0.45),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.person_add_alt_1,
                color: Colors.teal.withOpacity(0.7),
                size: 22,
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Text(
                  virtual.label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ),
              if (childName.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(
                    'для $childName',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10,
                      color: Colors.teal.withOpacity(0.7),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHint({
    required IconData icon,
    required String title,
    required String text,
  }) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: Colors.teal.shade200),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLegend() {
    return const Card(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 14,
                  height: 2,
                  child: ColoredBox(color: Color(0xFF80CBC4)),
                ),
                SizedBox(width: 6),
                Text('родитель → ребёнок', style: TextStyle(fontSize: 11)),
              ],
            ),
            SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 14,
                  height: 2,
                  child: ColoredBox(color: Color(0xFFF06292)),
                ),
                SizedBox(width: 6),
                Text('супруг(а)', style: TextStyle(fontSize: 11)),
              ],
            ),
            SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _LegendLine(
                  color: Color(0xFFF8BBD0),
                  dashed: true,
                ),
                SizedBox(width: 6),
                Text('бывший(ая) супруг(а)', style: TextStyle(fontSize: 11)),              ],
            ),
            SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 14,
                  height: 2,
                  child: ColoredBox(color: Color(0xFFB2DFDB)),
                ),
                SizedBox(width: 6),
                Text('неродной ребёнок', style: TextStyle(fontSize: 11)),
              ],
            ),
            SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _LegendLine(
                  color: Color(0xFF9575CD),
                  dashed: true,
                ),
                SizedBox(width: 6),
                Text('крёстный(ая)', style: TextStyle(fontSize: 11)),
              ],
            ),
            SizedBox(height: 4),
            Text(
              'щипок — зум, перетаскивание — сдвиг',
              style: TextStyle(fontSize: 10, color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(_TreeLayout layout) {
    final canvas = _buildCanvas(layout);

    // На телефоне карточка человека открывается шторкой, а на широком экране
    // показываем боковую панель: древо при этом остаётся на виду.
    if (MediaQuery.of(context).size.width < 720) return canvas;

    _TreePerson? selected;
    for (final person in layout.persons) {
      if (person.id == _selectedId) selected = person;
    }

    return Row(
      children: [
        Expanded(child: canvas),
        const VerticalDivider(width: 1),
        SizedBox(
          width: 320,
          child: selected == null
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'Нажмите на человека, чтобы увидеть детали',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                )
              : _buildSidePanel(selected, layout),
        ),
      ],
    );
  }

  Widget _buildSidePanel(_TreePerson person, _TreeLayout layout) {
    final birthDate = parseFlexibleDate(person.birthDate);
    final age = ageText(person.birthDate);
    final memorial = lifespanText(person.birthDate, person.deathDate);
    final partners = layout.partners[person.id] ?? const <String>[];
    final children = layout.children[person.id] ?? const <String>[];
    final siblings = layout.siblings[person.id] ?? const <String>[];

    Widget row(String title, List<String> values) {
      if (values.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
            Text(values.join(', '), style: const TextStyle(fontSize: 13)),
          ],
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Center(
          child: person.photoPath != null &&
                  File(person.photoPath!).existsSync()
              ? CircleAvatar(
                  radius: 36,
                  backgroundImage: FileImage(File(person.photoPath!)),
                )
              : CircleAvatar(
                  radius: 36,
                  backgroundColor: Colors.teal.shade100,
                  child: Text(
                    person.fullName.isEmpty
                        ? '?'
                        : person.fullName[0].toUpperCase(),
                    style: const TextStyle(fontSize: 22, color: Colors.teal),
                  ),
                ),
        ),
        const SizedBox(height: 8),
        Text(
          person.fullName,
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        if (person.relation.isNotEmpty)
          Text(
            person.relation,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.teal, fontSize: 12),
          ),
        const SizedBox(height: 12),
        if (birthDate != null)
          Text(
            '🎂 ${formatShortDate(birthDate)}${age.isEmpty ? '' : ' • $age'}',
            style: const TextStyle(fontSize: 13),
          ),
        if (memorial.isNotEmpty)
          Text(
            memorial,
            style: const TextStyle(fontSize: 13, color: Colors.brown),
          ),
        const SizedBox(height: 12),
        row('Супруги', partners),
        row('Дети', children),
        row('Братья и сёстры', siblings),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.open_in_full, size: 18),
          label: const Text('Открыть полностью'),
          onPressed: () => _showPersonSheet(person),
        ),
      ],
    );
  }

  Widget _buildCanvas(_TreeLayout layout) {
    if (layout.persons.isEmpty) {
      return _buildHint(
        icon: Icons.family_restroom,
        title: 'Древо пока пустое',
        text: 'Добавьте членов семьи на вкладке «Семья», затем откройте '
            'профиль человека и укажите отца, мать и супруга.',
      );
    }

    if (layout.links.isEmpty) {
      return _buildHint(
        icon: Icons.account_tree,
        title: 'Связи ещё не указаны',
        text: 'Откройте карточку человека на вкладке «Семья» → '
            '«Редактировать профиль» и заполните поля «Отец», «Мать», '
            '«Супруг(а)». Древо построится само.',
      );
    }

    return Stack(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            _scheduleFit(constraints.biggest, layout);
            return InteractiveViewer(
              transformationController: _transform,
              constrained: false,
              panEnabled: true,
              scaleEnabled: true,
              // Запас по краям: без него InteractiveViewer после жеста
              // «прищёлкивает» масштаб обратно и кажется, что зум не работает.
              boundaryMargin: const EdgeInsets.all(600),
              minScale: 0.3,
              maxScale: 3.0,
              clipBehavior: Clip.none,
              onInteractionStart: (_) =>
                  _lastTransformAt = DateTime.now(),
              onInteractionUpdate: (_) =>
                  _lastTransformAt = DateTime.now(),
              onInteractionEnd: (_) => _lastTransformAt = DateTime.now(),
              child: SizedBox(
            width: layout.width,
            height: layout.height,
            child: Stack(
              children: [
                // Линии не должны перехватывать жесты: иначе второй палец
                // попадает в CustomPaint, а не в InteractiveViewer.
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: _TreePainter(
                        positions: layout.positions,
                        links: layout.links,
                        buses: layout.buses,
                        nodeWidth: _nodeWidth,
                        nodeHeight: _nodeHeight,
                      ),
                    ),
                  ),
                ),
                ...layout.virtuals.map((virtual) {
                  final position = layout.virtualPositions[virtual.key];
                  if (position == null) return const SizedBox.shrink();
                  return Positioned(
                    left: position.dx,
                    top: position.dy,
                    width: _nodeWidth,
                    height: _nodeHeight,
                    child: _buildVirtualCard(virtual),
                  );
                }),
                ...layout.persons.map((person) {
                  final position = layout.positions[person.id];
                  if (position == null) return const SizedBox.shrink();
                  return Positioned(
                    left: position.dx,
                    top: position.dy,
                    width: _nodeWidth,
                    height: _nodeHeight,
                    child: _buildAnimatedNode(person),
                  );
                }),
              ],
            ),
          ),
            );
          },
        ),
        Positioned(left: 12, bottom: 12, child: _buildLegend()),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final layout = _layout;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Фамильное древо'),
        actions: [
          IconButton(
            tooltip: 'Поиск по древу',
            icon: const Icon(Icons.search),
            onPressed: _searchPerson,
          ),
          IconButton(
            tooltip: 'Обновить',
            icon: const Icon(Icons.refresh),
            onPressed: _loadTree,
          ),
        ],
      ),
      body: _loading || layout == null
          ? const Center(child: CircularProgressIndicator())
          : _buildBody(layout),
    );
  }
}

/// Рисует линии связей между узлами дерева.
class _TreePainter extends CustomPainter {
  _TreePainter({
    required this.positions,
    required this.links,
    required this.buses,
    required this.nodeWidth,
    required this.nodeHeight,
  });

  final Map<int, Offset> positions;
  final List<_TreeLink> links;

  /// Шины детей: по одной на союз, каждая на своей высоте.
  final List<_FamilyBus> buses;

  final double nodeWidth;
  final double nodeHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final parentPaint = Paint()
      ..color = const Color(0xFF80CBC4)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    // Неродной ребёнок: светлее и тоньше, чтобы линия от отчима
    // не читалась как кровное родство.
    final stepPaint = Paint()
      ..color = const Color(0xFFB2DFDB)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final spousePaint = Paint()
      ..color = const Color(0xFFF06292)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;

    // Бывший брак — пунктиром тем же розовым: видно, что связь была.
    final formerSpousePaint = Paint()
      ..color = const Color(0xFFF06292)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    // Крёстные связи рисуются фиолетовым — чтобы отличать от родства по крови.
    final godPaint = Paint()
      ..color = const Color(0xFF9575CD)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    for (final link in links) {
      final from = positions[link.fromId];
      final to = positions[link.toId];
      if (from == null || to == null) continue;

      if (link.isSpouse) {
        final y = from.dy + nodeHeight / 2;
        final left = from.dx < to.dx ? from : to;
        final right = from.dx < to.dx ? to : from;
        final start = Offset(left.dx + nodeWidth, y);
        final end = Offset(right.dx, y);
        final gap = end.dx - start.dx;

        if (link.isFormerSpouse) {
          // Далеко разошедшихся бывших супругов соединяем дугой поверху:
          // прямая линия на этом расстоянии читалась бы как текущий брак.
          if (gap > nodeWidth * 1.5) {
            final control = Offset(
              (start.dx + end.dx) / 2,
              y - nodeWidth * 0.6,
            );
            _drawDashedCurve(canvas, start, control, end, formerSpousePaint);
          } else {
            _drawDashedLine(canvas, start, end, formerSpousePaint);
          }
        } else {
          canvas.drawLine(start, end, spousePaint);
        }
      } else if (link.isGodparent) {
        // Крёстная связь — дуга в обход соседних карточек, пунктиром.
        final start = Offset(from.dx + nodeWidth / 2, from.dy + nodeHeight);
        final end = Offset(to.dx + nodeWidth / 2, to.dy);
        final control = Offset(
          (start.dx + end.dx) / 2 + nodeWidth * 0.7,
          (start.dy + end.dy) / 2,
        );
        _drawDashedCurve(canvas, start, control, end, godPaint);
      } else {
        final start = Offset(from.dx + nodeWidth / 2, from.dy + nodeHeight);
        final end = Offset(to.dx + nodeWidth / 2, to.dy);
        final middleY = start.dy + (end.dy - start.dy) / 2;
        final path = Path()
          ..moveTo(start.dx, start.dy)
          ..lineTo(start.dx, middleY)
          ..lineTo(end.dx, middleY)
          ..lineTo(end.dx, end.dy);
        canvas.drawPath(
          path,
          link.isStepParent ? stepPaint : parentPaint,
        );
      }
    }

    _paintBuses(canvas, parentPaint, stepPaint);
  }

  /// Дети одного союза: ствол от середины пары, горизонталь и ветки вниз.
  ///
  /// Каждая семья получает свою высоту шины, поэтому линии разных союзов
  /// не сливаются в одну и дети разных семей не выглядят родными.
  void _paintBuses(Canvas canvas, Paint parentPaint, Paint stepPaint) {
    for (final bus in buses) {
      final centers = <double>[
        bus.junctionX,
        for (final child in bus.children)
          if (positions[child.childId] != null)
            positions[child.childId]!.dx + nodeWidth / 2,
      ];
      if (centers.length < 2) continue;

      final left = centers.reduce((a, b) => a < b ? a : b);
      final right = centers.reduce((a, b) => a > b ? a : b);

      canvas.drawLine(
        Offset(bus.junctionX, bus.parentBottom),
        Offset(bus.junctionX, bus.bottomY),
        parentPaint,
      );
      canvas.drawLine(
        Offset(left, bus.bottomY),
        Offset(right, bus.bottomY),
        parentPaint,
      );

      for (final child in bus.children) {
        final position = positions[child.childId];
        if (position == null) continue;
        final x = position.dx + nodeWidth / 2;
        canvas.drawLine(
          Offset(x, bus.bottomY),
          Offset(x, position.dy),
          child.step ? stepPaint : parentPaint,
        );
      }
    }
  }

  /// Пунктирная линия — для бывших супругов.
  void _drawDashedLine(Canvas canvas, Offset from, Offset to, Paint paint) {
    const dash = 6.0;
    const gap = 4.0;
    final total = (to - from).distance;
    if (total == 0) return;
    final direction = (to - from) / total;
    var position = 0.0;
    while (position < total) {
      final end = (position + dash) > total ? total : position + dash;
      canvas.drawLine(
        from + direction * position,
        from + direction * end,
        paint,
      );
      position = end + gap;
    }
  }

  /// Пунктирная кривая Безье: используется для крёстных связей и далёких
  /// бывших супругов, чтобы линия огибала карточки, а не шла сквозь них.
  void _drawDashedCurve(
    Canvas canvas,
    Offset from,
    Offset control,
    Offset to,
    Paint paint,
  ) {
    const steps = 48;
    Offset? previous;
    var draw = true;

    for (var index = 0; index <= steps; index++) {
      final t = index / steps;
      final point = _quadraticAt(from, control, to, t);
      if (previous != null) {
        if (draw) canvas.drawLine(previous, point, paint);
        draw = !draw;
      }
      previous = point;
    }
  }

  Offset _quadraticAt(Offset from, Offset control, Offset to, double t) {
    final inverse = 1 - t;
    return Offset(
      inverse * inverse * from.dx + 2 * inverse * t * control.dx + t * t * to.dx,
      inverse * inverse * from.dy + 2 * inverse * t * control.dy + t * t * to.dy,
    );
  }

  @override
  bool shouldRepaint(covariant _TreePainter oldDelegate) {
    return oldDelegate.positions != positions ||
        oldDelegate.links != links ||
        oldDelegate.buses != buses;
  }
}






