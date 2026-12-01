import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/database_helper.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import '../utils/person_utils.dart';

/// Редактирование собственного профиля (владельца списка).
///
/// Раньше имя набиралось только при первом запуске, и исправить, например,
/// фамилию с маленькой буквы было невозможно. Теперь профиль открывается
/// из «Настроек» и правится: имя сохраняется в SharedPreferences, а связанная
/// запись в «Семье» и «Днях рождения» обновляется.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _surnameController = TextEditingController();
  final _nameController = TextEditingController();
  final _patronymicController = TextEditingController();
  final _maidenController = TextEditingController();

  String? _photoPath;
  int? _day;
  int? _month;
  int? _year;
  bool _loading = true;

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
    _load();
  }

  @override
  void dispose() {
    _surnameController.dispose();
    _nameController.dispose();
    _patronymicController.dispose();
    _maidenController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final fullName = prefs.getString('my_name') ?? '';
    final date = prefs.getString('my_date') ?? '';

    final parts = splitFullName(fullName);
    _surnameController.text = parts['surname'] ?? '';
    _nameController.text = parts['name'] ?? '';
    _patronymicController.text = parts['patronymic'] ?? '';
    _maidenController.text = parts['maiden'] ?? '';
    _photoPath = prefs.getString('my_photo');

    final parsed = parseFlexibleDate(date);
    _day = parsed?.day;
    _month = parsed?.month;
    _year = parsed?.year;

    if (!mounted) return;
    setState(() => _loading = false);
  }

  /// Приводит слово к виду «Волков»: первая буква большая, остальные маленькие.
  static String _capitalize(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    final lower = trimmed.toLowerCase();
    return lower[0].toUpperCase() + lower.substring(1);
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _save() async {
    final surname = _capitalize(_surnameController.text);
    final name = _capitalize(_nameController.text);
    final patronymic = _capitalize(_patronymicController.text);
    final maiden = _capitalize(_maidenController.text);

    if (surname.isEmpty && name.isEmpty) {
      _showMessage('Введите хотя бы имя и фамилию');
      return;
    }

    var fullName = [surname, name, patronymic].where((p) => p.isNotEmpty).join(' ');
    if (maiden.isNotEmpty) {
      fullName = '$fullName ($maiden)';
    }

    String? dateStr;
    if (_day != null && _month != null && _year != null) {
      dateStr = storageDate(DateTime(_year!, _month!, _day!));
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('my_name', fullName);
      if (dateStr != null) {
        await prefs.setString('my_date', dateStr);
      }
      if (_photoPath != null) {
        await prefs.setString('my_photo', _photoPath!);
      }

      final db = await DatabaseHelper.instance.database;

      // «Кто я» ищем по локальной метке, а не по полю relation: relation
      // синхронизируется, и «Я» там оказывалось у каждого члена семьи.
      final myId = await AppSettings.myMemberSyncId();
      var rows = <Map<String, dynamic>>[];
      if (myId != null && myId.isNotEmpty) {
        final found = await db.query(
          'family_members',
          where: 'sync_id = ?',
          whereArgs: <Object?>[myId],
          limit: 1,
        );
        rows = found.map(Map<String, dynamic>.from).toList();
      }

      if (rows.isEmpty) {
        int? birthdayId;
        if (dateStr != null) {
          birthdayId = await db.insert('birthdays', {
            'name': fullName,
            'date': dateStr,
            'category': 'Семья',
            'remind_days': 1,
            'photo_path': _photoPath,
          });
        }
        final createdId = await db.insert('family_members', {
          'name': fullName,
          'relation': '',
          'photo_path': _photoPath,
          'birthday_id': birthdayId,
        });

        // Раз профиль создан из «Моего профиля», он и есть владелец телефона.
        final created = await db.query(
          'family_members',
          where: 'id = ?',
          whereArgs: <Object?>[createdId],
          limit: 1,
        );
        if (created.isNotEmpty) {
          await AppSettings.setMyMember(
            created.first['sync_id'] as String?,
            fullName,
          );
        }
      } else {
        final row = rows.first;
        final memberId = row['id'] as int?;
        var birthdayId = row['birthday_id'] as int?;

        await db.update(
          'family_members',
          {'name': fullName, 'photo_path': _photoPath},
          where: 'id = ?',
          whereArgs: [memberId],
        );

        if (dateStr != null) {
          if (birthdayId == null) {
            birthdayId = await db.insert('birthdays', {
              'name': fullName,
              'date': dateStr,
              'category': 'Семья',
              'remind_days': 1,
              'photo_path': _photoPath,
            });
            await db.update(
              'family_members',
              {'birthday_id': birthdayId},
              where: 'id = ?',
              whereArgs: [memberId],
            );
          } else {
            await db.update(
              'birthdays',
              {
                'name': fullName,
                'date': dateStr,
                'photo_path': _photoPath,
              },
              where: 'id = ?',
              whereArgs: [birthdayId],
            );
          }
        }
      }

      AppEvents.dataChanged();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _showMessage('Ошибка сохранения: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    const border = OutlineInputBorder();

    return Scaffold(
      appBar: AppBar(title: const Text('Мой профиль')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Center(
                  child: GestureDetector(
                    onTap: () async {
                      final picked = await ImagePicker()
                          .pickImage(source: ImageSource.gallery);
                      if (picked != null) {
                        setState(() => _photoPath = picked.path);
                      }
                    },
                    child: CircleAvatar(
                      radius: 50,
                      backgroundColor: Colors.teal.shade100,
                      backgroundImage: _photoPath != null &&
                              File(_photoPath!).existsSync()
                          ? FileImage(File(_photoPath!))
                          : null,
                      child: _photoPath == null ||
                              !File(_photoPath!).existsSync()
                          ? const Icon(
                              Icons.add_a_photo,
                              size: 30,
                              color: Colors.teal,
                            )
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Center(
                  child: Text(
                    'Нажмите на фото, чтобы сменить',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _surnameController,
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
                        controller: _nameController,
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
                TextField(
                  controller: _patronymicController,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Отчество',
                    border: border,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _maidenController,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Девичья фамилия (если есть)',
                    border: border,
                  ),
                ),
                const SizedBox(height: 20),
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
                        value: _day,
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
                        onChanged: (value) => setState(() => _day = value),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: DropdownButtonFormField<int>(
                        value: _month,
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
                        onChanged: (value) => setState(() => _month = value),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 2,
                      child: DropdownButtonFormField<int>(
                        value: _year,
                        decoration: const InputDecoration(
                          labelText: 'Год',
                          border: border,
                        ),
                        items:
                            List.generate(100, (i) => DateTime.now().year - i)
                                .map((y) => DropdownMenuItem(
                                      value: y,
                                      child: Text('$y'),
                                    ))
                                .toList(),
                        onChanged: (value) => setState(() => _year = value),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                SizedBox(
                  height: 50,
                  child: ElevatedButton(
                    onPressed: _save,
                    child: const Text(
                      'Сохранить',
                      style: TextStyle(fontSize: 16),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
              ],
            ),
    );
  }
}
