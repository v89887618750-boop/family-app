import 'dart:io';

import 'package:flutter/material.dart';

import '../db/database_helper.dart';
import '../theme/app_theme.dart';
import 'family_tree_art.dart';
import 'tree_glyphs.dart';

/// Шапка «Наша семья» на главной: градиент, нарисованное дерево и аватары
/// членов семьи, которые «растут» на ветках.
class FamilyHeader extends StatefulWidget {
  const FamilyHeader({
    super.key,
    required this.greeting,
    required this.firstName,
    this.photoPath,
    this.onCalendar,
    this.onSettings,
    this.onFamilyTap,
  });

  final String greeting;
  final String firstName;
  final String? photoPath;
  final VoidCallback? onCalendar;
  final VoidCallback? onSettings;
  final VoidCallback? onFamilyTap;

  @override
  State<FamilyHeader> createState() => _FamilyHeaderState();
}

class _FamilyHeaderState extends State<FamilyHeader> {
  List<Map<String, dynamic>> _members = <Map<String, dynamic>>[];

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  Future<void> _loadMembers() async {
    try {
      final db = await DatabaseHelper.instance.database;
      final rows = await db.query('family_members', orderBy: 'id ASC');
      if (!mounted) return;
      setState(() => _members = rows.take(7).toList());
    } catch (_) {
      // Пустая или недоступная база — шапка рисует только иконки-листья.
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;

    return GestureDetector(
      onTap: widget.onFamilyTap,
      child: Container(
        height: 272,
        decoration: BoxDecoration(
          gradient: isDark ? AppTheme.headerDark : AppTheme.headerLight,
          borderRadius: BorderRadius.circular(28),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: (isDark ? AppTheme.darkPrimary : AppTheme.lightPrimary)
                  .withOpacity(0.25),
              blurRadius: 18,
              offset: const Offset(0, 8),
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
                    trunkColor: Colors.white.withOpacity(isDark ? 0.5 : 0.7),
                    leafColor: Colors.white.withOpacity(0.18),
                    leafAccent: (isDark ? AppTheme.darkMint : Colors.white)
                        .withOpacity(0.28),
                    showBackdrop: true,
                    backdropColor: Colors.white.withOpacity(0.06),
                  ),
                ),
              ),
            ),

            // Верхняя строка.
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 10, 0),
              child: Row(
                children: [
                  const Text(
                    'Наша семья',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.expand_more, color: Colors.white70, size: 18),
                  const Spacer(),
                  if (widget.onSettings != null)
                    IconButton(
                      tooltip: 'Настройки',
                      icon: const Icon(Icons.settings,
                          color: Colors.white70, size: 20),
                      onPressed: widget.onSettings,
                    ),
                  if (widget.onCalendar != null)
                    IconButton(
                      tooltip: 'Календарь',
                      icon: const Icon(Icons.notifications_none,
                          color: Colors.white70, size: 22),
                      onPressed: widget.onCalendar,
                    ),
                  const SizedBox(width: 4),
                  _UserAvatar(photoPath: widget.photoPath, radius: 19),
                  const SizedBox(width: 8),
                ],
              ),
            ),

            // Аватары на ветвях.
            ..._buildMemberAvatars(isDark),

            // Подпись внизу шапки.
            Positioned(
              left: 18,
              right: 18,
              bottom: 14,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.greeting,
                    style: const TextStyle(
                      fontSize: 11,
                      letterSpacing: 1.2,
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    widget.firstName,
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
      ),
    );
  }

  List<Widget> _buildMemberAvatars(bool isDark) {
    // Точки «на ветвях»: сначала верхний ряд, потом ниже.
    const List<Alignment> spots = <Alignment>[
      Alignment(0.00, -0.52),
      Alignment(-0.62, -0.20),
      Alignment(0.62, -0.20),
      Alignment(-0.88, 0.16),
      Alignment(0.88, 0.16),
      Alignment(-0.30, -0.02),
      Alignment(0.30, -0.02),
    ];

    final members = _members;
    final List<Widget> out = <Widget>[];

    if (members.isEmpty) {
      // Пустая семья: показываем иконки-листья.
      for (var i = 0; i < 3; i++) {
        out.add(
          Align(
            alignment: spots[i],
            child: Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.24),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white54, width: 1.2),
              ),
              child: Icon(
                TreeGlyph.values[(i + 1) % TreeGlyph.values.length].icon,
                size: 18,
                color: Colors.white,
              ),
            ),
          ),
        );
      }
      return out;
    }

    for (var i = 0; i < members.length; i++) {
      final member = members[i];
      final name = (member['name'] as String?) ?? '';
      final photo = member['photo_path'] as String?;
      out.add(
        Align(
          alignment: spots[i % spots.length],
          child: Transform.translate(
            offset: Offset(0, i.isEven ? 0 : 4),
            child: _MemberAvatar(name: name, photoPath: photo, isDark: isDark),
          ),
        ),
      );
    }
    return out;
  }
}

class _UserAvatar extends StatelessWidget {
  const _UserAvatar({required this.photoPath, required this.radius});

  final String? photoPath;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final hasPhoto = photoPath != null &&
        photoPath!.isNotEmpty &&
        File(photoPath!).existsSync();

    return CircleAvatar(
      radius: radius,
      backgroundColor: Colors.white24,
      backgroundImage: hasPhoto ? FileImage(File(photoPath!)) : null,
      child: hasPhoto
          ? null
          : const Icon(Icons.person, color: Colors.white, size: 20),
    );
  }
}

class _MemberAvatar extends StatelessWidget {
  const _MemberAvatar({
    required this.name,
    required this.photoPath,
    required this.isDark,
  });

  final String name;
  final String? photoPath;
  final bool isDark;

  String get _initials {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    final first = parts.first.substring(0, 1);
    final second = parts.length > 1 && parts[1].isNotEmpty
        ? parts[1].substring(0, 1)
        : '';
    return '$first$second'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final hasPhoto = photoPath != null &&
        photoPath!.isNotEmpty &&
        File(photoPath!).existsSync();

    final pastel = <Color>[
      const Color(0xFFFFE0E6),
      const Color(0xFFE3F1EA),
      const Color(0xFFFFF0D9),
      const Color(0xFFE9E4FB),
      const Color(0xFFDDF0F6),
    ][name.length % 5];

    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white, width: 2.2),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withOpacity(0.14),
            blurRadius: 6,
            offset: const Offset(0, 3),
          ),
        ],
        image: hasPhoto
            ? DecorationImage(
                image: FileImage(File(photoPath!)),
                fit: BoxFit.cover,
              )
            : null,
        color: pastel,
      ),
      alignment: Alignment.center,
      child: hasPhoto
          ? null
          : Text(
              _initials,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: isDark ? AppTheme.darkText : AppTheme.lightText,
              ),
            ),
    );
  }
}
