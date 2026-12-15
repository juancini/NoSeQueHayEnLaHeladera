import 'dart:async';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

import 'sticker_painter.dart';

/// The shape of a sticker in the form `sticker_shine.frag` needs to light it.
class StickerSurface {
  const StickerSurface._(this.image, this.depth);

  /// For each point, the direction to the nearest edge in red and green, and
  /// the distance to it in blue.
  final ui.Image image;

  /// Distance from the edge to the innermost point, in sticker units.
  final double depth;

  // Keep in sync with sticker_shine.frag.
  static const _resolution = 192;

  /// Passes that hide the pixel steps of an edge, in its position and, as the
  /// light shows it much more, in its direction.
  static const _depthSmoothing = 14;
  static const _directionSmoothing = 24;
  static const _maxDepth = 64.0;
  static const _unitsPerPixel = stickerFramedSize / _resolution;

  static Future<StickerSurface> of(CustomPainter sticker) async {
    final coverage = await _coverageOf(sticker);
    // Slow enough to make the screen stutter if it were done here.
    final (pixels, depth) = await Isolate.run(() => _measure(coverage));
    final image = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      _resolution,
      _resolution,
      ui.PixelFormat.rgba8888,
      image.complete,
    );
    return StickerSurface._(await image.future, depth);
  }

  /// The pixels of [image] and the value of [depth].
  static (Uint8List, double) _measure(Float64List coverage) {
    final depths = _smooth(_signedDistances(coverage), _depthSmoothing);
    final slopes = _smooth(depths, _directionSmoothing);
    final pixels = Uint8List(_resolution * _resolution * 4);
    var deepest = 0.0;
    for (var y = 0; y < _resolution; y++) {
      for (var x = 0; x < _resolution; x++) {
        double slope(int dx, int dy) => slopes[
            (y + dy).clamp(0, _resolution - 1) * _resolution +
                (x + dx).clamp(0, _resolution - 1)];
        final depth = depths[y * _resolution + x];
        deepest = max(deepest, depth);
        // Depth grows by one per pixel away from an edge, and levels out where
        // opposite edges are equally far.
        final outward =
            Offset(slope(-2, 0) - slope(2, 0), slope(0, -2) - slope(0, 2)) / 4;
        final length = max(1.0, outward.distance);
        final i = (y * _resolution + x) * 4;
        pixels[i] = _encode(outward.dx / length * 0.5 + 0.5);
        pixels[i + 1] = _encode(outward.dy / length * 0.5 + 0.5);
        pixels[i + 2] = _encode(depth * _unitsPerPixel / _maxDepth);
        pixels[i + 3] = 255;
      }
    }
    return (pixels, deepest * _unitsPerPixel);
  }

  static int _encode(double value) => (value.clamp(0, 1) * 255).round();

  /// How much of each pixel the sticker covers, from 0 to 1.
  static Future<Float64List> _coverageOf(CustomPainter sticker) async {
    final recorder = ui.PictureRecorder();
    sticker.paint(
      Canvas(recorder),
      const Size.square(_resolution * 1.0),
    );
    final picture = recorder.endRecording();
    final ui.Image image;
    try {
      image = await picture.toImage(_resolution, _resolution);
    } finally {
      picture.dispose();
    }
    try {
      final data = await image.toByteData();
      if (data == null) throw StateError('No se pudo leer el sticker');
      return Float64List.fromList([
        for (var i = 3; i < data.lengthInBytes; i += 4) data.getUint8(i) / 255,
      ]);
    } finally {
      image.dispose();
    }
  }

  /// Distance in pixels from each one to the edge, negative outside.
  static Float64List _signedDistances(Float64List coverage) {
    final toOutside = _distancesTo(coverage, (covered) => covered);
    final toInside = _distancesTo(coverage, (covered) => 1 - covered);
    return Float64List.fromList([
      for (var i = 0; i < coverage.length; i++) toOutside[i] - toInside[i],
    ]);
  }

  static Float64List _smooth(Float64List values, int passes) {
    var result = values;
    for (var i = 0; i < passes; i++) {
      result = _blur(_blur(result, 1), _resolution);
    }
    return result;
  }

  static Float64List _blur(Float64List values, int step) {
    final result = Float64List(values.length);
    for (var i = 0; i < values.length; i++) {
      final before = i - step < 0 ? values[i] : values[i - step];
      final after = i + step >= values.length ? values[i] : values[i + step];
      result[i] = (before + values[i] * 2 + after) / 4;
    }
    return result;
  }

  /// Distance from each pixel to where [remaining] coverage becomes 0, using the
  /// linear-time transform by Felzenszwalb and Huttenlocher.
  ///
  /// A partly covered pixel tells how far the edge is from its center, which
  /// keeps slightly tilted edges from turning into steps.
  static Float64List _distancesTo(
    Float64List coverage,
    double Function(double covered) remaining,
  ) {
    const far = 1e9;
    final squares = Float64List(coverage.length);
    for (var i = 0; i < squares.length; i++) {
      final left = remaining(coverage[i]);
      squares[i] = left >= 1 ? far : pow(max(0, left - 0.5), 2).toDouble();
    }
    for (var line = 0; line < _resolution; line++) {
      _transformLine(squares, line, _resolution);
    }
    for (var line = 0; line < _resolution; line++) {
      _transformLine(squares, line * _resolution, 1);
    }
    for (var i = 0; i < squares.length; i++) {
      squares[i] = min(sqrt(squares[i]), _resolution * 2.0);
    }
    return squares;
  }

  static void _transformLine(Float64List squares, int start, int step) {
    final values = Float64List(_resolution);
    for (var i = 0; i < _resolution; i++) {
      values[i] = squares[start + i * step];
    }
    // The lowest of the parabolas rooted at each pixel.
    final roots = Int32List(_resolution);
    final limits = Float64List(_resolution + 1);
    var last = 0;
    limits[0] = double.negativeInfinity;
    limits[1] = double.infinity;
    for (var i = 1; i < _resolution; i++) {
      double crossing() {
        final root = roots[last];
        return (values[i] + i * i - values[root] - root * root) /
            (2 * (i - root));
      }

      var limit = crossing();
      while (limit <= limits[last]) {
        last--;
        limit = crossing();
      }
      last++;
      roots[last] = i;
      limits[last] = limit;
      limits[last + 1] = double.infinity;
    }
    var current = 0;
    for (var i = 0; i < _resolution; i++) {
      while (limits[current + 1] < i) {
        current++;
      }
      final offset = i - roots[current];
      squares[start + i * step] =
          offset * offset + values[roots[current]];
    }
  }

  void dispose() => image.dispose();
}
