import 'dart:math';
import 'dart:typed_data';
import 'dart:ui';

import 'entities/sticker_placement.dart';

/// What a sticker occupies regardless of where it is placed.
class StickerBody {
  /// [outline] is convex, in clockwise order and relative to the center of the
  /// sticker's box, whose side is 1.
  factory StickerBody({
    required List<Offset> outline,
    required Size labelSize,
  }) {
    final center = _boundsOf(outline).center;
    return StickerBody._(
      [for (final point in outline) point - center],
      center,
      labelSize,
    );
  }

  const StickerBody._(this.outline, this.center, this.labelSize);

  /// The outline relative to its own [center].
  final List<Offset> outline;

  /// Center of the outline relative to the center of the sticker's box.
  final Offset center;

  /// Size of the whole name on one line, in board units.
  final Size labelSize;
}

/// A sticker and its name at a given placement, in board units.
class PlacedSticker {
  factory PlacedSticker(StickerBody body, StickerPlacement placement) {
    final side = StickerBoardLayout.stickerSize * placement.scale;
    final cosine = cos(placement.rotation) * side;
    final sine = sin(placement.rotation) * side;
    final outline = [
      for (final point in body.outline)
        placement.position +
            Offset(
              point.dx * cosine - point.dy * sine,
              point.dx * sine + point.dy * cosine,
            ),
    ];
    final sticker = _boundsOf(outline);
    // The name stays upright below the sticker however it is rotated.
    final label = Rect.fromLTWH(
      0,
      sticker.bottom + StickerBoardLayout.labelGap,
      min(
        body.labelSize.width,
        max(StickerBoardLayout.minLabelWidth, sticker.width),
      ),
      body.labelSize.height,
    );
    return PlacedSticker._(
      body,
      placement,
      outline,
      label.translate(placement.position.dx - label.width / 2, 0),
      sticker,
    );
  }

  PlacedSticker._(
    this.body,
    this.placement,
    this.outline,
    this.label,
    this._outlineBounds,
  ) : bounds = _outlineBounds.expandToInclude(label);

  final StickerBody body;
  final StickerPlacement placement;
  final List<Offset> outline;
  final Rect label;
  final Rect bounds;
  final Rect _outlineBounds;

  /// Only needed when something is close enough to collide.
  late final List<_Polygon> _parts = [
    _Polygon(outline, _outlineBounds),
    _Polygon(
      [label.topLeft, label.topRight, label.bottomRight, label.bottomLeft],
      label,
    ),
  ];

  PlacedSticker shift(Offset offset) => PlacedSticker._(
        body,
        placement.copyWith(position: placement.position + offset),
        [for (final point in outline) point + offset],
        label.shift(offset),
        _outlineBounds.shift(offset),
      );

  bool contains(Offset point) {
    if (label.contains(point)) return true;
    for (var i = 0; i < outline.length; i++) {
      final start = outline[i];
      final edge = outline[(i + 1) % outline.length] - start;
      final toPoint = point - start;
      if (edge.dx * toPoint.dy - edge.dy * toPoint.dx < 0) return false;
    }
    return true;
  }
}

/// A convex polygon prepared for collision tests, which run many times per
/// drag: its vertices, and each side's outward normal and distance to the
/// origin.
class _Polygon {
  _Polygon(List<Offset> points, this.bounds)
      : _x = Float64List(points.length),
        _y = Float64List(points.length),
        _normalX = Float64List(points.length),
        _normalY = Float64List(points.length),
        _distance = Float64List(points.length) {
    for (var i = 0; i < points.length; i++) {
      final point = points[i];
      final side = points[(i + 1) % points.length] - point;
      final length = side.distance;
      _x[i] = point.dx;
      _y[i] = point.dy;
      // A side without length keeps a zero normal, which is skipped.
      if (length < 1e-6) continue;
      _normalX[i] = side.dy / length;
      _normalY[i] = -side.dx / length;
      _distance[i] = point.dx * _normalX[i] + point.dy * _normalY[i];
    }
  }

  final Rect bounds;
  final Float64List _x;
  final Float64List _y;
  final Float64List _normalX;
  final Float64List _normalY;
  final Float64List _distance;

