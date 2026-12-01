import 'package:flutter_test/flutter_test.dart';

import 'package:family_lists/services/recipe_service.dart';

void main() {
  group('RecipeService.parseMeals', () {
    test('собирает рецепт с ингредиентами и мерами', () {
      const body = '''
      {
        "meals": [
          {
            "idMeal": "52772",
            "strMeal": "Teriyaki Chicken Casserole",
            "strCategory": "Chicken",
            "strArea": "Japanese",
            "strInstructions": "Preheat oven to 350 F.",
            "strMealThumb": "https://example.com/1.jpg",
            "strIngredient1": "soy sauce",
            "strMeasure1": "3/4 cup",
            "strIngredient2": "chicken",
            "strMeasure2": "2",
            "strIngredient3": "  ",
            "strMeasure3": ""
          }
        ]
      }
      ''';

      final recipes = RecipeService.parseMeals(body);

      expect(recipes, hasLength(1));
      final recipe = recipes.first;
      expect(recipe.id, '52772');
      expect(recipe.name, 'Teriyaki Chicken Casserole');
      expect(recipe.area, 'Japanese');
      expect(recipe.ingredients, hasLength(2));
      expect(recipe.ingredients.first, 'soy sauce — 3/4 cup');
      expect(recipe.ingredients.last, 'chicken — 2');
    });

    test('ингредиент без меры остаётся без тире', () {
      const body = '''
      {"meals":[{"idMeal":"1","strMeal":"X","strIngredient1":"salt","strMeasure1":""}]}
      ''';

      expect(RecipeService.parseMeals(body).first.ingredients, <String>['salt']);
    });

    test('пропускает записи без идентификатора или названия', () {
      const body = '''
      {"meals":[
        {"strMeal":"Без id"},
        {"idMeal":"2"},
        {"idMeal":"3","strMeal":"Целый"}
      ]}
      ''';

      final recipes = RecipeService.parseMeals(body);
      expect(recipes, hasLength(1));
      expect(recipes.first.name, 'Целый');
    });

    test('не падает на пустом и битом ответе', () {
      expect(RecipeService.parseMeals(''), isEmpty);
      expect(RecipeService.parseMeals('null'), isEmpty);
      expect(RecipeService.parseMeals('<html></html>'), isEmpty);
      expect(RecipeService.parseMeals('{"meals":null}'), isEmpty);
    });

    test('текст для блокнота содержит ингредиенты и шаги', () {
      const body = '''
      {
        "meals": [
          {
            "idMeal": "1",
            "strMeal": "Суп",
            "strArea": "Russian",
            "strCategory": "Soup",
            "strInstructions": "Варить 20 минут.",
            "strIngredient1": "вода",
            "strMeasure1": "1 л"
          }
        ]
      }
      ''';

      final content = RecipeService.parseMeals(body).first.toNoteContent();

      expect(content, contains('Ингредиенты:'));
      expect(content, contains('вода — 1 л'));
      expect(content, contains('Приготовление:'));
      expect(content, contains('Варить 20 минут.'));
    });
  });
}
