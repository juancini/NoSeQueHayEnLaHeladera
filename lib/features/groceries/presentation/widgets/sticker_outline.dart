import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../domain/entities/sticker_drawing.dart';
import 'sticker_painter.dart';

const _directions = 32;

/// A convex outline around a sticker, including its white border.
///
/// Points are relative to the center of the sticker's box, whose side is 1.
List<ui.Offset>? outlineOfDrawing(StickerDrawing drawing) {
  const center = ui.Offset(
    StickerDrawing.canvasSize / 2,
    StickerDrawing.canvasSize / 2,
  );
  final points = <ui.Offset>[];
  var reach = 0.0;
  for (final shape in drawing.shapes) {
    reach = max(reach, shape.strokeWidth / 2 + stickerBorderWidth);
    for (final metric in shape.path.computeMetrics()) {
      for (var distance = 0.0; distance < metric.length; distance += 3) {
        points.add(metric.getTangentForOffset(distance)!.position - center);
      }
      points.add(metric.getTangentForOffset(metric.length)!.position - center);
    }
  }
  return _outline(points, reach: reach, boxSize: stickerFramedSize);
}

/// The outline of a bitmap that already has its border, from its opaque pixels.
Future<List<ui.Offset>?> outlineOfImage(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  if (data == null) return null;
  final pixels = Uint8List.sublistView(data);
  final center = ui.Offset(image.width / 2, image.height / 2);
  final points = <ui.Offset>[];
  for (var y = 0; y < image.height; y += 2) {
    bool isOpaque(int x) => pixels[(y * image.width + x) * 4 + 3] > 127;
    var left = 0;
    while (left < image.width && !isOpaque(left)) {
      left++;
    }
    if (left == image.width) continue;
    var right = image.width - 1;
    while (!isOpaque(right)) {
      right--;
    }
    points
      ..add(ui.Offset(left.toDouble(), y.toDouble()) - center)
      ..add(ui.Offset(right + 1, y + 1) - center);
  }
  return _outline(points, reach: 0, boxSize: image.width.toDouble());
}

/// Outline for a product without a drawing: a circle around its icon.
final List<ui.Offset> placeholderOutline = List.unmodifiable([
  for (var i = 0; i < _directions; i++)
    ui.Offset.fromDirection(2 * pi * i / _directions, 0.36),
]);

/// The farthest point in each direction. Going around in order makes them a
/// convex polygon, and [reach] widens it by the thickness of the strokes.
List<ui.Offset>? _outline(
  List<ui.Offset> points, {
  required double reach,
  required double boxSize,
}) {
  if (points.isEmpty) return null;
  final outline = <ui.Offset>[];
  for (var i = 0; i < _directions; i++) {
    final direction = ui.Offset.fromDirection(2 * pi * i / _directions);
    double distance(ui.Offset point) =>
        point.dx * direction.dx + point.dy * direction.dy;
    final farthest =
        points.reduce((a, b) => distance(b) > distance(a) ? b : a);
    final point = (farthest + direction * reach) / boxSize;
    if (outline.isEmpty || outline.last != point) outline.add(point);
  }
  if (outline.length > 1 && outline.first == outline.last) outline.removeLast();
  return outline.length < 3 ? null : outline;
}
