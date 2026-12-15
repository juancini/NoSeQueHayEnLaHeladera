import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../domain/entities/sticker_drawing.dart';

/// Look of the cut-out edge, in sticker units so it scales with the sticker.
/// Saved stickers don't contain it, so changing these restyles all of them.
const double stickerBorderWidth = 13;
const Color stickerBorderColor = Colors.white;

/// Space around the drawing area for the border of a drawing that reaches its
/// edge.
const double _margin = stickerBorderWidth + 4;

/// Side of a sticker's box, in sticker units: the drawing area and its margin.
const double stickerFramedSize =
    StickerDrawing.canvasSize + _margin * 2;

/// Maps between a widget and the sticker units drawn inside it.
class StickerFrame {
  StickerFrame(Size size)
      : scale = size.shortestSide / stickerFramedSize,
        _origin = size.center(Offset.zero);

  final double scale;
  final Offset _origin;

  static const _canvasCenter = Offset(
    StickerDrawing.canvasSize / 2,
    StickerDrawing.canvasSize / 2,
  );

  /// Converts a widget position to the nearest point of the drawing area.
  Offset toSticker(Offset position) {
    final point = (position - _origin) / scale + _canvasCenter;
    return Offset(
      point.dx.clamp(0, StickerDrawing.canvasSize),
      point.dy.clamp(0, StickerDrawing.canvasSize),
    );
  }

  void applyTo(Canvas canvas) {
    canvas
      ..translate(_origin.dx, _origin.dy)
      ..scale(scale)
      ..translate(-_canvasCenter.dx, -_canvasCenter.dy);
  }
}

/// Paints a drawing as a cut-out sticker: white border, then shapes.
class StickerPainter extends CustomPainter {
  const StickerPainter(this.drawing);

  final StickerDrawing drawing;

  @override
  void paint(Canvas canvas, Size size) {
    if (drawing.isEmpty || size.isEmpty) return;
    canvas.save();
    StickerFrame(size).applyTo(canvas);
    _paintSilhouette(canvas);
    for (final shape in drawing.shapes) {
      _paintShape(canvas, shape, shape.color, shape.strokeWidth);
    }
    canvas.restore();
  }

  void _paintSilhouette(Canvas canvas) {
    for (final shape in drawing.shapes) {
      _paintShape(
        canvas,
        shape,
        stickerBorderColor,
        shape.strokeWidth + stickerBorderWidth * 2,
      );
    }
  }

  static void _paintShape(
    Canvas canvas,
    StickerShape shape,
    Color color,
    double strokeWidth,
  ) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (shape.filled) canvas.drawPath(shape.path, paint);
    canvas.drawPath(shape.path, paint..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(StickerPainter oldDelegate) =>
      oldDelegate.drawing != drawing;
}

/// Paints a PNG drawing already composed by [composeRasterSticker].
class RasterStickerPainter extends CustomPainter {
  const RasterStickerPainter(this.image);

  final ui.Image image;

  @override
  void paint(Canvas canvas, Size size) => paintImage(
        canvas: canvas,
        rect: Offset.zero & size,
        image: image,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
      );

  @override
  bool shouldRepaint(RasterStickerPainter oldDelegate) =>
      oldDelegate.image != image;
}

/// Gives a transparent PNG drawing the same border as a vector one.
Future<ui.Image> composeRasterSticker(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final ui.Image drawing;
  try {
    drawing = (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }

  const resolution = 2.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(resolution);
  const drawingArea = Rect.fromLTWH(
    _margin,
    _margin,
    StickerDrawing.canvasSize,
    StickerDrawing.canvasSize,
  );

  // There is no outline to widen in a bitmap, so the border is the drawing
  // itself in white, repeated around rings that leave no gaps between them.
  final white = Paint()
    ..filterQuality = FilterQuality.medium
    ..colorFilter = const ColorFilter.mode(stickerBorderColor, BlendMode.srcIn);
  for (var ring = 0; ring <= 3; ring++) {
    final radius = stickerBorderWidth * ring / 3;
    final copies = max(1, ring * 10);
    for (var i = 0; i < copies; i++) {
      final offset = Offset.fromDirection(2 * pi * i / copies, radius);
      _drawImage(canvas, drawing, drawingArea.shift(offset), white);
    }
  }
  _drawImage(
    canvas,
    drawing,
    drawingArea,
    Paint()..filterQuality = FilterQuality.medium,
  );

  final picture = recorder.endRecording();
  try {
    final side = (stickerFramedSize * resolution).round();
    return await picture.toImage(side, side);
  } finally {
    picture.dispose();
    drawing.dispose();
  }
}

void _drawImage(Canvas canvas, ui.Image image, Rect area, Paint paint) {
  final source = Size(image.width.toDouble(), image.height.toDouble());
  final fitted = applyBoxFit(BoxFit.contain, source, area.size).destination;
  canvas.drawImageRect(
    image,
    Offset.zero & source,
    Alignment.center.inscribe(fitted, area),
    paint,
  );
}
