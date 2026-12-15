import 'package:flutter/material.dart';

import '../../../../core/theme/cafe_theme.dart';

/// A sheet of lined paper to stick things on.
///
/// Its lines and holes move with [scroll], so whatever scrolls over it seems
/// stuck to the paper.
class NotebookPage extends StatelessWidget {
  const NotebookPage({
    required this.paper,
    required this.child,
    this.scroll,
    super.key,
  });

  final Color paper;
  final ScrollController? scroll;
  final Widget child;

  static const _outline = 2.5;
  static const _radius = 14.0;

  /// From the edges of the widget to the paper inside its outline.
  static const _insets = EdgeInsets.fromLTRB(
    8 + _outline / 2,
    6 + _outline / 2,
    8 + _outline / 2,
    0,
  );

  /// How much the paper continues below, behind the rounded corners of the bar.
  static const _below = 26.0;

  /// Width of the strip with the holes, at the left of the paper.
  static const margin = 21.0;

  @override
  Widget build(BuildContext context) => CustomPaint(
        painter: _PaperPainter(paper, scroll),
        child: Padding(
          padding: _insets,
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(_radius - _outline / 2),
            ),
            child: child,
          ),
        ),
      );
}

class _PaperPainter extends CustomPainter {
  const _PaperPainter(this.paper, this.scroll) : super(repaint: scroll);

  final Color paper;
  final ScrollController? scroll;

  static const _lineColor = Color(0x3D7FA8C9);
  static const _marginColor = Color(0x66E58A86);
  static const _holeColor = Color(0xFFF5F0DF);
  static const _lineSpacing = 22.0;
  static const _holeSpacing = 96.0;
  static const _holeRadius = 5.5;

  @override
  void paint(Canvas canvas, Size size) {
    const insets = NotebookPage._insets;
    final page = RRect.fromRectAndCorners(
      Rect.fromLTRB(
        insets.left,
        insets.top,
        size.width - insets.right,
        size.height + NotebookPage._below * 2,
      ),
      topLeft: const Radius.circular(NotebookPage._radius),
      topRight: const Radius.circular(NotebookPage._radius),
    );
    final scroll = this.scroll;
    final scrolled = scroll != null && scroll.hasClients ? scroll.offset : 0.0;

    canvas
      ..save()
      ..clipRect(
        Rect.fromLTRB(0, -20, size.width, size.height + NotebookPage._below),
      )
      ..drawRRect(
        page.shift(const Offset(1, 4)),
        Paint()
          ..color = CafeColors.coffee.withValues(alpha: 0.25)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      )
      ..drawRRect(page, Paint()..color = paper)
      ..save()
      ..clipRRect(page);
    final bottom = size.height + NotebookPage._below;
    _forEach(_lineSpacing, page.top + 30 - scrolled, bottom, (y) {
      canvas.drawLine(
        Offset(page.left, y),
        Offset(page.right, y),
        Paint()
          ..color = _lineColor
          ..strokeWidth = 1.2,
      );
    });
    final marginX = page.left + NotebookPage.margin;
    canvas.drawLine(
      Offset(marginX, 0),
      Offset(marginX, bottom),
      Paint()
        ..color = _marginColor
        ..strokeWidth = 1.6,
    );
    _forEach(_holeSpacing, page.top + 42 - scrolled, bottom, (y) {
      final center = Offset(page.left + NotebookPage.margin / 2, y);
      canvas
        ..drawCircle(center, _holeRadius, Paint()..color = _holeColor)
        ..drawCircle(center, _holeRadius, _stroke(1.8));
    });
    canvas
      ..restore()
      ..drawRRect(page, _stroke(NotebookPage._outline))
      ..restore();
  }

  /// Calls [draw] for every visible position that is [spacing] apart.
  void _forEach(
    double spacing,
    double start,
    double end,
    void Function(double position) draw,
  ) {
    for (var y = start % spacing - spacing; y < end + spacing; y += spacing) {
      draw(y);
    }
  }

  static Paint _stroke(double width) => Paint()
    ..color = CafeColors.coffee
    ..style = PaintingStyle.stroke
    ..strokeWidth = width;

  @override
  bool shouldRepaint(_PaperPainter oldDelegate) =>
      oldDelegate.paper != paper || oldDelegate.scroll != scroll;
}
