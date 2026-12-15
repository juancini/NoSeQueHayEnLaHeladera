import 'dart:ui';

/// One stroke of a sticker: either a closed shape filled with its outline
/// color or an open line.
///
/// [pathData] uses the subset of SVG path syntax the app writes: absolute `M`,
/// `L`, `Q` and `Z` commands in sticker canvas units.
class StickerShape {
  StickerShape({
    required this.pathData,
    required this.color,
    required this.strokeWidth,
    required this.filled,
  }) : path = _parsePath(pathData);

  /// Builds a smooth shape from the raw points of a finger stroke.
  ///
  /// A filled shape is closed with a straight line back to its first point.
  factory StickerShape.fromPoints(
    List<Offset> points, {
    required Color color,
    required double strokeWidth,
    required bool filled,
  }) {
    if (points.isEmpty) throw ArgumentError.value(points, 'points');
    final anchors = _thinOut(points);
    // Two points enclose no area, so they can only be a dot or a line.
    final closed = filled && anchors.length > 2;
    return StickerShape(
      pathData: _smoothPathData(anchors, closed: closed),
      color: color,
      strokeWidth: strokeWidth,
      filled: closed,
    );
  }

  /// Points closer together than this are finger jitter.
  static const _minimumPointDistance = 3.0;

  final String pathData;
  final Color color;
  final double strokeWidth;
  final bool filled;
  final Path path;

  /// Whether [point] touches this shape, allowing [tolerance] around its edge.
  bool hitTest(Offset point, {double tolerance = 0}) {
    if (filled && path.contains(point)) return true;
    final reach = strokeWidth / 2 + tolerance;
    if (!path.getBounds().inflate(reach).contains(point)) return false;
    for (final metric in path.computeMetrics()) {
      for (var distance = 0.0; distance <= metric.length; distance += 2) {
        final position = metric.getTangentForOffset(distance)?.position;
        if (position != null && (position - point).distance <= reach) {
          return true;
        }
      }
    }
    return false;
  }

  static List<Offset> _thinOut(List<Offset> points) {
    final result = [points.first];
    for (final point in points.skip(1)) {
      if ((point - result.last).distance >= _minimumPointDistance) {
        result.add(point);
      }
    }
    if (result.length > 1 && result.last != points.last) {
      result.add(points.last);
    }
    return result;
  }

  /// Curves through the midpoints between anchors. Anchors are close together,
  /// so this removes jitter without visibly rounding off drawn corners.
  static String _smoothPathData(List<Offset> anchors, {required bool closed}) {
    final first = anchors.first;
    final buffer = StringBuffer('M${_format(first)}');
    if (anchors.length == 1) {
      // Renderers disagree about zero-length lines, so a dot is a tiny line.
      buffer.write('L${_format(first + const Offset(0.1, 0))}');
      return buffer.toString();
    }
    for (var i = 1; i < anchors.length - 1; i++) {
      final middle = (anchors[i] + anchors[i + 1]) / 2;
      buffer.write('Q${_format(anchors[i])} ${_format(middle)}');
    }
    buffer.write('L${_format(anchors.last)}');
    if (closed) buffer.write('Z');
    return buffer.toString();
  }

  static String _format(Offset point) =>
      '${_formatNumber(point.dx)} ${_formatNumber(point.dy)}';

  static String _formatNumber(double value) {
    final text = value.toStringAsFixed(1);
    return text.endsWith('.0') ? text.substring(0, text.length - 2) : text;
  }

  static final _validPath = RegExp(
    r'^M[-\d. ]+(?:[LQ][-\d. ]+)+Z?$',
  );
  static final _command = RegExp(r'([MLQZ])([-\d. ]*)');

  static Path _parsePath(String data) {
    if (!_validPath.hasMatch(data)) {
      throw const FormatException('Unsupported sticker path');
    }
    final path = Path();
    for (final match in _command.allMatches(data)) {
      final numbers = match
          .group(2)!
          .split(' ')
          .where((text) => text.isNotEmpty)
          .map(double.parse)
          .toList();
      if (numbers.any((number) => number.abs() > _coordinateLimit)) {
        throw const FormatException('Sticker path is outside its canvas');
      }
      switch ((match.group(1)!, numbers)) {
        case ('M', [final x, final y]):
          path.moveTo(x, y);
        case ('L', [final x, final y]):
          path.lineTo(x, y);
        case ('Q', [final cx, final cy, final x, final y]):
          path.quadraticBezierTo(cx, cy, x, y);
        case ('Z', []):
          path.close();
        default:
          throw const FormatException('Unsupported sticker path');
      }
    }
    return path;
  }

  static const _coordinateLimit = StickerDrawing.canvasSize * 2;

  @override
  bool operator ==(Object other) =>
      other is StickerShape &&
      other.pathData == pathData &&
      other.color == color &&
      other.strokeWidth == strokeWidth &&
      other.filled == filled;

  @override
  int get hashCode => Object.hash(pathData, color, strokeWidth, filled);
}

enum GlitterColor { gold, silver, pink, blue }

/// How the plastic coating of a sticker reflects light.
enum ShineFinish { glossy, matte }

/// What the person chose to add to a sticker. Null means without that effect.
class StickerEffects {
  const StickerEffects({this.glitter, this.shine});

  static const none = StickerEffects();

  /// What new stickers start with.
  static const standard = StickerEffects(
    glitter: GlitterColor.gold,
    shine: ShineFinish.glossy,
  );

  final GlitterColor? glitter;
  final ShineFinish? shine;

  bool get isEmpty => glitter == null && shine == null;

  @override
  bool operator ==(Object other) =>
      other is StickerEffects &&
      other.glitter == glitter &&
      other.shine == shine;

  @override
  int get hashCode => Object.hash(glitter, shine);
}

/// An immutable sticker, painted from the first shape to the last.
///
/// It holds only what the person drew and chose. The white border and the
/// effects themselves are added when the sticker is displayed.
class StickerDrawing {
  StickerDrawing(
    Iterable<StickerShape> shapes, {
    this.effects = StickerEffects.none,
  }) : shapes = List.unmodifiable(shapes);

  /// A blank canvas.
  static final empty =
      StickerDrawing(const [], effects: StickerEffects.standard);

  /// Side of the square drawing area, in sticker units.
  static const canvasSize = 300.0;

  final List<StickerShape> shapes;
  final StickerEffects effects;

  bool get isEmpty => shapes.isEmpty;

  StickerDrawing add(StickerShape shape) =>
      StickerDrawing([...shapes, shape], effects: effects);

  StickerDrawing withEffects(StickerEffects effects) =>
      StickerDrawing(shapes, effects: effects);

  /// Removes the topmost shape at [point], or returns this same drawing when
  /// there is nothing there.
  StickerDrawing eraseAt(Offset point, {double tolerance = 0}) {
    for (var i = shapes.length - 1; i >= 0; i--) {
      if (shapes[i].hitTest(point, tolerance: tolerance)) {
        return StickerDrawing([...shapes]..removeAt(i), effects: effects);
      }
    }
    return this;
  }
}
