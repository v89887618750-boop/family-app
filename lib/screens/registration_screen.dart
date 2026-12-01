import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../db/database_helper.dart';
import '../utils/app_settings.dart';
import '../widgets/who_am_i.dart';

class RegistrationScreen extends StatefulWidget {
  final VoidCallback onRegistrationComplete;
  const RegistrationScreen({super.key, required this.onRegistrationComplete});

  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  final _surnameController = TextEditingController();
  final _nameController = TextEditingController();
  final _patronymicController = TextEditingController();
  final _maidenNameController = TextEditingController();
  String? _photoPath;

  int? _selectedDay;
  int? _selectedMonth;
  int? _selectedYear;

  final List<String> _months = [
    'Январь', 'Февраль', 'Март', 'Апрель', 'Май', 'Июнь',
    'Июль', 'Август', 'Сентябрь', 'Октябрь', 'Ноябрь', 'Декабрь'
  ];

  /// Члены семьи, уже известные приложению (в том числе приехавшие из облака).
  /// Если список не пуст, регистрация сначала предлагает выбрать себя.
  List<Map<String, dynamic>> _existing = const [];

  @override
  void initState() {
    super.initState();
    _loadExisting();
    // Первая синхронизация может закончиться позже первого кадра — проверяем
    // ещё раз, иначе дубль появится как раз на «медленном» телефоне.
    Future<void>.delayed(const Duration(seconds: 4), () {
      if (mounted) _loadExisting();
    });
  }

