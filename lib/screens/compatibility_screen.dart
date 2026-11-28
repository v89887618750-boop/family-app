import 'package:flutter/material.dart';

import '../utils/numerology.dart';
import '../utils/numerology_people.dart';
import '../utils/person_utils.dart';

/// Совместимость двух человек по датам рождения.
class CompatibilityScreen extends StatefulWidget {
  const CompatibilityScreen({super.key, this.initialMemberId});

  final int? initialMemberId;

  @override
  State<CompatibilityScreen> createState() => _CompatibilityScreenState();
}

class _CompatibilityScreenState extends State<CompatibilityScreen> {
  List<NumerologyPerson> _people = [];
  bool _loading = true;

  int? _firstId;
  int? _secondId;
  Compatibility? _result;
  NumerologyResult? _firstResult;
  NumerologyResult? _secondResult;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final people = await loadNumerologyPeople();
    final withDates = people.where((p) => p.hasDate).toList();

    if (!mounted) return;
    setState(() {
      _people = withDates;
      _loading = false;

      if (widget.initialMemberId != null &&
          withDates.any((p) => p.memberId == widget.initialMemberId)) {
        _firstId = widget.initialMemberId;
      } else if (withDates.isNotEmpty) {
        _firstId = withDates.first.memberId;
      }

      final others =
          withDates.where((p) => p.memberId != _firstId).toList();
      _secondId = others.isNotEmpty ? others.first.memberId : null;
    });
  }

  void _calculate() {
    final first = _personById(_firstId);
    final second = _personById(_secondId);
    if (first == null || second == null) return;
    if (first.birthDate == null || second.birthDate == null) return;

    final firstResult = Numerology.compute(first.birthDate!);
    final secondResult = Numerology.compute(second.birthDate!);

    setState(() {
      _firstResult = firstResult;
      _secondResult = secondResult;
      _result = Numerology.compatibility(
        firstResult.lifePath,
        secondResult.lifePath,
      );
    });
  }

  NumerologyPerson? _personById(int? id) {
    if (id == null) return null;
    for (final person in _people) {
      if (person.memberId == id) return person;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Совместимость')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _people.length < 2
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Text(
                      'Нужны хотя бы два человека с датой рождения.\n'
                      'Добавьте даты в профилях семьи.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.grey),
                    ),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const Text(
                      'Расчёт по числу жизненного пути и стихиям.',
                      style: TextStyle(fontSize: 13, color: Colors.grey),
                    ),
                    const SizedBox(height: 16),
                    _personDropdown(
                      label: 'Первый человек',
                      value: _firstId,
                      onChanged: (value) {
                        setState(() {
                          _firstId = value;
                          _result = null;
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    _personDropdown(
                      label: 'Второй человек',
                      value: _secondId,
                      onChanged: (value) {
                        setState(() {
                          _secondId = value;
                          _result = null;
                        });
                      },
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(
                      icon: const Icon(Icons.auto_awesome),
                      label: const Text('Рассчитать'),
                      onPressed: _calculate,
                    ),
                    const SizedBox(height: 20),
                    if (_result != null) _resultCard(),
                    const SizedBox(height: 12),
                    const Text(
                      'Расчёты основаны на классических формулах нумерологии и '
                      'носят развлекательный характер.',
                      style: TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                  ],
                ),
    );
  }

  Widget _personDropdown({
    required String label,
    required int? value,
    required ValueChanged<int?> onChanged,
  }) {
    return DropdownButtonFormField<int>(
      value: value,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      items: _people.map((person) {
        final date = person.birthDate;
        return DropdownMenuItem<int>(
          value: person.memberId,
          child: Text(
            date == null
                ? person.name
                : '${shortName(person.name)} · ${formatShortDate(date)}',
            overflow: TextOverflow.ellipsis,
          ),
        );
      }).toList(),
      onChanged: onChanged,
    );
  }

  Widget _resultCard() {
    final result = _result!;
    final first = _personById(_firstId);
    final second = _personById(_secondId);

    final color = result.score >= 4
        ? Colors.green
        : (result.score == 3
            ? Colors.teal
            : (result.score == 2 ? Colors.orange : Colors.red));

    return Card(
      color: color.withOpacity(0.08),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.favorite, color: color),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${first?.name ?? ''} + ${second?.name ?? ''}',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              result.title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: color,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: List.generate(4, (index) {
                return Icon(
                  index < result.score ? Icons.star : Icons.star_border,
                  size: 18,
                  color: color,
                );
              }),
            ),
            const SizedBox(height: 12),
            Text(result.text, style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            Text(
              result.numbersText,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            const SizedBox(height: 4),
            Text(
              'Стихии: ${result.elementsText}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
            if (_firstResult != null && _secondResult != null) ...[
              const SizedBox(height: 12),
              const Divider(),
              Text(
                'Сильные стороны: ${Numerology.matrixCellTitle(_firstResult!.strongestDigit)} '
                '(${_firstResult!.strongestDigit}) и '
                '${Numerology.matrixCellTitle(_secondResult!.strongestDigit)} '
                '(${_secondResult!.strongestDigit})',
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
