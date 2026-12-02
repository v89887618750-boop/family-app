import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db/database_helper.dart';
import '../services/cosmyday_service.dart';
import '../services/zodiac.dart';
import '../utils/app_settings.dart';
import '../utils/person_utils.dart';

/// «Астро»: знаки членов семьи и гороскоп на день из CosmyDay.
///
/// Структурные данные (знаки, фаза Луны, ретрограды) подписаны по-русски,
/// а текст гороскопа сервис отдаёт только на английском — так и подписано.
class AstroScreen extends StatefulWidget {
  const AstroScreen({super.key});

  @override
  State<AstroScreen> createState() => _AstroScreenState();
}

class _AstroScreenState extends State<AstroScreen> {
  List<Map<String, dynamic>> _members = <Map<String, dynamic>>[];
  int? _selectedId;
  AstroDay? _day;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  Future<void> _loadMembers() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery('''
      SELECT fm.*, b.date AS bday_date
      FROM family_members fm
      LEFT JOIN birthdays b ON fm.birthday_id = b.id
      ORDER BY fm.id ASC
    ''');
    final myId = await AppSettings.myMemberSyncId();

    // Оставляем только тех, у кого есть дата рождения: без неё знак не посчитать.
    final withDates = rows
        .where((row) => parseFlexibleDate(row['bday_date'] as String?) != null)
        .toList();

    if (!mounted) return;
    setState(() {
      _members = withDates;
      _selectedId = withDates.isEmpty
          ? null
          : (withDates.firstWhere(
                (row) => row['sync_id'] == myId,
                orElse: () => withDates.first,
              )['id'] as int);
    });
    await _loadDay();
  }

  Map<String, dynamic>? get _selected {
    for (final row in _members) {
      if (row['id'] == _selectedId) return row;
    }
    return null;
  }

  ZodiacSign? get _selectedSign =>
      signForDate(parseFlexibleDate(_selected?['bday_date'] as String?));

  Future<void> _loadDay() async {
    final sign = _selectedSign;
    if (sign == null) {
      setState(() {
        _loading = false;
        _error = null;
        _day = null;
      });
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    final day = await CosmyDayService.daily(sign.key);
    if (!mounted) return;
    setState(() {
      _day = day;
      _loading = false;
      _error = day == null
          ? 'Не удалось получить гороскоп. Проверьте интернет.'
          : null;
    });
  }

  Future<void> _openSource() async {
    final uri = Uri.parse(CosmyDayService.attributionUrl);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final sign = _selectedSign;
    final day = _day;

    return Scaffold(
      appBar: AppBar(title: const Text('Астро')),
      body: _members.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Чтобы посчитать знак, добавьте дату рождения '
                  'хотя бы одному члену семьи.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                DropdownButtonFormField<int>(
                  value: _selectedId,
                  decoration: const InputDecoration(
                    labelText: 'Для кого',
                    border: OutlineInputBorder(),
                  ),
                  items: _members.map((row) {
                    final memberSign = signForDate(
                      parseFlexibleDate(row['bday_date'] as String?),
                    );
                    return DropdownMenuItem<int>(
                      value: row['id'] as int,
                      child: Text(
                        '${row['name']}'
                        '${memberSign == null ? '' : ' • ${memberSign.emoji} ${memberSign.ru}'}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: (value) {
                    setState(() => _selectedId = value);
                    _loadDay();
                  },
                ),
                const SizedBox(height: 16),

                if (_loading)
                  const Center(child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(),
                  ))
                else if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text(_error!, textAlign: TextAlign.center),
                  )
                else if (day != null) ...[
                  if (sign != null)
                    Center(
                      child: Text(
                        '${sign.emoji} ${sign.ru}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  _buildSkyCard(day),
                  const SizedBox(height: 16),
                  const Text(
                    'Гороскоп на сегодня',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Текст сервиса на английском — перевода он не даёт.',
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        day.text,
                        style: const TextStyle(fontSize: 14, height: 1.35),
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: 24),
                Center(
                  child: TextButton.icon(
                    icon: const Icon(Icons.link),
                    label: const Text('Данные: cosmyday.com'),
                    onPressed: _openSource,
                  ),
                ),
                const SizedBox(height: 8),
              ],
            ),
    );
  }

  Widget _buildSkyCard(AstroDay day) {
    final chips = <Widget>[
      if (day.sunSign.isNotEmpty)
        _chip('☀️ Солнце в ${signRu(day.sunSign)}'),
      if (day.moonSign.isNotEmpty)
        _chip('🌙 Луна в ${signRu(day.moonSign)}'),
      if (moonPhaseRu(day.moonPhase).isNotEmpty)
        _chip(
          '${moonPhaseRu(day.moonPhase)}'
          '${day.moonIllumination > 0 ? ' • ${day.moonIllumination.round()}%' : ''}',
        ),
      for (final planet in day.retrogradePlanets)
        _chip('↩️ ${planetRu(planet)} ретрограден'),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Небо сегодня',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            Wrap(spacing: 6, runSpacing: 6, children: chips),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label) => Chip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        visualDensity: VisualDensity.compact,
      );
}
