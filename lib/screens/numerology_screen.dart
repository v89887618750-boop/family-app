import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/taliora_service.dart';
import '../utils/numerology.dart';
import '../utils/person_utils.dart';
import 'compatibility_screen.dart';

/// Нумерология человека: число жизненного пути и квадрат Пифагора.
class NumerologyScreen extends StatelessWidget {
  const NumerologyScreen({
    super.key,
    required this.name,
    required this.birthDate,
    this.memberId,
  });

  final String name;
  final DateTime? birthDate;
  final int? memberId;

  @override
  Widget build(BuildContext context) {
    final date = birthDate;

    return Scaffold(
      appBar: AppBar(title: const Text('Нумерология')),
      body: date == null
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'У этого человека не указана дата рождения.\n'
                  'Добавьте её в профиле — и расчёт появится автоматически.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.grey),
                ),
              ),
            )
          : _NumerologyBody(name: name, date: date, memberId: memberId),
    );
  }
}

class _NumerologyBody extends StatelessWidget {
  const _NumerologyBody({
    required this.name,
    required this.date,
    this.memberId,
  });

  final String name;
  final DateTime date;
  final int? memberId;

  @override
  Widget build(BuildContext context) {
    final result = Numerology.compute(date);

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          color: Colors.deepPurple.shade50,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  shortName(name),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  formatShortDate(date),
                  style: const TextStyle(color: Colors.grey),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _BigNumber(value: result.lifePath),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Число жизненного пути',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.deepPurple.shade700,
                            ),
                          ),
                          Text(
                            Numerology.lifePathTitle(result.lifePath),
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            'Стихия: ${Numerology.elementOf(result.lifePath)}',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  Numerology.lifePathText(result.lifePath),
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: _SmallCard(
                title: 'Число дня',
                value: result.birthdayNumber,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SmallCard(
                title: 'Личный год',
                value: result.personalYear,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _SmallCard(
                title: 'Заполнено',
                value: result.filledCells,
                suffix: 'из 9',
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        const Text(
          'Квадрат Пифагора',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        Text(
          'Цифры: ${result.matrixDigits}',
          style: const TextStyle(fontSize: 11, color: Colors.grey),
        ),
        const SizedBox(height: 8),
        _MatrixGrid(matrix: result.matrix),
        const SizedBox(height: 20),
        const Text(
          'Расшифровка сильных ячеек',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ..._interpretations(result),
        const SizedBox(height: 20),
        _DestinyMatrixSection(date: date),
        const SizedBox(height: 20),
        if (memberId != null)
          ElevatedButton.icon(
            icon: const Icon(Icons.favorite_border),
            label: const Text('Проверить совместимость'),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => CompatibilityScreen(
                    initialMemberId: memberId,
                  ),
                ),
              );
            },
          ),
        const SizedBox(height: 8),
        const Text(
          'Расчёты основаны на классических формулах нумерологии и носят '
          'развлекательный характер.',
          style: TextStyle(fontSize: 11, color: Colors.grey),
        ),
      ],
    );
  }

  List<Widget> _interpretations(NumerologyResult result) {
    final digits = <int>[];
    for (var digit = 1; digit <= 9; digit++) {
      if ((result.matrix[digit] ?? 0) > 0) digits.add(digit);
    }
    digits.sort(
      (a, b) => (result.matrix[b] ?? 0).compareTo(result.matrix[a] ?? 0),
    );

    return digits.map((digit) {
      final count = result.matrix[digit] ?? 0;
      return Card(
        margin: const EdgeInsets.only(bottom: 8),
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: Colors.deepPurple.shade100,
            child: Text(
              '$digit',
              style: TextStyle(
                color: Colors.deepPurple.shade900,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          title: Text(
            '${Numerology.matrixCellTitle(digit)} — $count',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            Numerology.matrixCellText(digit, count),
            style: const TextStyle(fontSize: 12),
          ),
        ),
      );
    }).toList();
  }
}

