import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../db/database_helper.dart';
import '../sync/sync_db.dart';
import '../utils/app_events.dart';
import '../utils/app_settings.dart';
import 'recipes_screen.dart';

/// Семейный блокнот: цветные заметки с поиском, категорией и фото.
class NotesScreen extends StatefulWidget {
  const NotesScreen({super.key});

  @override
  State<NotesScreen> createState() => _NotesScreenState();
}

class _NotesScreenState extends State<NotesScreen> {
  List<Map<String, dynamic>> _allNotes = [];
  List<Map<String, dynamic>> _filteredNotes = [];
  final _searchController = TextEditingController();
  String _searchQuery = '';

  /// Выбранная цветная категория (null — показываем все).
  String? _activeCategory;

  static const List<String> _categories = ['Рецепт', 'Идея', 'Список', 'Памятка'];

  /// У каждой категории свой цвет по умолчанию — так проще искать глазами.
  static const Map<String, Color> _categoryColors = <String, Color>{
    'Рецепт': Color(0xFFBBDEFB), // синий
    'Идея': Color(0xFFC8E6C9), // зелёный
    'Список': Color(0xFFFFE0B2), // оранжевый
    'Памятка': Color(0xFFF8BBD0), // розовый
  };

  static Color colorForCategory(String category) =>
      _categoryColors[category] ?? const Color(0xFFFFF9C4);

  @override
  void initState() {
    super.initState();
    AppEvents.dataVersion.addListener(_onDataChanged);
    _loadNotes();
  }

