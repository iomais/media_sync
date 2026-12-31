import 'package:flutter/material.dart';

import '../theme.dart';

/// شكل خروف بسيط لقسم الأضاحي (مفيش أيقونة خروف جاهزة في Material).
class SheepIcon extends StatelessWidget {
  const SheepIcon({super.key, this.size = 30, this.color = AppColors.green});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _SheepPainter(color)),
    );
  }
}

class _SheepPainter extends CustomPainter {
  const _SheepPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / 24;
    canvas.scale(scale);
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // الصوف: دواير متراكبة، والراس والودنة، والرجلين.
    final path = Path()
      ..addOval(Rect.fromCircle(center: const Offset(9.4, 11.5), radius: 3.0))
      ..addOval(Rect.fromCircle(center: const Offset(12.6, 10.1), radius: 3.4))
      ..addOval(Rect.fromCircle(center: const Offset(15.8, 11.5), radius: 3.0))
      ..addOval(Rect.fromCircle(center: const Offset(12.6, 13.3), radius: 3.1))
      ..addOval(Rect.fromCircle(center: const Offset(6.6, 10.7), radius: 2.3))
      ..addOval(Rect.fromCircle(center: const Offset(5.0, 8.9), radius: 1.0))
      ..addRRect(RRect.fromRectAndRadius(
        const Rect.fromLTWH(9.7, 14.0, 1.7, 5.6),
        const Radius.circular(0.7),
      ))
      ..addRRect(RRect.fromRectAndRadius(
        const Rect.fromLTWH(13.8, 14.0, 1.7, 5.6),
        const Radius.circular(0.7),
      ));
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_SheepPainter old) => old.color != color;
}
