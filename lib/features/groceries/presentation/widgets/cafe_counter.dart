import 'package:flutter/material.dart';

import '../../../../core/theme/cafe_theme.dart';

/// The bar at the bottom of the screen that holds the main buttons.
class CafeCounter extends StatelessWidget {
  const CafeCounter({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
        child: CustomPaint(
          painter: const _CounterPainter(),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 11, 14, 10),
              child: child,
            ),
          ),
        ),
      );
}

/// A rounded panel whose sides and bottom are outside the screen.
class _CounterPainter extends CustomPainter {
  const _CounterPainter();

  static const _outline = 2.5;

  @override
  void paint(Canvas canvas, Size size) {
    final panel = RRect.fromRectAndCorners(
      Rect.fromLTRB(
        -_outline,
        _outline / 2,
        size.width + _outline,
        size.height + _outline,
      ),
      topLeft: const Radius.circular(26),
      topRight: const Radius.circular(26),
    );
    canvas
      ..drawRRect(panel, Paint()..color = CafeColors.paper)
      ..drawRRect(
        panel,
        Paint()
          ..color = CafeColors.coffee
          ..style = PaintingStyle.stroke
          ..strokeWidth = _outline,
      );
  }

  @override
  bool shouldRepaint(_CounterPainter oldDelegate) => false;
}
