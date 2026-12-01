import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../services/recipe_service.dart';
import '../utils/app_settings.dart';

/// «Кухня»: поиск рецептов в TheMealDB и сохранение их в семейный блокнот.
///
/// Тексты приходят на английском — сервис их не переводит, поэтому в
/// интерфейсе это честно подписано.
class RecipesScreen extends StatefulWidget {
  const RecipesScreen({super.key});

  @override
  State<RecipesScreen> createState() => _RecipesScreenState();
}

class _RecipesScreenState extends State<RecipesScreen> {
  final TextEditingController _controller = TextEditingController();
  List<Recipe> _recipes = <Recipe>[];
  bool _loading = false;
  String? _error;
  bool _started = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final query = _controller.text.trim();
    if (query.isEmpty) return;

    setState(() {
      _loading = true;
      _error = null;
      _started = true;
    });
    final found = await RecipeService.search(query);
    if (!mounted) return;
    setState(() {
      _recipes = found;
      _loading = false;
      _error = found.isEmpty ? 'Ничего не нашли по запросу «$query»' : null;
    });
  }

  Future<void> _random() async {
    setState(() {
      _loading = true;
      _error = null;
      _started = true;
    });
    final recipe = await RecipeService.random();
    if (!mounted) return;
    if (recipe == null) {
      setState(() {
        _loading = false;
        _error = 'Не удалось получить рецепт. Проверьте интернет.';
      });
      return;
    }
    setState(() {
      _loading = false;
      _recipes = <Recipe>[recipe];
    });
    _openDetails(recipe);
  }

  Future<void> _saveToNotes(Recipe recipe) async {
    try {
      final roomId = await AppSettings.myRoomSyncId();
      final db = await DatabaseHelper.instance.database;
      await db.insert('notes', <String, dynamic>{
        'title': recipe.name,
        'content': recipe.toNoteContent(),
        'category': 'Рецепт',
        'date': DateTime.now().toIso8601String(),
        'color': Colors.lightBlue.shade100.value,
        'room_id': roomId,
        'shared': 1,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Рецепт сохранён в блокнот')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Не удалось сохранить: $e')),
      );
    }
  }

  void _openDetails(Recipe recipe) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                recipe.name,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                [recipe.area, recipe.category]
                    .where((e) => e.isNotEmpty)
                    .join(' · '),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (recipe.ingredients.isNotEmpty) ...[
                        const Text(
                          'Ингредиенты',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        ...recipe.ingredients.map(
                          (item) => Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text('• $item'),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (recipe.instructions.trim().isNotEmpty) ...[
                        const Text(
                          'Приготовление',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 4),
                        Text(recipe.instructions.trim()),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                icon: const Icon(Icons.bookmark_add_outlined),
                label: const Text('Сохранить в блокнот'),
                onPressed: () {
                  Navigator.pop(sheetContext);
                  _saveToNotes(recipe);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Кухня')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: TextField(
              controller: _controller,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              decoration: InputDecoration(
                hintText: 'Найти рецепт, например chicken',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.arrow_forward),
                  tooltip: 'Найти',
                  onPressed: _search,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.shuffle),
                    label: const Text('Что приготовить?'),
                    onPressed: _loading ? null : _random,
                  ),
                ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'TheMealDB отвечает на английском — названия и шаги '
                'придут как есть.',
                style: TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(_error!, textAlign: TextAlign.center),
                        ),
                      )
                    : !_started
                        ? const Center(
                            child: Padding(
                              padding: EdgeInsets.all(24),
                              child: Text(
                                'Введите название или нажмите '
                                '«Что приготовить?»',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          )
                        : ListView.builder(
                            padding: const EdgeInsets.all(8),
                            itemCount: _recipes.length,
                            itemBuilder: (context, index) {
                              final recipe = _recipes[index];
                              return Card(
                                child: ListTile(
                                  title: Text(recipe.name),
                                  subtitle: Text(
                                    [recipe.area, recipe.category]
                                        .where((e) => e.isNotEmpty)
                                        .join(' · '),
                                  ),
                                  trailing:
                                      const Icon(Icons.chevron_right),
                                  onTap: () => _openDetails(recipe),
                                ),
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}
