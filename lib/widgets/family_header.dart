import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'family_tree_art.dart';

/// Действие в кружке на ветвях дерева.
class FamilyTreeAction {
  const FamilyTreeAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// Шапка «Наша семья»: большое дерево, а на ветвях — кружки с разделами
/// приложения (календарь, астро, покупки, дела, вишлист, заметки, настройки).
class FamilyHeader extends StatelessWidget {
  const FamilyHeader({
    super.key,
    required this.greeting,
    required this.firstName,
    this.photoPath,
    this.onCalendar,
    this.onSettings,
    this.onFamilyTap,
    this.actions = const <FamilyTreeAction>[],
  });

  final String greeting;
  final String firstName;
  final String? photoPath;
  final VoidCallback? onCalendar;
  final VoidCallback? onSettings;
  final VoidCallback? onFamilyTap;
  final List<FamilyTreeAction> actions;

  /// Восемь мест для кружков вокруг кроны.
  static const List<Alignment> _spots = <Alignment>[
    Alignment(0.00, -0.86),
    Alignment(-0.62, -0.66),
    Alignment(0.62, -0.66),
    Alignment(-0.95, -0.28),
    Alignment(0.95, -0.28),
    Alignment(-0.72, 0.06),
    Alignment(0.72, 0.06),
    Alignment(0.00, -0.30),
  ];

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      height: 336,
      decoration: BoxDecoration(
        gradient: isDark ? AppTheme.headerDark : AppTheme.headerLight,
        borderRadius: BorderRadius.circular(30),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: (isDark ? AppTheme.darkPrimary : AppTheme.lightPrimary)
                .withOpacity(0.28),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Дерево.
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: FamilyTreePainter(
                  growth: 1,
                  trunkColor: Colors.white.withOpacity(isDark ? 0.5 : 0.72),
                  leafColor: Colors.white.withOpacity(0.16),
                  leafAccent: (isDark ? AppTheme.darkMint : Colors.white)
                      .withOpacity(0.26),
                  showBackdrop: true,
                  backdropColor: Colors.white.withOpacity(0.06),
                ),
              ),
            ),
          ),

          // Верхняя строка.
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 10, 0),
            child: Row(
              children: [
                GestureDetector(
                  onTap: onFamilyTap,
                  child: const Row(
                    children: [
                      Text(
                        'Наша семья',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      SizedBox(width: 4),
                      Icon(Icons.expand_more, color: Colors.white70, size: 18),
                    ],
                  ),
                ),
                const Spacer(),
                if (onSettings != null)
                  IconButton(
                    tooltip: 'Настройки',
                    icon: const Icon(Icons.settings,
                        color: Colors.white70, size: 20),
                    onPressed: onSettings,
                  ),
                if (onCalendar != null)
                  IconButton(
                    tooltip: 'Календарь',
                    icon: const Icon(Icons.notifications_none,
                        color: Colors.white70, size: 22),
                    onPressed: onCalendar,
                  ),
                const SizedBox(width: 4),
                _UserAvatar(photoPath: photoPath, radius: 19),
                const SizedBox(width: 8),
              ],
            ),
          ),

          // Кружки-разделы на ветвях.
          for (var i = 0; i < actions.length && i < _spots.length; i++)
            Align(
              alignment: _spots[i],
              child: _ActionBubble(action: actions[i], isDark: isDark),
            ),

          // Подпись внизу шапки.
          Positioned(
            left: 18,
            right: 18,
            bottom: 14,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  greeting,
                  style: const TextStyle(
                    fontSize: 11,
                    letterSpacing: 1.2,
                    color: Colors.white70,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  firstName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionBubble extends StatelessWidget {
  const _ActionBubble({required this.action, required this.isDark});

  final FamilyTreeAction action;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: action.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: action.onTap,
        child: Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(isDark ? 0.14 : 0.22),
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withOpacity(0.42),
              width: 1.2,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: Colors.black.withOpacity(0.10),
                blurRadius: 8,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: Icon(
            action.icon,
            size: 23,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}

class _UserAvatar extends StatelessWidget {
  const _UserAvatar({required this.photoPath, required this.radius});

  final String? photoPath;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final String? path = photoPath;
    final bool hasPhoto =
        path != null && path.isNotEmpty && File(path).existsSync();

    return CircleAvatar(
      radius: radius,
      backgroundColor: Colors.white24,
      backgroundImage: hasPhoto ? FileImage(File(path!)) : null,
      child: hasPhoto
          ? null
          : const Icon(Icons.person, color: Colors.white, size: 20),
    );
  }
}
