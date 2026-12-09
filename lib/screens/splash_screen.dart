import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../widgets/family_tree_art.dart';
import '../widgets/tree_glyphs.dart';

/// Заставка: дерево «растёт», появляются иконки-листья и название.
///
/// Длительность — 5 секунд, как просил заказчик. Тап по экрану пропускает
/// анимацию, чтобы не задерживать тех, кто спешит.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(seconds: 4);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
  );

  late final Animation<double> _growth = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.05, 0.72, curve: Curves.easeOutCubic),
  );

  late final Animation<double> _icons = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.55, 0.88, curve: Curves.easeOutBack),
  );

  late final Animation<double> _title = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.62, 0.95, curve: Curves.easeOut),
  );

  late final Animation<double> _tagline = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.78, 1.0, curve: Curves.easeOut),
  );

  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _controller.forward();
    _controller.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) _finish();
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onFinished();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isDark = Theme.of(context).brightness == Brightness.dark;
    final Color trunk = isDark ? const Color(0xFF7D6BD6) : AppTheme.lightPrimary;
    final Color leaf = isDark ? const Color(0xFF4FD8C4) : const Color(0xFF57B394);
    final Color accent = isDark ? const Color(0xFFB79CFF) : const Color(0xFF8FCDB4);
    final Color titleColor = isDark ? Colors.white : AppTheme.lightText;

    return Scaffold(
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _finish,
        child: Container(
          decoration: BoxDecoration(
            gradient: isDark ? AppTheme.splashDark : AppTheme.splashLight,
          ),
          child: SafeArea(
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 240,
                    height: 250,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Солнце над деревом: лучи медленно вращаются.
                        Positioned(
                          top: -4,
                          left: 0,
                          right: 0,
                          child: AnimatedBuilder(
                            animation: _controller,
                            builder: (context, _) {
                              final double appear =
                                  (_controller.value / 0.22).clamp(0.0, 1.0);
                              return Opacity(
                                opacity: appear,
                                child: SizedBox(
                                  height: 54,
                                  child: CustomPaint(
                                    painter: _SunPainter(
                                      rotation: _controller.value * 6.0,
                                      color: isDark
                                          ? const Color(0xFFFFC46B)
                                          : const Color(0xFFF4B740),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                        Positioned.fill(
                          child: AnimatedBuilder(
                            animation: _growth,
                            builder: (context, _) {
                              return CustomPaint(
                                painter: FamilyTreePainter(
                                  growth: _growth.value,
                                  trunkColor: trunk,
                                  leafColor: leaf,
                                  leafAccent: accent,
                                  showBackdrop: true,
                                  backdropColor: isDark
                                      ? const Color(0x1A9C8CFF)
                                      : const Color(0x14A7D8C2),
                                ),
                              );
                            },
                          ),
                        ),
                        // Иконки-листья.
                        AnimatedBuilder(
                          animation: _icons,
                          builder: (context, _) {
                            final double t = _icons.value.clamp(0.0, 1.0).toDouble();
                            if (t <= 0) return const SizedBox.shrink();
                            return Stack(
                              alignment: Alignment.center,
                              children: [
                                for (var i = 0;
                                    i < FamilyTreePainter.iconSpots.length;
                                    i++)
                                  Align(
                                    alignment: FamilyTreePainter.alignmentFor(
                                      FamilyTreePainter.iconSpots[i],
                                    ),
                                    child: Opacity(
                                      opacity: t,
                                      child: Transform.scale(
                                        scale: 0.6 + 0.4 * t,
                                        child: _LeafIcon(
                                          glyph: TreeGlyph.values[
                                              i % TreeGlyph.values.length],
                                          color: isDark
                                              ? const Color(0xFF2A2F52)
                                              : Colors.white,
                                          iconColor: isDark
                                              ? AppTheme.darkMint
                                              : AppTheme.lightPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  AnimatedBuilder(
                    animation: _title,
                    builder: (context, _) {
                      return Opacity(
                        opacity: _title.value.clamp(0.0, 1.0).toDouble(),
                        child: Transform.translate(
                          offset: Offset(0, 12 * (1 - _title.value)),
                          child: Text(
                            'Family Lists',
                            style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                              color: titleColor,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 6),
                  AnimatedBuilder(
                    animation: _tagline,
                    builder: (context, _) {
                      return Opacity(
                        opacity: _tagline.value.clamp(0.0, 1.0).toDouble(),
                        child: const Text(
                          'семейный органайзер',
                          style: TextStyle(
                            fontSize: 13,
                            letterSpacing: 2.4,
                            color: AppTheme.lightMuted,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LeafIcon extends StatelessWidget {
  const _LeafIcon({
    required this.glyph,
    required this.color,
    required this.iconColor,
  });

  final TreeGlyph glyph;
  final Color color;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Icon(glyph.icon, size: 18, color: iconColor),
    );
  }
}

/// Солнце: круг и лучи, которые медленно вращаются.
class _SunPainter extends CustomPainter {
  _SunPainter({required this.rotation, required this.color});

  final double rotation;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.height * 0.21;

    canvas.drawCircle(
      center,
      radius * 1.9,
      Paint()
        ..color = color.withOpacity(0.18)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(center, radius, Paint()..color = color);

    final rayPaint = Paint()
      ..color = color.withOpacity(0.8)
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    for (var i = 0; i < 12; i++) {
      final angle = rotation + i * (3.14159265 / 6);
      final inner = Offset(
        center.dx + radius * 1.55 * math.cos(angle),
        center.dy + radius * 1.55 * math.sin(angle),
      );
      final outer = Offset(
        center.dx + radius * 2.05 * math.cos(angle),
        center.dy + radius * 2.05 * math.sin(angle),
      );
      canvas.drawLine(inner, outer, rayPaint);
    }
  }


  @override
  bool shouldRepaint(covariant _SunPainter oldDelegate) =>
      oldDelegate.rotation != rotation || oldDelegate.color != color;
}