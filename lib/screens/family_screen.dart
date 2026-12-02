import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:image_picker/image_picker.dart';
import 'package:sqflite/sqflite.dart';

import '../db/database_helper.dart';
import '../sync/sync_db.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import '../utils/person_utils.dart';
import 'family_tree_screen.dart';
import 'gifts_screen.dart';
import 'numerology_screen.dart';
import '../utils/dedupe.dart';

/// «Моя семья»: карточки членов семьи, дата рождения и автоматический
/// расчёт возраста (лет / месяцев / дней).
class FamilyScreen extends StatefulWidget {
  const FamilyScreen({super.key, this.openMemberId});

  /// Если задан, после загрузки сразу открывается редактор этого человека.
  /// Нужно, чтобы из древа попадать в редактирование, а не в просмотр.
  final int? openMemberId;

  @override
  State<FamilyScreen> createState() => _FamilyScreenState();
}

class _FamilyScreenState extends State<FamilyScreen> {
  List<Map<String, dynamic>> _members = [];

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  bool _openedInitialEdit = false;

  /// Кем является владелец телефона — хранится только на устройстве и
  /// не синхронизируется. Раньше это писали в поле relation как «Я»,
  /// и после синхронизации «Я» появлялось у каждого члена семьи.
  String? _myMemberSyncId;

  static const List<String> _relations = [
    // Супруги
    'Муж',
    'Жена',
    'Супруг(а)',
    // Дети
    'Сын',
    'Дочь',
    // Родители
    'Отец',
    'Мать',
    // Братья и сёстры
    'Брат',
    'Сестра',
    // Старшее поколение
    'Дедушка',
    'Бабушка',
    'Прадедушка',
    'Прабабушка',
    // Дяди и тёти
    'Дядя',
    'Тётя',
    // Племянники
    'Племянник',
    'Племянница',
    // Двоюродные
    'Двоюродный брат',
    'Двоюродная сестра',
    'Двоюродный дядя',
    'Двоюродная тётя',
    // Троюродные
    'Троюродный брат',
    'Троюродная сестра',
    // Внуки
    'Внук',
    'Внучка',
    'Правнук',
    'Правнучка',
    // Свойственники
    'Тесть',
    'Тёща',
    'Свёкор',
    'Свекровь',
    'Зять',
    'Невестка',
    'Шурин',
    'Свояк',
    // Крёстные
    'Крёстный отец',
    'Крёстная мать',
    // Остальные
    'Друг',
    'Коллега',
  ];

  static const List<String> _months = [
    'Январь',
    'Февраль',
    'Март',
    'Апрель',
    'Май',
    'Июнь',
    'Июль',
    'Август',
    'Сентябрь',
    'Октябрь',
    'Ноябрь',
    'Декабрь',
  ];

  @override
  void initState() {
    super.initState();
    AppEvents.dataVersion.addListener(_onDataChanged);
    _loadMembers();
  }