  Future<void> _loadExisting() async {
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('family_members', orderBy: 'name ASC');
      if (!mounted) return;
      setState(() => _existing = rows);
    } catch (_) {
      // База ещё не готова — просто не показываем предложение.
    }
  }

  /// «Я уже есть в семье»: выбираем себя среди существующих и не создаём дубль.
  Future<void> _pickExisting() async {
    final picked = await askWhoAmI(context);
    if (!picked) return;

    final name = await AppSettings.myMemberName();
    final syncId = await AppSettings.myMemberSyncId();
    if (name == null || name.isEmpty || syncId == null) return;

    // Дату рождения берём у выбранного человека, чтобы профиль был полным.
    String? date;
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query(
        'family_members',
        where: 'sync_id = ?',
        whereArgs: [syncId],
        limit: 1,
      );
      final birthdayId = rows.isEmpty ? null : rows.first['birthday_id'];
      if (birthdayId != null) {
        final bday = await db.query(
          'birthdays',
          where: 'id = ?',
          whereArgs: [birthdayId],
          limit: 1,
        );
        if (bday.isNotEmpty) date = bday.first['date'] as String?;
      }
    } catch (_) {
      // Дата необязательна — без неё профиль всё равно рабочий.
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('my_name', name);
    if (date != null && date.isNotEmpty) {
      await prefs.setString('my_date', date);
    }

    if (mounted) widget.onRegistrationComplete();
  }

  /// Спрашивает, новый ли это человек, когда в семье уже что-то есть.
  /// Возвращает true, если профиль действительно нужно создавать.
  Future<bool> _confirmNewMember() async {
    if (_existing.isEmpty) return true;
    if (!mounted) return true;

    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Вы уже есть в семье?'),
        content: Text(
          'В приложении уже есть записи о членах семьи: '
          '${_existing.length}. Если вы один из них, выберите себя — '
          'иначе в древе появится дубль «Я».',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'pick'),
            child: const Text('Выбрать себя'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'new'),
            child: const Text('Меня там нет'),
          ),
        ],
      ),
    );

    if (choice == 'pick') {
      await _pickExisting();
      return false;
    }
    return choice == 'new';
  }

  Future<void> _saveProfile() async {
    if (_surnameController.text.trim().isEmpty || 
        _nameController.text.trim().isEmpty || 
        _selectedDay == null || _selectedMonth == null || _selectedYear == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Пожалуйста, заполните Фамилию, Имя и Дату рождения')),
      );
      return;
    }

    // Если в приложении уже есть члены семьи (например, приехали из облака),
    // сначала спрашиваем, не один ли из них это человек.
    if (!await _confirmNewMember()) return;
    if (!mounted) return;

    String fullName = '${_surnameController.text.trim()} ${_nameController.text.trim()}';
    if (_patronymicController.text.trim().isNotEmpty) {
      fullName += ' ${_patronymicController.text.trim()}';
    }
    if (_maidenNameController.text.trim().isNotEmpty) {
      fullName += ' (${_maidenNameController.text.trim()})';
    }

    String formattedDate = '${_selectedDay.toString().padLeft(2, '0')}-${_selectedMonth.toString().padLeft(2, '0')}-$_selectedYear';

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('my_name', fullName);
    await prefs.setString('my_date', formattedDate);
    if (_photoPath != null) await prefs.setString('my_photo', _photoPath!);

    final db = await DatabaseHelper.instance.database;
    
    int bdayId = await db.insert('birthdays', {
      'name': fullName,
      'date': formattedDate,
      'category': 'Семья',
      'remind_days': 1,
      'photo_path': _photoPath,
    });

    await db.insert('family_members', {
      'name': fullName,
      // Родство здесь не «Я»: это поле синхронизируется, и тогда у каждого
      // члена семьи в древе было бы «Я». Кто вы — запоминается на устройстве
      // (AppSettings.myMemberSyncId) после выбора в списке.
      'relation': '',
      'photo_path': _photoPath,
      'birthday_id': bdayId,
    });

    // Запоминаем профиль, созданный при регистрации: если окажется,
    // что человек уже есть в древе (пришёл из облака), предложим удалить дубль.
    final created = await db.query(
      'family_members',
      where: 'birthday_id = ?',
      whereArgs: [bdayId],
      limit: 1,
    );
    if (created.isNotEmpty) {
      await AppSettings.setRegisteredMemberSyncId(
        created.first['sync_id'] as String?,
      );
    }

    widget.onRegistrationComplete();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            children: [
              const Icon(Icons.family_restroom, size: 80, color: Colors.teal),
              const SizedBox(height: 16),
              const Text('Добро пожаловать!', style: TextStyle(fontSize: 28, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),

              // Семья уже настроена на другом телефоне — предлагаем выбрать
              // себя, чтобы не заводить второго «Я» в древе.
              if (_existing.isNotEmpty) ...[
                Card(
                  color: Colors.teal.shade50,
                  child: ListTile(
                    leading: const Icon(Icons.group, color: Colors.teal),
                    title: Text('В семье уже есть записи: ${_existing.length}'),
                    subtitle: const Text(
                      'Если вы один из них — выберите себя, иначе появится дубль.',
                      style: TextStyle(fontSize: 12),
                    ),
                    trailing: TextButton(
                      onPressed: _pickExisting,
                      child: const Text('Это я'),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
              ],

              const SizedBox(height: 24),
              
              GestureDetector(
                onTap: () async {
                  final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
                  if (picked != null) setState(() => _photoPath = picked.path);
                },
                child: CircleAvatar(
                  radius: 50,
                  backgroundColor: Colors.teal.shade100,
                  backgroundImage: _photoPath != null ? FileImage(File(_photoPath!)) : null,
                  child: _photoPath == null ? const Icon(Icons.add_a_photo, size: 30, color: Colors.teal) : null,
                ),
              ),
              const SizedBox(height: 24),

              Row(
                children: [
                  Expanded(child: TextField(controller: _surnameController, decoration: const InputDecoration(labelText: 'Фамилия', border: OutlineInputBorder()))),
                  const SizedBox(width: 12),
                  Expanded(child: TextField(controller: _nameController, decoration: const InputDecoration(labelText: 'Имя', border: OutlineInputBorder()))),
                ],
              ),
              const SizedBox(height: 16),
              TextField(controller: _patronymicController, decoration: const InputDecoration(labelText: 'Отчество', border: OutlineInputBorder())),
              const SizedBox(height: 8),
              TextField(controller: _maidenNameController, decoration: const InputDecoration(labelText: 'Девичья фамилия (если есть)', border: OutlineInputBorder())),
              
              const SizedBox(height: 24),
              const Text('Дата рождения', style: TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<int>(
                      decoration: const InputDecoration(labelText: 'День', border: OutlineInputBorder()),
                      value: _selectedDay,
                      items: List.generate(31, (i) => i + 1).map((d) => DropdownMenuItem(value: d, child: Text('$d'))).toList(),
                      onChanged: (v) => setState(() => _selectedDay = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: DropdownButtonFormField<int>(
                      decoration: const InputDecoration(labelText: 'Месяц', border: OutlineInputBorder()),
                      value: _selectedMonth,
                      items: List.generate(12, (i) => i + 1).map((m) => DropdownMenuItem(value: m, child: Text(_months[m - 1]))).toList(),
                      onChanged: (v) => setState(() => _selectedMonth = v),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: DropdownButtonFormField<int>(
                      decoration: const InputDecoration(labelText: 'Год', border: OutlineInputBorder()),
                      value: _selectedYear,
                      items: List.generate(100, (i) => DateTime.now().year - i).map((y) => DropdownMenuItem(value: y, child: Text('$y'))).toList(),
                      onChanged: (v) => setState(() => _selectedYear = v),
                    ),
                  ),
                ],
              ),
              
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity, height: 50,
                child: ElevatedButton(onPressed: _saveProfile, child: const Text('Создать профиль', style: TextStyle(fontSize: 18))),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