class _BigNumber extends StatelessWidget {
  const _BigNumber({required this.value});

  final int value;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 72,
      height: 72,
      decoration: BoxDecoration(
        color: Colors.deepPurple.shade200,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: Text(
        '$value',
        style: TextStyle(
          fontSize: 30,
          fontWeight: FontWeight.bold,
          color: Colors.deepPurple.shade900,
        ),
      ),
    );
  }
}

class _SmallCard extends StatelessWidget {
  const _SmallCard({
    required this.title,
    required this.value,
    this.suffix,
  });

  final String title;
  final int value;
  final String? suffix;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        child: Column(
          children: [
            Text(
              '$value',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            if (suffix != null)
              Text(
                suffix!,
                style: const TextStyle(fontSize: 10, color: Colors.grey),
              ),
            const SizedBox(height: 2),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _MatrixGrid extends StatelessWidget {
  const _MatrixGrid({required this.matrix});

  final Map<int, int> matrix;

  @override
  Widget build(BuildContext context) {
    return Table(
      border: TableBorder.all(color: Colors.deepPurple.shade100, width: 1),
      children: List.generate(3, (row) {
        return TableRow(
          children: List.generate(3, (column) {
            final digit = row * 3 + column + 1;
            final count = matrix[digit] ?? 0;
            final isStrong = count >= 2;
            return Container(
              height: 62,
              color: count == 0
                  ? Colors.grey.shade100
                  : (isStrong ? Colors.deepPurple.shade100 : Colors.deepPurple.shade50),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '$digit',
                    style: TextStyle(
                      fontSize: 9,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  Text(
                    count == 0 ? '—' : '×$count',
                    style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: count == 0
                          ? Colors.grey.shade500
                          : Colors.deepPurple.shade900,
                    ),
                  ),
                  Text(
                    Numerology.matrixCellTitle(digit),
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 8),
                  ),
                ],
              ),
            );
          }),
        );
      }),
    );
  }
}

/// Матрица судьбы по 22 арканам из Taliora (внешний сервис, CC BY 4.0).
///
/// Это другая система, не квадрат Пифагора: показываем отдельным блоком,
/// чтобы не смешивать две разные методики в одном списке.
class _DestinyMatrixSection extends StatefulWidget {
  const _DestinyMatrixSection({required this.date});

  final DateTime date;

  @override
  State<_DestinyMatrixSection> createState() => _DestinyMatrixSectionState();
}

class _DestinyMatrixSectionState extends State<_DestinyMatrixSection> {
  DestinyMatrix? _matrix;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final matrix = await TalioraService.load(widget.date);
    if (!mounted) return;
    setState(() {
      _matrix = matrix;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final matrix = _matrix;
    // Сервис недоступен — просто не показываем блок: локальный расчёт цел.
    if (matrix == null) return const SizedBox.shrink();

    final items = <Widget>[];
    for (final entry in TalioraService.positionLabels) {
      final position = matrix.positions[entry.key];
      if (position == null) continue;
      items.add(
        SizedBox(
          width: 150,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.label,
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${position.emoji} ${position.arcana}. ${position.name}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                    ),
                  ),
                  if (position.keyword.isNotEmpty)
                    Text(
                      position.keyword,
                      style: const TextStyle(fontSize: 11),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Матрица судьбы (22 аркана)',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 4),
        const Text(
          'Другая система, не квадрат Пифагора. Считает сервис Taliora.',
          style: TextStyle(fontSize: 11, color: Colors.grey),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: items),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.link, size: 18),
            label: const Text('Источник: Taliora.ru'),
            onPressed: () => launchUrl(
              Uri.parse(matrix.sourceUrl),
              mode: LaunchMode.externalApplication,
            ),
          ),
        ),
        if (matrix.citation.isNotEmpty)
          Text(
            matrix.citation,
            style: const TextStyle(fontSize: 10, color: Colors.grey),
          ),
      ],
    );
  }
}
