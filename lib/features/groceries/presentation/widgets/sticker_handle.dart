import 'dart:math';

import 'package:flutter/material.dart';

/// The buttons around a selected sticker, each at its own corner.
enum StickerHandle {
  rotate(-3 * pi / 4, 'Girar'),
  resize(-pi / 4, 'Cambiar tamaño');

  const StickerHandle(this.direction, this.label);

  /// From the center of the sticker to this handle, on the screen.
  final double direction;
  final String label;
}

class StickerHandleButton extends StatelessWidget {
  const StickerHandleButton({
    required this.handle,
    required this.direction,
    required this.color,
    super.key,
  });

  final StickerHandle handle;

  /// Away from the sticker, so the arrows show where to drag.
  final double direction;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
        label: handle.label,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: color, width: 2),
          ),
          child: CustomPaint(
            size: Size.infinite,
            painter: _ArrowPainter(handle, direction, color),
          ),
        ),
      );
}

/// A double arrow: straight to resize, and almost a full turn to rotate.
class _ArrowPainter extends CustomPainter {
  const _ArrowPainter(this.handle, this.direction, this.color);

  final StickerHandle handle;
  final double direction;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // Designed on a 36 px button, with x pointing away from the sticker.
    canvas
      ..translate(size.width / 2, size.height / 2)
      ..scale(size.shortestSide / 36)
      ..rotate(direction);
    switch (handle) {
      case StickerHandle.resize:
        const reach = 9.0;
        canvas.drawLine(const Offset(-reach, 0), const Offset(reach, 0), paint);
        _paintTip(canvas, const Offset(reach, 0), 0, paint);
        _paintTip(canvas, const Offset(-reach, 0), pi, paint);
      case StickerHandle.rotate:
        const radius = 8.0;
        const sweep = 2.1;
        const center = Offset(-1, 0);
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          -sweep,
          sweep * 2,
          false,
          paint,
        );
        for (final side in [-1, 1]) {
          _paintTip(
            canvas,
            center + Offset.fromDirection(sweep * side, radius),
            (sweep + pi / 2 - 0.3) * side,
            paint,
          );
        }
    }
  }

  void _paintTip(Canvas canvas, Offset tip, double direction, Paint paint) {
    const length = 5.0;
    const opening = 2.4;
    final left = tip + Offset.fromDirection(direction - opening, length);
    final right = tip + Offset.fromDirection(direction + opening, length);
    canvas.drawPath(
      Path()
        ..moveTo(left.dx, left.dy)
        ..lineTo(tip.dx, tip.dy)
        ..lineTo(right.dx, right.dy),
      paint,
    );
  }

  @override
  bool shouldRepaint(_ArrowPainter oldDelegate) =>
      oldDelegate.handle != handle ||
      oldDelegate.direction != direction ||
      oldDelegate.color != color;
}
