import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Рисует семейное дерево: ствол, ветви и листву.
///
/// [growth] от 0 до 1 — «рост» дерева для анимации заставки.
/// При [growth] = 1 дерево нарисовано полностью.
class FamilyTreePainter extends CustomPainter {
  FamilyTreePainter({
    required this.growth,
    required this.trunkColor,
    required this.leafColor,
    required this.leafAccent,
    this.showBackdrop = false,
    this.backdropColor = const Color(0x22FFFFFF),
  });

  final double growth;
  final Color trunkColor;
  final Color leafColor;
  final Color leafAccent;
  final bool showBackdrop;
  final Color backdropColor;

  /// Точки, вокруг которых «растут» иконки-листья (доли от размера).
  static const List<Offset> iconSpots = <Offset>[
    Offset(0.50, 0.16),
    Offset(0.27, 0.27),
    Offset(0.73, 0.27),
    Offset(0.16, 0.46),
    Offset(0.84, 0.46),
    Offset(0.50, 0.36),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final double trunkT = (growth / 0.45).clamp(0.0, 1.0);
    final double branchT = ((growth - 0.35) / 0.35).clamp(0.0, 1.0);
    final double leafT = ((growth - 0.55) / 0.45).clamp(0.0, 1.0);

    if (showBackdrop && leafT > 0) {
      final canopy = Rect.fromCenter(
        center: Offset(w / 2, h * 0.38),
        width: w * 0.86 * leafT,
        height: h * 0.46 * leafT,
      );
      canvas.drawOval(
        canopy,
        Paint()..color = backdropColor,
      );
    }

    final trunkTop = Offset(w / 2, h * 0.52);
    final base = Offset(w / 2, h * 0.98);

    // Ствол: растёт вверх.
    if (trunkT > 0) {
      final trunkPaint = Paint()
        ..color = trunkColor
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.052 * (0.7 + 0.3 * trunkT);
      final path = Path()
        ..moveTo(base.dx, base.dy)
        ..quadraticBezierTo(
          w / 2 - w * 0.03,
          base.dy - (base.dy - trunkTop.dy) * 0.55,
          trunkTop.dx,
          base.dy - (base.dy - trunkTop.dy) * trunkT,
        );
      canvas.drawPath(path, trunkPaint);
    }

    // Скелет ветвей: от макушки ствола к точкам крон.
    final List<Offset> tips = <Offset>[
      Offset(w * 0.50, h * 0.14),
      Offset(w * 0.26, h * 0.26),
      Offset(w * 0.74, h * 0.26),
      Offset(w * 0.14, h * 0.45),
      Offset(w * 0.86, h * 0.45),
    ];

    if (branchT > 0) {
      final branchPaint = Paint()
        ..color = trunkColor
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.022;

      for (final tip in tips) {
        final end = Offset(
          trunkTop.dx + (tip.dx - trunkTop.dx) * branchT,
          trunkTop.dy + (tip.dy - trunkTop.dy) * branchT,
        );
        final control = Offset(
          (trunkTop.dx + end.dx) / 2 + (end.dx - trunkTop.dx) * 0.15,
          trunkTop.dy - (trunkTop.dy - end.dy) * 0.35,
        );
        final path = Path()
          ..moveTo(trunkTop.dx, trunkTop.dy)
          ..quadraticBezierTo(control.dx, control.dy, end.dx, end.dy);
        canvas.drawPath(path, branchPaint);
      }
    }

    // Листва: кластеры кругов вокруг концов ветвей.
    if (leafT > 0) {
      final leafPaint = Paint()..color = leafColor;
      final accentPaint = Paint()..color = leafAccent;

      for (var i = 0; i < tips.length; i++) {
        final tip = tips[i];
        final double local = ((leafT - i * 0.08) / 0.7).clamp(0.0, 1.0);
        if (local <= 0) continue;

        final double radius = w * 0.075 * local;
        canvas.drawCircle(tip, radius, leafPaint);
        canvas.drawCircle(
          Offset(tip.dx - radius * 0.9, tip.dy + radius * 0.4),
          radius * 0.68 * local,
          leafPaint,
        );
        canvas.drawCircle(
          Offset(tip.dx + radius * 0.8, tip.dy + radius * 0.5),
          radius * 0.6 * local,
          accentPaint,
        );
      }

      // Листья на макушке.
      canvas.drawCircle(
        Offset(w * 0.5, h * 0.12),
        w * 0.06 * leafT,
        leafPaint,
      );
      canvas.drawCircle(
        Offset(w * 0.5, h * 0.5),
        w * 0.035 * leafT,
        accentPaint,
      );
    }
  }

  /// Положение иконки в долях контейнера (для Stack).
  static Alignment alignmentFor(Offset spot) {
    return Alignment(spot.dx * 2 - 1, spot.dy * 2 - 1);
  }

  @override
  bool shouldRepaint(covariant FamilyTreePainter oldDelegate) {
    return oldDelegate.growth != growth ||
        oldDelegate.trunkColor != trunkColor ||
        oldDelegate.leafColor != leafColor;
  }
}

/// Небольшой хелпер: угол наклона «листочка-иконки».
double leafAngle(int index) => (index % 2 == 0 ? 1 : -1) * math.pi / 28;
