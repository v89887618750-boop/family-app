import 'package:flutter/material.dart';

/// Рубрики газеты: фиксированный набор из ТЗ.
enum GazetteCategory {
  news('news', 'Новости', Icons.newspaper, Color(0xFF6F7B75)),
  deals('deals', 'Дела', Icons.task_alt, Color(0xFF3D6FD6)),
  purchases('purchases', 'Покупки', Icons.shopping_cart, Color(0xFF2E7D6B)),
  important('important', 'Важное', Icons.warning_amber_rounded, Color(0xFFC0392B)),
  money('money', 'Деньги', Icons.savings, Color(0xFFD98324)),
  greetings('greetings', 'Поздравления', Icons.celebration, Color(0xFF7B4FB8)),
  memories('memories', 'Воспоминания', Icons.photo_camera, Color(0xFFD65A8C)),
  help('help', 'Помощь', Icons.support_agent, Color(0xFF1F9E8F));

  const GazetteCategory(this.code, this.label, this.icon, this.color);

  final String code;
  final String label;
  final IconData icon;
  final Color color;

  static GazetteCategory byCode(String? code) {
    for (final category in GazetteCategory.values) {
      if (category.code == code) return category;
    }
    return GazetteCategory.news;
  }
}

/// Быстрые реакции из ТЗ.
enum GazetteReaction {
  like('like', '👍'),
  love('love', '❤️'),
  ok('ok', '👌'),
  sad('sad', '😢');

  const GazetteReaction(this.code, this.emoji);

  final String code;
  final String emoji;

  static GazetteReaction? byCode(String? code) {
    for (final reaction in GazetteReaction.values) {
      if (reaction.code == code) return reaction;
    }
    return null;
  }
}
