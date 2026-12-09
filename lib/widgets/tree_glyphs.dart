import 'package:flutter/material.dart';

/// Иконки-«листья» семейного дерева: то, из чего состоит семейный быт.
enum TreeGlyph {
  family(Icons.favorite, 'Семья'),
  home(Icons.home_rounded, 'Дом'),
  calendar(Icons.event_rounded, 'События'),
  shopping(Icons.shopping_cart_rounded, 'Покупки'),
  tasks(Icons.check_circle_rounded, 'Дела'),
  chat(Icons.chat_bubble_rounded, 'Чат');

  const TreeGlyph(this.icon, this.label);

  final IconData icon;
  final String label;
}