  @override
  void dispose() {
    _searchController.dispose();
    AppEvents.dataVersion.removeListener(_onDataChanged);
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) _loadMembers();
  }

  Future<void> _loadMembers() async {
    final db = await DatabaseHelper.instance.database;
    final maps = await db.rawQuery('''
      SELECT fm.*, b.date AS bday_date, b.death_date AS death_date
      FROM family_members fm
      LEFT JOIN birthdays b ON fm.birthday_id = b.id
      ORDER BY fm.id ASC
    ''');
    final myId = await AppSettings.myMemberSyncId();
    if (!mounted) return;
    setState(() {
      _members = maps;
      _myMemberSyncId = myId;
    });

    // Пришли из древа с просьбой открыть редактирование — открываем один раз.
    final openId = widget.openMemberId;
    if (openId != null && !_openedInitialEdit) {
      _openedInitialEdit = true;
      Map<String, dynamic>? target;
      for (final member in _members) {
        if (member['id'] == openId) {
          target = member;
          break;
        }
      }
      if (target != null) await _showAddEditDialog(member: target);
    }
  }

  /// Люди, подходящие под строку поиска (имя или родство).
  List<Map<String, dynamic>> get _visibleMembers {
    if (_query.isEmpty) return _members;
    final needle = _query.toLowerCase();
    return _members.where((member) {
      final name = (member['name'] as String? ?? '').toLowerCase();
      final relation = (member['relation'] as String? ?? '').toLowerCase();
      return name.contains(needle) || relation.contains(needle);
    }).toList();
  }

  // ---------------------------------------------------------------------------
  // Работа с датами и возрастом
  // ---------------------------------------------------------------------------

  /// Понимает оба формата, которые встречаются в базе: ДД-ММ-ГГГГ и ГГГГ-ММ-ДД.
  DateTime? _parseDate(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final value = raw.trim();

    final parts = value.split(RegExp(r'[-./]'));
    if (parts.length != 3) return null;

    final first = int.tryParse(parts[0]);
    final second = int.tryParse(parts[1]);
    final third = int.tryParse(parts[2]);
    if (first == null || second == null || third == null) return null;

    final int day;
    final int month;
    final int year;

    if (parts[0].length == 4) {
      // ГГГГ-ММ-ДД
      year = first;
      month = second;
      day = third;
    } else {
      // ДД-ММ-ГГГГ
      day = first;
      month = second;
      year = third;
    }

    if (month < 1 || month > 12 || day < 1 || day > 31) return null;

    final date = DateTime(year, month, day);
    // Отсекаем «31 февраля» и подобное.
    if (date.day != day || date.month != month || date.year != year) {
      return null;
    }
    return date;
  }

  static String _plural(int value, String one, String few, String many) {
    final mod100 = value % 100;
    final mod10 = value % 10;
    if (mod100 >= 11 && mod100 <= 14) return many;
    if (mod10 == 1) return one;
    if (mod10 >= 2 && mod10 <= 4) return few;
    return many;
  }

  /// Возвращает «32 года», «8 месяцев», «12 дней» или '' если даты нет.
  String _ageText(String? rawDate) {
    final birthDate = _parseDate(rawDate);
    if (birthDate == null) return '';

    final now = DateTime.now();
    if (birthDate.isAfter(now)) return '';

    int years = now.year - birthDate.year;
    int months = now.month - birthDate.month;
    if (now.day < birthDate.day) {
      months -= 1;
    }
    if (months < 0) {
      years -= 1;
      months += 12;
    }

    // Защита от отрицательных значений из-за неточных дат.
    if (years < 0) return '';

    if (years >= 1) {
      return '$years ${_plural(years, 'год', 'года', 'лет')}';
    }

    if (months >= 1) {
      return '$months ${_plural(months, 'месяц', 'месяца', 'месяцев')}';
    }

    final days = now.difference(birthDate).inDays;
    return '$days ${_plural(days, 'день', 'дня', 'дней')}';
  }

  /// Ближайший день рождения (через сколько дней) — для подписи на карточке.
  String _nextBirthdayText(String? rawDate) {
    final birthDate = _parseDate(rawDate);
    if (birthDate == null) return '';

    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    var next = DateTime(now.year, birthDate.month, birthDate.day);
    if (next.isBefore(today)) {
      next = DateTime(now.year + 1, birthDate.month, birthDate.day);
    }

    final days = next.difference(today).inDays;
    if (days == 0) return '🎉 Сегодня!';
    if (days == 1) return 'Завтра';
    return 'Через $days ${_plural(days, 'день', 'дня', 'дней')}';
  }

  static String _formatDate(DateTime date) {
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    return '$day.$month.${date.year}';
  }

  /// Формат, в котором дата хранится в таблице birthdays (как в остальном
  /// приложении — ДД-ММ-ГГГГ).
  static String _storageDate(DateTime date) {
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    return '$day-$month-${date.year}';
  }

  // ---------------------------------------------------------------------------
  // Разбор ФИО
  // ---------------------------------------------------------------------------

  Map<String, String> _splitFullName(String? fullName) {
    var rest = (fullName ?? '').trim();
    var maiden = '';

    // «Иванова Анна Петровна (Смирнова)» → maiden = Смирнова
    final maidenMatch = RegExp(r'\(([^)]*)\)\s*$').firstMatch(rest);
    if (maidenMatch != null) {
      maiden = maidenMatch.group(1)?.trim() ?? '';
      rest = rest.substring(0, maidenMatch.start).trim();
    }

    final parts = rest
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .toList();

    final result = <String, String>{
      'surname': '',
      'name': '',
      'patronymic': '',
      'maiden': maiden,
    };

    if (parts.length >= 2) {
      result['surname'] = parts[0];
      result['name'] = parts[1];
      if (parts.length > 2) {
        result['patronymic'] = parts.sublist(2).join(' ');
      }
    } else if (parts.length == 1) {
      result['name'] = parts[0];
    }

    return result;
  }

  // ---------------------------------------------------------------------------
  // UI
  // ---------------------------------------------------------------------------

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _openWishlist({String? forWhom, String? avatarPath}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => GiftsScreen(
          filterForWhom: forWhom,
          avatarPath: avatarPath,
        ),
      ),
    );
  }

  Future<void> _showProfile(Map<String, dynamic> member) async {
    final photoPath = member['photo_path'] as String?;
    final fullName = (member['name'] as String?) ?? '';
    final relation = (member['relation'] as String?) ?? '';
    final bdayDate = member['bday_date'] as String?;
    final age = _ageText(bdayDate);
    final nextBirthday = _nextBirthdayText(bdayDate);
    final birthDate = _parseDate(bdayDate);
    final deathDate = _parseDate(member['death_date'] as String?);
    final shortName = _splitFullName(fullName)['name'] ?? '';

    // Связи для древа (отец, мать, супруг, дети).
    final relationLines = await _relationSummary(member['id'] as int?);

    if (!mounted) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (photoPath != null && File(photoPath).existsSync())
                  CircleAvatar(
                    radius: 56,
                    backgroundImage: FileImage(File(photoPath)),
                  )
                else
                  CircleAvatar(
                    radius: 56,
                    backgroundColor: Colors.teal.shade100,
                    child: Text(
                      shortName.isEmpty ? '?' : shortName[0].toUpperCase(),
                      style: const TextStyle(fontSize: 32, color: Colors.teal),
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  fullName,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.teal.shade100,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    relation,
                    style: const TextStyle(
                      color: Colors.teal,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (birthDate != null) ...[
                  Text(
                    '🎂 ${_formatDate(birthDate)}',
                    style: const TextStyle(fontSize: 16),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    age.isEmpty ? '—' : 'Возраст: $age',
                    style: const TextStyle(fontSize: 16, color: Colors.grey),
                  ),
                  const SizedBox(height: 4),
                  if (deathDate == null)
                    Text(
                      nextBirthday,
                      style: const TextStyle(fontSize: 13, color: Colors.teal),
                    ),
                ] else
                  const Text(
                    'Дата рождения не указана',
                    style: TextStyle(color: Colors.grey),
                  ),
                if (deathDate != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    lifespanText(bdayDate, member['death_date'] as String?),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 14,
                      color: Colors.brown,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
                if (relationLines.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  ...relationLines.map(
                    (line) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        line,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                ElevatedButton.icon(
                  icon: const Icon(Icons.card_giftcard),
                  label: Text(
                    'Wishlist: ${shortName.isEmpty ? 'общий' : shortName}',
                  ),
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    _openWishlist(
                      forWhom: fullName.isEmpty ? null : fullName,
                      avatarPath: photoPath,
                    );
                  },
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.edit),
                  label: const Text('Редактировать профиль'),
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    _showAddEditDialog(member: member);
                  },
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('Нумерология и матрица'),
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => NumerologyScreen(
                          name: fullName,
                          birthDate: birthDate,
                          memberId: member['id'] as int?,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showAddEditDialog({Map<String, dynamic>? member}) async {
    final nameParts = _splitFullName(member == null ? null : _asString(member['name']));

    final surnameController =
        TextEditingController(text: nameParts['surname'] ?? '');
    final nameController = TextEditingController(text: nameParts['name'] ?? '');
    final patronymicController =
        TextEditingController(text: nameParts['patronymic'] ?? '');
    final maidenNameController =
        TextEditingController(text: nameParts['maiden'] ?? '');

    // Пустое родство — нормальное состояние: кем является владелец телефона,
    // теперь хранится на устройстве, а не в этом поле.
    String relation = member != null
        ? _asString(member['relation'])
        : 'Сын';

    String? photoPath = member == null ? null : member['photo_path'] as String?;

    final existingBirthDate =
        _parseDate(member == null ? null : _asString(member['bday_date']));

    int? selectedDay = existingBirthDate?.day;
    int? selectedMonth = existingBirthDate?.month;
    int? selectedYear = existingBirthDate?.year;

    // Дата смерти: если указана — человек помечается в древе как ушедший.
    DateTime? deathDate =
        _parseDate(member == null ? null : _asString(member['death_date']));

    // Связи для древа: список кандидатов и текущие значения.
    final int? currentMemberId = member == null ? null : member['id'] as int?;
    final candidates = await _loadCandidates(currentMemberId);
    final existingRelations = await _loadRelationsFor(currentMemberId);

    int selectedFatherId = existingRelations['father'] ?? 0;
    int selectedMotherId = existingRelations['mother'] ?? 0;
    int selectedSpouseId = existingRelations['spouse'] ?? 0;
    int selectedExSpouseId = existingRelations['ex_spouse'] ?? 0;
    int selectedGodfatherId = existingRelations['godfather'] ?? 0;
    int selectedGodmotherId = existingRelations['godmother'] ?? 0;

    // Если сохранённая связь указывает на человека, которого больше нет
    // в списке кандидатов, сбрасываем выбор: иначе Dropdown упадёт
    // с «There should be exactly one item with value».
    final candidateIds = candidates.map((c) => c['id'] as int?).toSet();
    if (selectedFatherId != 0 && !candidateIds.contains(selectedFatherId)) {
      selectedFatherId = 0;
    }
    if (selectedMotherId != 0 && !candidateIds.contains(selectedMotherId)) {
      selectedMotherId = 0;
    }
    if (selectedSpouseId != 0 && !candidateIds.contains(selectedSpouseId)) {
      selectedSpouseId = 0;
    }
    if (selectedExSpouseId != 0 &&
        !candidateIds.contains(selectedExSpouseId)) {
      selectedExSpouseId = 0;
    }
    if (selectedGodfatherId != 0 &&
        !candidateIds.contains(selectedGodfatherId)) {
      selectedGodfatherId = 0;
    }
    if (selectedGodmotherId != 0 &&
        !candidateIds.contains(selectedGodmotherId)) {
      selectedGodmotherId = 0;
    }

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final relationItems = <String>[..._relations];
          if (!relationItems.contains(relation)) {
            relationItems.insert(0, relation);
          }

          const border = OutlineInputBorder();

          return AlertDialog(
            title: Text(member == null ? 'Новый член семьи' : 'Редактировать'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (photoPath != null && File(photoPath!).existsSync())
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: CircleAvatar(
                        radius: 40,
                        backgroundImage: FileImage(File(photoPath!)),
                      ),
                    ),
                  TextButton.icon(
                    onPressed: () async {
                      final picked = await ImagePicker()
                          .pickImage(source: ImageSource.gallery);
                      if (picked != null) {
                        setDialogState(() => photoPath = picked.path);
                      }
                    },
                    icon: const Icon(Icons.photo_camera),
                    label: const Text('Фото'),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: surnameController,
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
                          decoration: const InputDecoration(
                            labelText: 'Имя',
                            border: border,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: patronymicController,
                    decoration: const InputDecoration(
                      labelText: 'Отчество',
                      border: border,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: maidenNameController,
                    decoration: const InputDecoration(
                      labelText: 'Девичья фамилия (если есть)',
                      border: border,
                    ),
                  ),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: relation,
                    decoration: const InputDecoration(
                      labelText: 'Кем является?',
                      border: border,
                    ),
                    items: relationItems
                        .map((r) => DropdownMenuItem(
                              value: r,
                              child: Text(r.isEmpty ? 'Не указано' : r),
                            ))
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() => relation = value);
                      }
                    },
                  ),

                  // Связи подняты выше даты рождения — так их видно сразу,
                  // не прокручивая диалог под выпадающий список.
                  const SizedBox(height: 16),
                  const Text(
                    'Связи в древе',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: selectedFatherId,
                    decoration: const InputDecoration(
                      labelText: 'Отец',
                      border: border,
                    ),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<int>(
                        value: 0,
                        child: Text('— не указан —'),
                      ),
                      ...candidates.map(
                        (candidate) => DropdownMenuItem<int>(
                          value: candidate['id'] as int,
                          child: Text(
                            memberLabel(
                              candidate['name'] as String?,
                              candidate['relation'] as String? ?? '',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => selectedFatherId = value ?? 0),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: selectedMotherId,
                    decoration: const InputDecoration(
                      labelText: 'Мать',
                      border: border,
                    ),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<int>(
                        value: 0,
                        child: Text('— не указана —'),
                      ),
                      ...candidates.map(
                        (candidate) => DropdownMenuItem<int>(
                          value: candidate['id'] as int,
                          child: Text(
                            memberLabel(
                              candidate['name'] as String?,
                              candidate['relation'] as String? ?? '',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => selectedMotherId = value ?? 0),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: selectedSpouseId,
                    decoration: const InputDecoration(
                      labelText: 'Супруг(а)',
                      border: border,
                    ),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<int>(
                        value: 0,
                        child: Text('— не указан —'),
                      ),
                      ...candidates.map(
                        (candidate) => DropdownMenuItem<int>(
                          value: candidate['id'] as int,
                          child: Text(
                            memberLabel(
                              candidate['name'] as String?,
                              candidate['relation'] as String? ?? '',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => selectedSpouseId = value ?? 0),
                  ),
                  const SizedBox(height: 8),
                  // Бывший супруг(а): нужен, когда брак был не один —
                  // например, у бабушки первый муж умер, а есть второй.
                  DropdownButtonFormField<int>(
                    value: selectedExSpouseId,
                    decoration: const InputDecoration(
                      labelText: 'Бывший супруг(а)',
                      border: border,
                    ),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<int>(
                        value: 0,
                        child: Text('— не указан —'),
                      ),
                      ...candidates.map(
                        (candidate) => DropdownMenuItem<int>(
                          value: candidate['id'] as int,
                          child: Text(
                            memberLabel(
                              candidate['name'] as String?,
                              candidate['relation'] as String? ?? '',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => selectedExSpouseId = value ?? 0),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: selectedGodfatherId,
                    decoration: const InputDecoration(
                      labelText: 'Крёстный отец',
                      border: border,
                    ),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<int>(
                        value: 0,
                        child: Text('— не указан —'),
                      ),
                      ...candidates.map(
                        (candidate) => DropdownMenuItem<int>(
                          value: candidate['id'] as int,
                          child: Text(
                            memberLabel(
                              candidate['name'] as String?,
                              candidate['relation'] as String? ?? '',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => selectedGodfatherId = value ?? 0),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    value: selectedGodmotherId,
                    decoration: const InputDecoration(
                      labelText: 'Крёстная мать',
                      border: border,
                    ),
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem<int>(
                        value: 0,
                        child: Text('— не указана —'),
                      ),
                      ...candidates.map(
                        (candidate) => DropdownMenuItem<int>(
                          value: candidate['id'] as int,
                          child: Text(
                            memberLabel(
                              candidate['name'] as String?,
                              candidate['relation'] as String? ?? '',
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13),
                          ),
                        ),
                      ),
                    ],
                    onChanged: (value) =>
                        setDialogState(() => selectedGodmotherId = value ?? 0),
                  ),
                  if (candidates.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 12),
                      child: Text(
                        'Чтобы указать связи, добавьте других членов семьи.',
                        style: TextStyle(fontSize: 12, color: Colors.grey),
                      ),
                    ),
                  const SizedBox(height: 16),
                  const Text(
                    'Дата рождения',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<int>(
                          value: selectedDay,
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
                              setDialogState(() => selectedDay = value),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 3,
                        child: DropdownButtonFormField<int>(
                          value: selectedMonth,
                          decoration: const InputDecoration(
                            labelText: 'Месяц',
                            border: border,
                          ),
                          items: List.generate(12, (i) => i + 1)
                              .map((m) => DropdownMenuItem(
                                    value: m,
                                    child: Text(_months[m - 1]),
                                  ))
                              .toList(),
                          onChanged: (value) =>
                              setDialogState(() => selectedMonth = value),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: DropdownButtonFormField<int>(
                          value: selectedYear,
                          decoration: const InputDecoration(
                            labelText: 'Год',
                            border: border,
                          ),
                          items: List.generate(100, (i) => DateTime.now().year - i)
                              .map((y) => DropdownMenuItem(
                                    value: y,
                                    child: Text('$y'),
                                  ))
                              .toList(),
                          onChanged: (value) =>
                              setDialogState(() => selectedYear = value),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.airline_seat_flat_outlined),
                    title: const Text('Дата смерти'),
                    subtitle: Text(
                      deathDate == null
                          ? 'Не указана — человек в древе как живой'
                          : '† ${_formatDate(deathDate!)}',
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (deathDate != null)
                          IconButton(
                            tooltip: 'Убрать дату',
                            icon: const Icon(Icons.clear, color: Colors.grey),
                            onPressed: () =>
                                setDialogState(() => deathDate = null),
                          ),
                        IconButton(
                          tooltip: 'Выбрать дату',
                          icon: const Icon(Icons.event, color: Colors.teal),
                          onPressed: () async {
                            final now = DateTime.now();
                            final initial = deathDate ??
                                DateTime(now.year - 1, now.month, now.day);
                            final picked = await showDatePicker(
                              context: dialogContext,
                              initialDate: initial,
                              firstDate: DateTime(1800),
                              lastDate: now,
                            );
                            if (picked != null) {
                              setDialogState(() => deathDate = picked);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Отмена'),
              ),
              ElevatedButton(
                onPressed: () async {
                  final surname = surnameController.text.trim();
                  final name = nameController.text.trim();
                  final patronymic = patronymicController.text.trim();
                  final maiden = maidenNameController.text.trim();

                  if (surname.isEmpty && name.isEmpty) {
                    _showMessage('Введите хотя бы имя и фамилию');
                    return;
                  }

                  final fatherId = selectedFatherId == 0 ? null : selectedFatherId;
                  final motherId = selectedMotherId == 0 ? null : selectedMotherId;
                  final spouseId = selectedSpouseId == 0 ? null : selectedSpouseId;
                  final exSpouseId =
                      selectedExSpouseId == 0 ? null : selectedExSpouseId;
                  final godfatherId =
                      selectedGodfatherId == 0 ? null : selectedGodfatherId;
                  final godmotherId =
                      selectedGodmotherId == 0 ? null : selectedGodmotherId;

                  // Защита от циклов: отец/мать не могут быть потомками.
                  if (currentMemberId != null) {
                    if (fatherId != null &&
                        await _isDescendant(fatherId, currentMemberId)) {
                      _showMessage(
                        'Нельзя: выбранный «отец» — потомок этого человека',
                      );
                      return;
                    }
                    if (motherId != null &&
                        await _isDescendant(motherId, currentMemberId)) {
                      _showMessage(
                        'Нельзя: выбранная «мать» — потомок этого человека',
                      );
                      return;
                    }
                  }

                  var fullName = [surname, name, patronymic]
                      .where((p) => p.isNotEmpty)
                      .join(' ');
                  if (maiden.isNotEmpty) {
                    fullName = '$fullName ($maiden)';
                  }

                  // Если все три поля выбраны — сохраняем дату рождения.
                  String? storageDate;
                  if (selectedDay != null &&
                      selectedMonth != null &&
                      selectedYear != null) {
                    final date = DateTime(
                      selectedYear!,
                      selectedMonth!,
                      selectedDay!,
                    );
                    storageDate = _storageDate(date);
                  }

                  try {
                    final db = await DatabaseHelper.instance.database;
                    int? birthdayId = member == null
                        ? null
                        : member['birthday_id'] as int?;

                    final deathValue = deathDate;
                    final deathStorage = deathValue == null
                        ? null
                        : _storageDate(deathValue);
                    final currentDate =
                        _asString(member == null ? null : member['bday_date']);

                    if (storageDate != null || deathStorage != null) {
                      if (birthdayId == null) {
                        birthdayId = await db.insert('birthdays', {
                          'name': fullName,
                          'date': storageDate ?? '',
                          'category': relation,
                          'remind_days': 1,
                          'photo_path': photoPath,
                          'death_date': deathStorage,
                        });
                      } else {
                        await db.update(
                          'birthdays',
                          {
                            'name': fullName,
                            'date': storageDate ?? currentDate,
                            'category': relation,
                            'photo_path': photoPath,
                            'death_date': deathStorage,
                          },
                          where: 'id = ?',
                          whereArgs: [birthdayId],
                        );
                      }
                    }

                    final memberData = <String, dynamic>{
                      'name': fullName,
                      'relation': relation,
                      'photo_path': photoPath,
                      'birthday_id': birthdayId,
                    };

                    int memberId;
                    if (member == null) {
                      memberId = await db.insert('family_members', memberData);
                    } else {
                      memberId = member['id'] as int;
                      await db.update(
                        'family_members',
                        memberData,
                        where: 'id = ?',
                        whereArgs: [memberId],
                      );
                    }

                    await _saveRelations(
                      memberId,
                      fatherId: fatherId,
                      motherId: motherId,
                      spouseId: spouseId,
                      exSpouseId: exSpouseId,
                      godfatherId: godfatherId,
                      godmotherId: godmotherId,
                    );

                    if (dialogContext.mounted) Navigator.pop(dialogContext);
                    await _loadMembers();
                  } catch (e) {
                    _showMessage('Ошибка сохранения: $e');
                  }
                },
                child: const Text('Сохранить'),
              ),
            ],
          );
        },
      ),
    );
  }

  String _asString(dynamic value) => value is String ? value : (value?.toString() ?? '');

  // ---------------------------------------------------------------------------
  // Связи для фамильного древа
  // ---------------------------------------------------------------------------

  /// Все члены семьи, кроме текущего (его нельзя выбрать отцом/супругом себе).
  Future<List<Map<String, dynamic>>> _loadCandidates(int? excludeId) async {
    final db = await DatabaseHelper.instance.database;
    if (excludeId == null) {
      return db.query('family_members', orderBy: 'name ASC');
    }
    return db.query(
      'family_members',
      where: 'id != ?',
      whereArgs: [excludeId],
      orderBy: 'name ASC',
    );
  }

  /// Текущие связи человека: отец, мать, супруг, крёстные.
  Future<Map<String, int?>> _loadRelationsFor(int? memberId) async {
    final result = <String, int?>{
      'father': null,
      'mother': null,
      'spouse': null,
      'ex_spouse': null,
      'godfather': null,
      'godmother': null,
    };
    if (memberId == null) return result;

    final db = await DatabaseHelper.instance.database;

    // Родители: семья, в которой человек записан ребёнком.
    final links = await db.query(
      'family_children',
      where: 'child_id = ?',
      whereArgs: <Object?>[memberId],
      limit: 1,
    );
    if (links.isNotEmpty) {
      final familyId = links.first['family_id'] as int?;
      final family = familyId == null
          ? const <Map<String, Object?>>[]
          : await db.query(
              'families',
              where: 'id = ?',
              whereArgs: <Object?>[familyId],
              limit: 1,
            );
      if (family.isNotEmpty) {
        result['father'] = family.first['partner_a_id'] as int?;
        result['mother'] = family.first['partner_b_id'] as int?;
      }
    }

    final godparents = await db.query(
      'relations',
      where: "b_id = ? AND (type = 'godfather' OR type = 'godmother')",
      whereArgs: [memberId],
    );
    for (final row in godparents) {
      final type = row['type'] as String?;
      final godId = row['a_id'] as int?;
      if (type == 'godfather') result['godfather'] = godId;
      if (type == 'godmother') result['godmother'] = godId;
    }

    final unions = await db.query(
      'families',
      where: 'partner_a_id = ? OR partner_b_id = ?',
      whereArgs: <Object?>[memberId, memberId],
    );
    for (final union in unions) {
      final aId = union['partner_a_id'] as int?;
      final bId = union['partner_b_id'] as int?;
      final other = aId == memberId ? bId : aId;
      if (other == null) continue;
      if ((union['type'] as String?) == 'divorced') {
        result['ex_spouse'] ??= other;
      } else {
        result['spouse'] ??= other;
      }
    }

    return result;
  }

  /// Перезаписывает связи человека (отец, мать, супруг, крёстные).
  Future<void> _saveRelations(
    int memberId, {
    int? fatherId,
    int? motherId,
    int? spouseId,
    int? exSpouseId,
    int? godfatherId,
    int? godmotherId,
  }) async {
    final db = await DatabaseHelper.instance.database;

    // Родители и партнёры живут в союзах; в relations остаются крёстные.
    await SyncDb.deleteWhere(
      db,
      'relations',
      where: "b_id = ? AND type IN ('godfather', 'godmother')",
      whereArgs: <Object?>[memberId],
    );

    await _saveParents(db, memberId, fatherId, motherId);
    await _savePartner(db, memberId, spouseId, 'married');
    await _savePartner(db, memberId, exSpouseId, 'divorced');
    if (godfatherId != null) {
      await db.insert('relations', {
        'a_id': godfatherId,
        'b_id': memberId,
        'type': 'godfather',
      });
    }
    if (godmotherId != null) {
      await db.insert('relations', {
        'a_id': godmotherId,
        'b_id': memberId,
        'type': 'godmother',
      });
    }
  }

  /// Привязка к родителям: человек — ребёнок ровно одной семьи.
  Future<void> _saveParents(
    Database db,
    int memberId,
    int? fatherId,
    int? motherId,
  ) async {
    final links = await db.query(
      'family_children',
      where: 'child_id = ?',
      whereArgs: <Object?>[memberId],
    );

    if (fatherId == null && motherId == null) {
      for (final link in links) {
        await SyncDb.deleteRow(db, 'family_children', link['id']);
      }
      return;
    }

    final familyId = await _ensureUnion(db, fatherId, motherId);
    if (links.isEmpty) {
      await db.insert('family_children', <String, dynamic>{
        'family_id': familyId,
        'child_id': memberId,
        'relation_type': 'birth',
      });
      return;
    }

    await db.update(
      'family_children',
      <String, dynamic>{'family_id': familyId},
      where: 'id = ?',
      whereArgs: <Object?>[links.first['id']],
    );
    for (final link in links.skip(1)) {
      await SyncDb.deleteRow(db, 'family_children', link['id']);
    }
  }

  /// Партнёр нужного типа: один союз «в браке» и один «в разводе».
  Future<void> _savePartner(
    Database db,
    int memberId,
    int? partnerId,
    String type,
  ) async {
    final rows = await db.query(
      'families',
      where: '(partner_a_id = ? OR partner_b_id = ?) AND type = ?',
      whereArgs: <Object?>[memberId, memberId, type],
      limit: 1,
    );

    if (partnerId == null) {
      if (rows.isEmpty) return;
      // Союз не удаляем: в нём могут быть дети.
      await db.update(
        'families',
        <String, dynamic>{'partner_a_id': memberId, 'partner_b_id': null},
        where: 'id = ?',
        whereArgs: <Object?>[rows.first['id']],
      );
      return;
    }

    if (rows.isEmpty) {
      await db.insert('families', <String, dynamic>{
        'partner_a_id': memberId,
        'partner_b_id': partnerId,
        'type': type,
      });
      return;
    }

    await db.update(
      'families',
      <String, dynamic>{
        'partner_a_id': memberId,
        'partner_b_id': partnerId,
      },
      where: 'id = ?',
      whereArgs: <Object?>[rows.first['id']],
    );
  }

  /// Находит союз пары (в любом порядке) или создаёт новый.
  Future<int> _ensureUnion(Database db, int? aId, int? bId) async {
    final rows = await db.query('families');
    for (final row in rows) {
      final a = row['partner_a_id'] as int?;
      final b = row['partner_b_id'] as int?;
      if ((a == aId && b == bId) || (a == bId && b == aId)) {
        return row['id'] as int;
      }
    }
    return db.insert('families', <String, dynamic>{
      'partner_a_id': aId,
      'partner_b_id': bId,
      'type': 'married',
    });
  }

  /// Проверяет, является ли [candidateId] потомком [ancestorId].
  /// Нужно, чтобы нельзя было сделать отцом собственного внука.
  Future<bool> _isDescendant(int candidateId, int ancestorId) async {
    if (candidateId == ancestorId) return true;

    final db = await DatabaseHelper.instance.database;
    final visited = <int>{ancestorId};
    var frontier = <int>[ancestorId];

    for (var depth = 0; depth < 30 && frontier.isNotEmpty; depth++) {
      final next = <int>[];

      for (final personId in frontier) {
        // Потомки — дети всех союзов, где человек является партнёром.
        final unions = await db.query(
          'families',
          where: 'partner_a_id = ? OR partner_b_id = ?',
          whereArgs: <Object?>[personId, personId],
        );

        for (final union in unions) {
          final children = await db.query(
            'family_children',
            where: 'family_id = ?',
            whereArgs: <Object?>[union['id']],
          );
          for (final child in children) {
            final childId = child['child_id'] as int?;
            if (childId == null) continue;
            if (childId == candidateId) return true;
            if (visited.add(childId)) next.add(childId);
          }
        }
      }

      frontier = next;
    }

    return false;
  }

  /// Строки для профиля: «Отец: …», «Дети: …».
  Future<List<String>> _relationSummary(int? memberId) async {
    if (memberId == null) return const <String>[];

    final db = await DatabaseHelper.instance.database;

    final members = await db.query('family_members');
    final names = <int, String>{};
    for (final row in members) {
      final id = row['id'] as int?;
      final name = row['name'] as String?;
      if (id != null && name != null) names[id] = name;
    }

    String? fatherName;
    String? motherName;
    String? spouseName;
    String? exSpouseName;
    String? godfatherName;
    String? godmotherName;
    final children = <String>[];

    // Родители: семья, в которой человек записан ребёнком.
    final links = await db.query(
      'family_children',
      where: 'child_id = ?',
      whereArgs: <Object?>[memberId],
      limit: 1,
    );
    if (links.isNotEmpty) {
      final familyId = links.first['family_id'] as int?;
      final family = familyId == null
          ? const <Map<String, Object?>>[]
          : await db.query(
              'families',
              where: 'id = ?',
              whereArgs: <Object?>[familyId],
              limit: 1,
            );
      if (family.isNotEmpty) {
        fatherName = names[family.first['partner_a_id'] as int?];
        motherName = names[family.first['partner_b_id'] as int?];
      }
    }

    // Партнёры и дети — из союзов.
    final unions = await db.query(
      'families',
      where: 'partner_a_id = ? OR partner_b_id = ?',
      whereArgs: <Object?>[memberId, memberId],
    );
    for (final union in unions) {
      final aId = union['partner_a_id'] as int?;
      final bId = union['partner_b_id'] as int?;
      final otherId = aId == memberId ? bId : aId;
      final partnerName = otherId == null ? null : names[otherId];
      if (partnerName != null && partnerName.isNotEmpty) {
        if ((union['type'] as String?) == 'divorced') {
          exSpouseName ??= partnerName;
        } else {
          spouseName ??= partnerName;
        }
      }

      final kids = await db.query(
        'family_children',
        where: 'family_id = ?',
        whereArgs: <Object?>[union['id']],
      );
      for (final kid in kids) {
        final childName = names[kid['child_id'] as int?];
        if (childName != null && childName.isNotEmpty) children.add(childName);
      }
    }

    // Крёстные остаются в старой таблице: к союзам они не относятся.
    final godparents = await db.query(
      'relations',
      where: "b_id = ? AND (type = 'godfather' OR type = 'godmother')",
      whereArgs: <Object?>[memberId],
    );
    for (final row in godparents) {
      final name = names[row['a_id'] as int?];
      if (name == null || name.isEmpty) continue;
      if (row['type'] == 'godfather') {
        godfatherName = name;
      } else {
        godmotherName = name;
      }
    }

    final lines = <String>[];
    if (fatherName != null) lines.add('Отец: $fatherName');
    if (motherName != null) lines.add('Мать: $motherName');
    if (godfatherName != null) lines.add('Крёстный отец: $godfatherName');
    if (godmotherName != null) lines.add('Крёстная мать: $godmotherName');
    if (spouseName != null) lines.add('Супруг(а): $spouseName');
    if (exSpouseName != null) lines.add('Бывший супруг(а): $exSpouseName');
    if (children.isNotEmpty) lines.add('Дети: ${children.join(', ')}');

    return lines;
  }

  /// Ищет и объединяет дубли в древе (одинаковое имя и дата рождения).
  Future<void> _findDuplicates() async {
    final groups = await findDuplicateMembers();
    if (!mounted) return;

    if (groups.isEmpty) {
      _showMessage('Дублей не найдено');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Найдены дубли'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Записи с одинаковым именем. Если это один человек — '
                'объединим их в одну, связи перейдут к ней.',
                style: TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 12),
              ...groups.map(
                (group) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '• ${duplicateGroupLabel(group)}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Связи (родители, супруг, дети) перейдут к оставшейся записи.',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Объединить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    var removed = 0;
    for (final group in groups) {
      removed += await mergeDuplicateGroup(group);
    }
    AppEvents.dataChanged();
    await _loadMembers();
    if (!mounted) return;
    _showMessage('Удалено дублей: $removed');
  }

  Future<void> _deleteMember(Map<String, dynamic> member) async {
    final name = _asString(member['name']);

    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить?'),
        content: Text('Удалить "$name" из семьи?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Удалить', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final db = await DatabaseHelper.instance.database;
    final birthdayId = member['birthday_id'] as int?;

    await SyncDb.deleteRow(db, 'family_members', member['id']);

    // Если на эту дату рождения больше никто не ссылается — убираем и её,
    // чтобы в «Днях рождения» не оставался дубль.
    if (birthdayId != null) {
      final count = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(*) FROM family_members WHERE birthday_id = ?',
            [birthdayId],
          )) ??
          0;
      if (count == 0) {
        await SyncDb.deleteRow(db, 'birthdays', birthdayId);
      }
    }

    await _loadMembers();
  }

  Widget _buildMemberCard(Map<String, dynamic> member) {
    final photoPath = member['photo_path'] as String?;
    final name = _asString(member['name']);
    final relation = _asString(member['relation']);
    final myId = _myMemberSyncId;
    final isMe = myId != null && myId.isNotEmpty && member['sync_id'] == myId;
    final bdayDate = member['bday_date'] as String?;
    final age = _ageText(bdayDate);
    final birthDate = _parseDate(bdayDate);
    final deathDate = _parseDate(member['death_date'] as String?);
    final shortName = _splitFullName(name)['name'] ?? '';
    final hasPhoto = photoPath != null && File(photoPath).existsSync();

    return Slidable(
      key: ValueKey('member-${member['id']}'),
      endActionPane: ActionPane(
        motion: const DrawerMotion(),
        extentRatio: 0.3,
        children: [
          SlidableAction(
            onPressed: (_) => _deleteMember(member),
            backgroundColor: Colors.red,
            foregroundColor: Colors.white,
            icon: Icons.delete,
            label: 'Удалить',
          ),
        ],
      ),
      child: InkWell(
        onTap: () => _showProfile(member),
        borderRadius: BorderRadius.circular(12),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(8.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (hasPhoto)
                  CircleAvatar(
                    radius: 35,
                    backgroundImage: FileImage(File(photoPath)),
                  )
                else
                  CircleAvatar(
                    radius: 35,
                    backgroundColor: Colors.teal.shade100,
                    child: Text(
                      shortName.isEmpty ? '?' : shortName[0].toUpperCase(),
                      style: const TextStyle(fontSize: 24, color: Colors.teal),
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  name,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                    color: deathDate != null ? Colors.grey : null,
                  ),
                ),
                if (isMe)
                  const Text(
                    'Это вы',
                    style: TextStyle(
                      color: Colors.teal,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                else if (relation.isNotEmpty)
                  Text(
                    relation,
                    style: const TextStyle(color: Colors.grey, fontSize: 12),
                  ),
                if (deathDate != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      lifespanText(bdayDate, member['death_date'] as String?),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.brown,
                      ),
                    ),
                  ),
                const SizedBox(height: 4),
                if (birthDate != null) ...[
                  Text(
                    '🎂 ${_formatDate(birthDate)}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Colors.teal,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (age.isNotEmpty)
                    Text(
                      age,
                      style: const TextStyle(fontSize: 11, color: Colors.grey),
                    ),
                ] else
                  const Text(
                    'Нет даты рождения',
                    style: TextStyle(fontSize: 11, color: Colors.grey),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Моя семья'),
        actions: [
          IconButton(
            tooltip: 'Фамильное древо',
            icon: const Icon(Icons.account_tree, color: Colors.teal),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const FamilyTreeScreen(),
                ),
              );
            },
          ),
          IconButton(
            tooltip: 'Найти дубли',
            icon: const Icon(Icons.merge_type, color: Colors.teal),
            onPressed: _findDuplicates,
          ),
          TextButton.icon(
            icon: const Icon(Icons.card_giftcard, color: Colors.teal),
            label: const Text(
              'Wishlist',
              style: TextStyle(fontSize: 16, color: Colors.teal),
            ),
            onPressed: () => _openWishlist(),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Поиск по имени или родству',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              onChanged: (value) => setState(() => _query = value.trim()),
            ),
          ),
          Expanded(
            child: _members.isEmpty
                ? const Center(
                    child: Text(
                      'В семье пока никого нет. Добавьте первого!',
                      textAlign: TextAlign.center,
                    ),
                  )
                : _visibleMembers.isEmpty
                    ? const Center(
                        child: Text(
                          'Никого не найдено',
                          textAlign: TextAlign.center,
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadMembers,
                        child: GridView.builder(
                          padding: const EdgeInsets.all(16),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 16,
                            mainAxisSpacing: 16,
                            childAspectRatio: 0.7,
                          ),
                          itemCount: _visibleMembers.length,
                          itemBuilder: (context, index) =>
                              _buildMemberCard(_visibleMembers[index]),
                        ),
                      ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddEditDialog(),
        child: const Icon(Icons.person_add),
      ),
    );
  }
}





