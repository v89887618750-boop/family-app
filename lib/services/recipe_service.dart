import 'dart:convert';

import 'package:http/http.dart' as http;

/// Рецепт из TheMealDB.
class Recipe {
  const Recipe({
    required this.id,
    required this.name,
    required this.category,
    required this.area,
    required this.instructions,
    required this.thumb,
    required this.ingredients,
  });

  final String id;
  final String name;
  final String category;
  final String area;
  final String instructions;
  final String thumb;

  /// Ингредиенты в виде «мука — 200 г».
  final List<String> ingredients;

  /// Текст для сохранения в блокнот.
  String toNoteContent() {
    final buffer = StringBuffer();
    if (ingredients.isNotEmpty) {
      buffer.writeln('Ингредиенты:');
      for (final item in ingredients) {
        buffer.writeln('• $item');
      }
      buffer.writeln();
    }
    if (instructions.trim().isNotEmpty) {
      buffer.writeln('Приготовление:');
      buffer.write(instructions.trim());
    }
    if (area.isNotEmpty || category.isNotEmpty) {
      buffer.writeln();
      buffer.writeln();
      buffer.write([area, category].where((e) => e.isNotEmpty).join(' · '));
    }
    return buffer.toString().trim();
  }
}

/// Клиент TheMealDB (бесплатный тестовый ключ «1»).
///
/// Тексты рецептов приходят на английском — сервис не переводит их сам.
class RecipeService {
  const RecipeService._();

  static const String _base = 'https://www.themealdb.com/api/json/v1/1';

  /// Поиск по названию.
  static Future<List<Recipe>> search(String query) async {
    final body = await _get('search.php?s=${Uri.encodeQueryComponent(query)}');
    return body == null ? const <Recipe>[] : parseMeals(body);
  }

  /// Случайный рецепт — для кнопки «Что приготовить?».
  static Future<Recipe?> random() async {
    final body = await _get('random.php');
    if (body == null) return null;
    final meals = parseMeals(body);
    return meals.isEmpty ? null : meals.first;
  }

  /// Разбор ответа API. Вынесен отдельно: тестируется без сети.
  static List<Recipe> parseMeals(String body) {
    final Object? decoded;
    try {
      decoded = jsonDecode(body);
    } catch (_) {
      return const <Recipe>[];
    }
    if (decoded is! Map) return const <Recipe>[];

    final meals = decoded['meals'];
    if (meals is! List) return const <Recipe>[];

    final result = <Recipe>[];
    for (final item in meals) {
      if (item is! Map) continue;
      final id = item['idMeal'];
      final name = item['strMeal'];
      if (id is! String || id.isEmpty) continue;
      if (name is! String || name.isEmpty) continue;

      final ingredients = <String>[];
      for (var index = 1; index <= 20; index++) {
        final ingredient =
            (item['strIngredient$index'] ?? '').toString().trim();
        if (ingredient.isEmpty) continue;
        final measure = (item['strMeasure$index'] ?? '').toString().trim();
        ingredients.add(measure.isEmpty ? ingredient : '$ingredient — $measure');
      }

      result.add(
        Recipe(
          id: id,
          name: name,
          category: (item['strCategory'] ?? '').toString(),
          area: (item['strArea'] ?? '').toString(),
          instructions: (item['strInstructions'] ?? '').toString(),
          thumb: (item['strMealThumb'] ?? '').toString(),
          ingredients: ingredients,
        ),
      );
    }
    return result;
  }

  static Future<String?> _get(String path) async {
    try {
      final response = await http
          .get(Uri.parse('$_base/$path'))
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) return null;
      // Декодируем байты сами: без charset в заголовке http берёт latin1.
      return utf8.decode(response.bodyBytes);
    } catch (_) {
      return null;
    }
  }
}