  @override
  void dispose() {
    AppEvents.dataVersion.removeListener(_onDataChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onDataChanged() {
    if (mounted) _loadNotes();
  }

  // --- Безопасные геттеры: в базе любое поле может оказаться NULL ---

  String _text(Map<String, dynamic> note, String key) {
    final value = note[key];
    if (value == null) return '';
    return value.toString();
  }

  Color _noteColor(Map<String, dynamic> note) {
    final value = note['color'];
    if (value is int) return Color(value);
    return colorForCategory(_text(note, 'category'));
  }

  Future<void> _loadNotes() async {
    final db = await DatabaseHelper.instance.database;
    final room = await AppSettings.myRoomSyncId();
    final maps = room == null
        ? await db.query('notes', orderBy: 'date DESC')
        : await db.query(
            'notes',
            where: 'room_id = ? OR room_id IS NULL OR shared = 1',
            whereArgs: [room],
            orderBy: 'date DESC',
          );
    if (!mounted) return;
    setState(() {
      _allNotes = maps;
      _filteredNotes = _applyFilters(maps, _searchQuery, _activeCategory);
    });
  }

  /// Фильтр по цветной категории и по тексту поиска одновременно.
  List<Map<String, dynamic>> _applyFilters(
    List<Map<String, dynamic>> notes,
    String query,
    String? category,
  ) {
    var result = notes;

    if (category != null) {
      result = result
          .where((note) =>
              _text(note, 'category').toLowerCase() == category.toLowerCase())
          .toList();
    }

    final q = query.trim().toLowerCase();
    if (q.isEmpty) return result;

    return result.where((note) {
      final title = _text(note, 'title').toLowerCase();
      final content = _text(note, 'content').toLowerCase();
      final noteCategory = _text(note, 'category').toLowerCase();
      return title.contains(q) ||
          content.contains(q) ||
          noteCategory.contains(q);
    }).toList();
  }

  void _onSearchChanged(String query) {
    setState(() {
      _searchQuery = query;
      _filteredNotes = _applyFilters(_allNotes, query, _activeCategory);
    });
  }

  /// Тап по цветной кнопке: повторный тап по той же — снять фильтр.
  void _onCategoryChip(String category) {
    setState(() {
      _activeCategory = _activeCategory == category ? null : category;
      _filteredNotes = _applyFilters(_allNotes, _searchQuery, _activeCategory);
    });
  }

  void _showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _showAddEditDialog({Map<String, dynamic>? note}) async {
    final titleController =
        TextEditingController(text: note == null ? '' : _text(note, 'title'));
    final contentController =
        TextEditingController(text: note == null ? '' : _text(note, 'content'));

    final savedCategory = note == null ? '' : _text(note, 'category');
    String selectedCategory = _categories.contains(savedCategory)
        ? savedCategory
        : _categories.first;

    Color selectedColor = note == null
        ? colorForCategory(selectedCategory)
        : _noteColor(note);
    String? photoPath = note == null ? null : note['photo_path'] as String?;
    bool shared = note != null && note['shared'] == 1;

    // Палитра: сначала цвета категорий (по умолчанию), затем дополнительные.
    final colors = <Color>[
      colorForCategory('Рецепт'),
      colorForCategory('Идея'),
      colorForCategory('Список'),
      colorForCategory('Памятка'),
      Colors.yellow.shade100,
      Colors.purple.shade100,
    ];

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final categoryItems = <String>[..._categories];
          if (!categoryItems.contains(selectedCategory)) {
            categoryItems.insert(0, selectedCategory);
          }

          return AlertDialog(
            title: Text(note == null ? 'Новая заметка' : 'Редактировать'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (photoPath != null && File(photoPath!).existsSync())
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Image.file(File(photoPath!), height: 120),
                    ),
                  TextButton.icon(
                    onPressed: () async {
                      final picked = await ImagePicker()
                          .pickImage(source: ImageSource.gallery);
                      if (picked != null) {
                        setDialogState(() => photoPath = picked.path);
                      }
                    },
                    icon: const Icon(Icons.photo),
                    label: const Text('Прикрепить фото'),
                  ),
                  TextField(
                    controller: titleController,
                    decoration: const InputDecoration(
                      labelText: 'Заголовок (о чём заметка?)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: selectedCategory,
                    decoration: const InputDecoration(
                      labelText: 'Категория',
                      border: OutlineInputBorder(),
                    ),
                    items: categoryItems
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (value) {
                      if (value != null) {
                        setDialogState(() {
                          selectedCategory = value;
                          // цвет заметки подставляется по категории
                          selectedColor = colorForCategory(value);
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: contentController,
                    decoration: const InputDecoration(
                      labelText: 'Текст заметки',
                      border: OutlineInputBorder(),
                    ),
                    maxLines: 4,
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Цвет заметки:',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: colors.map((color) {
                      final isSelected = selectedColor.value == color.value;
                      return GestureDetector(
                        onTap: () =>
                            setDialogState(() => selectedColor = color),
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: isSelected
                                  ? Colors.black
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Поделиться со всей семьёй'),
                    subtitle: const Text(
                      'Видна во всех комнатах (например, рецепт). '
                      'Выключено — заметка только для вашей комнаты.',
                    ),
                    value: shared,
                    onChanged: (value) =>
                        setDialogState(() => shared = value),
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
                  final title = titleController.text.trim();
                  if (title.isEmpty) {
                    _showMessage('Напишите заголовок!');
                    return;
                  }

                  final content = contentController.text.trim();
                  final roomId = await AppSettings.myRoomSyncId();
                  final data = <String, dynamic>{
                    'title': title,
                    'content': content.isEmpty ? title : content,
                    'category': selectedCategory,
                    'date': DateTime.now().toIso8601String(),
                    'color': selectedColor.value,
                    'photo_path': photoPath,
                    'room_id': roomId,
                    'shared': shared ? 1 : 0,
                  };

                  try {
                    final db = await DatabaseHelper.instance.database;
                    if (note == null) {
                      await db.insert('notes', data);
                    } else {
                      await db.update(
                        'notes',
                        data,
                        where: 'id = ?',
                        whereArgs: [note['id']],
                      );
                    }
                    if (dialogContext.mounted) Navigator.pop(dialogContext);
                    await _loadNotes();
                  } catch (e) {
                    _showMessage('Ошибка: $e');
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

  Future<void> _deleteNote(Map<String, dynamic> note) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Удалить?'),
        content: const Text('Удалить эту заметку?'),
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
    await SyncDb.deleteRow(db, 'notes', note['id']);
    await _loadNotes();
  }

  Widget _buildNoteCard(Map<String, dynamic> note) {
    final photoPath = note['photo_path'];
    final hasPhoto = photoPath is String &&
        photoPath.isNotEmpty &&
        File(photoPath).existsSync();

    return GestureDetector(
      onTap: () => _showAddEditDialog(note: note),
      onLongPress: () => _deleteNote(note),
      child: Card(
        color: _noteColor(note),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (hasPhoto)
              Image.file(
                File(photoPath),
                width: double.infinity,
                height: 80,
                fit: BoxFit.cover,
              ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _text(note, 'title'),
                      // фон заметки всегда пастельный (светлый), поэтому текст
                      // делаем тёмным — иначе в тёмной теме он был белым на белом
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: Colors.black87,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black12,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        _text(note, 'category').isEmpty
                            ? 'Разное'
                            : _text(note, 'category'),
                        style: const TextStyle(
                          fontSize: 10,
                          color: Colors.black87,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: Text(
                        _text(note, 'content'),
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.black87,
                        ),
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Семейный блокнот'),
        actions: [
          IconButton(
            tooltip: 'Кухня: рецепты',
            icon: const Icon(Icons.restaurant_menu),
            onPressed: () async {
              await Navigator.push(
                context,
                MaterialPageRoute(builder: (context) => const RecipesScreen()),
              );
              // Из «Кухни» рецепт мог уехать в блокнот — перечитываем список.
              await _loadNotes();
            },
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(118),
          child: Column(
            children: [
              // Цветные кнопки категорий: тап — фильтр, повторный тап — сброс
              SizedBox(
                height: 46,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  children: _categories.map((category) {
                    final isActive = _activeCategory == category;
                    final color = colorForCategory(category);
                    // Подпись невыбранного чипа должна читаться на тёмном фоне:
                    // раньше она всегда была почти чёрной и сливалась.
                    final isDark =
                        Theme.of(context).brightness == Brightness.dark;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        selected: isActive,
                        label: Text(category),
                        avatar: CircleAvatar(backgroundColor: color),
                        selectedColor: color,
                        checkmarkColor: Colors.black87,
                        labelStyle: TextStyle(
                          fontWeight:
                              isActive ? FontWeight.bold : FontWeight.normal,
                          color: isActive
                              ? Colors.black87
                              : (isDark ? Colors.white70 : Colors.black87),
                        ),
                        onSelected: (_) => _onCategoryChip(category),
                      ),
                    );
                  }).toList(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: TextField(
                  controller: _searchController,
                  onChanged: _onSearchChanged,
                  decoration: InputDecoration(
                    hintText: 'Поиск по заметкам...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: Theme.of(context).cardColor,
                    contentPadding: EdgeInsets.zero,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(30),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      body: _filteredNotes.isEmpty
          ? Center(
              child: Text(
                _searchQuery.isEmpty && _activeCategory == null
                    ? 'Заметок пока нет. Нажмите +, чтобы создать!'
                    : 'Ничего не найдено',
                textAlign: TextAlign.center,
              ),
            )
          : GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: 0.85,
              ),
              itemCount: _filteredNotes.length,
              itemBuilder: (context, index) =>
                  _buildNoteCard(_filteredNotes[index]),
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => _showAddEditDialog(),
        child: const Icon(Icons.add),
      ),
    );
  }
}