  /// The side of this polygon that [other] crosses the least: how deep it is,
  /// counting [spacing], and the side's normal. Null if a side separates them.
  (double, Offset)? shallowestSide(_Polygon other, double spacing) {
    var shallowest = double.infinity;
    var side = 0;
    for (var i = 0; i < _x.length; i++) {
      final normalX = _normalX[i];
      final normalY = _normalY[i];
      if (normalX == 0 && normalY == 0) continue;
      var nearest = double.infinity;
      for (var j = 0; j < other._x.length; j++) {
        final distance = other._x[j] * normalX + other._y[j] * normalY;
        if (distance < nearest) nearest = distance;
      }
      final depth = _distance[i] - nearest + spacing;
      if (depth <= 1e-6) return null;
      if (depth < shallowest) {
        shallowest = depth;
        side = i;
      }
    }
    return (shallowest, Offset(_normalX[side], _normalY[side]));
  }
}

Rect _boundsOf(List<Offset> points) {
  var left = double.infinity, top = double.infinity;
  var right = -double.infinity, bottom = -double.infinity;
  for (final point in points) {
    left = min(left, point.dx);
    top = min(top, point.dy);
    right = max(right, point.dx);
    bottom = max(bottom, point.dy);
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

/// Keeps stickers and names from overlapping on a board of fixed width and
/// unlimited height.
///
/// The board always measures [width] units and is scaled to the screen, so an
/// arrangement without overlaps stays that way on any screen size.
class StickerBoardLayout {
  const StickerBoardLayout._();

  static const width = 400.0;

  /// Side of a sticker's box at scale 1: four of them fit across the board.
  static const stickerSize = 84.0;
  static const minScale = 0.6;
  static const maxScale = 3.5;
  static const labelGap = 2.0;
  static const minLabelWidth = 92.0;

  /// Free space kept between any two stickers or names.
  static const _spacing = 3.0;
  static const _columns = 4;
  static const _rowStep = 12.0;
  static const _maxPushes = 30;
  static const _epsilon = 1e-6;

  static bool isFree(PlacedSticker sticker, Iterable<PlacedSticker> others) =>
      _isInside(sticker) &&
      others.every((other) => _pushOut(sticker, other) == null);

  /// Brings [current], which must be free, as close to [target] as the other
  /// stickers allow. It slides along them and can jump to their other side.
  static PlacedSticker moveToward(
    PlacedSticker current,
    StickerPlacement target,
    Iterable<PlacedSticker> others,
  ) {
    final free = _nearestFree(PlacedSticker(current.body, target), others);
    if (free != null) return free;
    // It doesn't fit there: go only part of the way.
    var reached = current;
    var low = 0.0, high = 1.0;
    for (var i = 0; i < 8; i++) {
      final middle = (low + high) / 2;
      final candidate = _nearestFree(
        PlacedSticker(
          current.body,
          StickerPlacement.lerp(current.placement, target, middle),
        ),
        others,
      );
      if (candidate == null) {
        high = middle;
      } else {
        reached = candidate;
        low = middle;
      }
    }
    return reached;
  }

  /// Places every body without overlaps, in iteration order.
  ///
  /// Saved [placements] are kept when possible. Stickers that no longer fit,
  /// for example after a longer name, move to the nearest gap, and those
  /// without a placement take the first gap from the top.
  static Map<String, PlacedSticker> arrange(
    Map<String, StickerBody> bodies,
    Map<String, StickerPlacement> placements,
  ) {
    final result = <String, PlacedSticker>{};
    final pending = <String>[];
    for (final MapEntry(key: id, value: body) in bodies.entries) {
      final placement = placements[id];
      final sticker = placement == null ? null : PlacedSticker(body, placement);
      if (sticker != null && isFree(sticker, result.values)) {
        result[id] = sticker;
      } else {
        pending.add(id);
      }
    }
    for (final id in pending) {
      final body = bodies[id]!;
      final placement = placements[id];
      result[id] = (placement == null
              ? null
              : _nearestFree(PlacedSticker(body, placement), result.values)) ??
          _firstGap(body, placement, result.values);
    }
    return result;
  }

  /// Moves stickers up to remove empty bands, keeping them otherwise in place.
  static Map<String, PlacedSticker> withoutEmptyBands(
    Map<String, PlacedSticker> stickers,
  ) {
    const band = 12.0;
    final sorted = stickers.entries.toList()
      ..sort((a, b) => a.value.bounds.top.compareTo(b.value.bounds.top));
    final result = <String, PlacedSticker>{};
    var covered = 0.0;
    var removed = 0.0;
    for (final MapEntry(key: id, value: sticker) in sorted) {
      removed += max(0, sticker.bounds.top - covered - band);
      covered = max(covered, sticker.bounds.bottom);
      result[id] = removed == 0 ? sticker : sticker.shift(Offset(0, -removed));
    }
    return result;
  }

  static PlacedSticker _firstGap(
    StickerBody body,
    StickerPlacement? previous,
    Iterable<PlacedSticker> others,
  ) {
    final base = PlacedSticker(
      body,
      (previous ?? const StickerPlacement(position: Offset.zero))
          .copyWith(position: Offset.zero),
    );
    final bottom =
        others.fold(0.0, (bottom, other) => max(bottom, other.bounds.bottom));
    const columnWidth = width / _columns;
    for (var top = _spacing; top <= bottom + _spacing; top += _rowStep) {
      for (var column = 0; column < _columns; column++) {
        final candidate = _clampInside(
          base.shift(
            Offset((column + 0.5) * columnWidth, top - base.bounds.top),
          ),
        );
        if (isFree(candidate, others)) return candidate;
      }
    }
    return _clampInside(
      base.shift(
        Offset(columnWidth / 2, bottom + _spacing * 2 - base.bounds.top),
      ),
    );
  }

  /// Pushes [sticker] out of whatever it overlaps, or returns null if it is
  /// wedged between others.
  static PlacedSticker? _nearestFree(
    PlacedSticker sticker,
    Iterable<PlacedSticker> others,
  ) {
    var candidate = _clampInside(sticker);
    for (var i = 0; i < _maxPushes; i++) {
      Offset? deepest;
      for (final other in others) {
        final push = _pushOut(candidate, other);
        if (push != null &&
            (deepest == null ||
                push.distanceSquared > deepest.distanceSquared)) {
          deepest = push;
        }
      }
      if (deepest == null) return _isInside(candidate) ? candidate : null;
      candidate = _clampInside(candidate.shift(deepest));
    }
    return null;
  }

  static bool _isInside(PlacedSticker sticker) =>
      sticker.bounds.left >= -_epsilon &&
      sticker.bounds.top >= -_epsilon &&
      sticker.bounds.right <= width + _epsilon;

  static PlacedSticker _clampInside(PlacedSticker sticker) {
    if (_isInside(sticker)) return sticker;
    final bounds = sticker.bounds;
    final dx = bounds.width > width
        ? width / 2 - bounds.center.dx
        : max(0.0, -bounds.left) - max(0.0, bounds.right - width);
    return sticker.shift(Offset(dx, max(0, -bounds.top)));
  }

  /// The shortest move that takes [sticker] out of its deepest overlap with
  /// [other], or null when they don't touch.
  static Offset? _pushOut(PlacedSticker sticker, PlacedSticker other) {
    if (!sticker.bounds.inflate(_spacing).overlaps(other.bounds)) return null;
    Offset? deepest;
    for (final part in sticker._parts) {
      for (final obstacle in other._parts) {
        final push = _separate(part, obstacle);
        if (push != null &&
            (deepest == null ||
                push.distanceSquared > deepest.distanceSquared)) {
          deepest = push;
        }
      }
    }
    return deepest;
  }

  /// Separating axis test: convex polygons are apart when all of one is beyond
  /// some side of the other. If not, the shallowest side is the way out.
  static Offset? _separate(_Polygon moving, _Polygon fixed) {
    if (!moving.bounds.inflate(_spacing).overlaps(fixed.bounds)) return null;
    final ofFixed = fixed.shallowestSide(moving, _spacing);
    if (ofFixed == null) return null;
    final ofMoving = moving.shallowestSide(fixed, _spacing);
    if (ofMoving == null) return null;
    final (depth, direction) = ofFixed.$1 <= ofMoving.$1
        ? ofFixed
        : (ofMoving.$1, -ofMoving.$2);
    // Slightly more than needed, so rounding can't leave them touching.
    return direction * (depth + 0.001);
  }
}
