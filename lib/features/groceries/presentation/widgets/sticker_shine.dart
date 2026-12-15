import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/sticker_drawing.dart';
import 'sticker_painter.dart';
import 'sticker_surface.dart';
import 'sticker_view.dart';

/// The compiled shine effect, or null when this device can't run it. Stickers
/// are then shown without shine.
final stickerShineProgramProvider = FutureProvider<ui.FragmentProgram?>(
  (ref) async {
    try {
      return await ui.FragmentProgram.fromAsset(
        'assets/shaders/sticker_shine.frag',
      );
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'sticker shine',
        ),
      );
      return null;
    }
  },
);

/// The shape to light for each product image, or null if it has no artwork.
///
/// It is separate from the artwork so that stickers don't wait for their shine.
final stickerSurfaceProvider =
    FutureProvider.autoDispose.family<StickerSurface?, String>(
  (ref, imageSrc) async {
    StickerSurface? surface;
    var disposed = false;
    ref.onDispose(() {
      disposed = true;
      surface?.dispose();
    });
    final artwork = await ref.watch(stickerArtworkProvider(imageSrc).future);
    if (artwork == null || disposed) return null;
    final created = await StickerSurface.of(artwork.painter);
    if (disposed) {
      created.dispose();
      return null;
    }
    ref.keepAlive();
    return surface = created;
  },
);

/// The chosen [effects], glitter and the plastic coating over it, to paint over
/// a sticker.
///
/// The lamp that lights both doesn't move: it is up and to the left of the
/// screen. Glitter twinkles as the sticker turns or moves under it, also when
/// the board scrolls, and is still otherwise.
class StickerShine extends StatefulWidget {
  const StickerShine({
    required this.program,
    required this.surface,
    required this.effects,
    required this.angle,
    required this.position,
    required this.unit,
    required this.glare,
    required this.seed,
    this.scroll,
    super.key,
  });

  final ui.FragmentProgram program;
  final StickerSurface surface;
  final StickerEffects effects;

  /// How much the sticker is turned, clockwise in radians.
  final double angle;

  /// Position on the board, in board units. A reflection crosses the sticker as
  /// it changes.
  final Offset position;

  /// Logical pixels per board unit.
  final double unit;

  /// Visibility of that reflection, from 0 to 1.
  final double glare;

  /// Makes the flakes of each sticker different.
  final int seed;

  /// The board's scroll, or null if it shouldn't make the glitter twinkle.
  final ScrollController? scroll;

  @override
  State<StickerShine> createState() => _StickerShineState();
}

class _StickerShineState extends State<StickerShine> {
  late final ui.FragmentShader _shader = widget.program.fragmentShader();

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: _ShinePainter(
            shader: _shader,
            surface: widget.surface,
            effects: widget.effects,
            angle: widget.angle,
            position: widget.position,
            unit: widget.unit,
            pixelRatio: MediaQuery.devicePixelRatioOf(context),
            glare: widget.glare,
            seed: widget.seed,
            scroll: widget.scroll,
          ),
        ),
      );
}

class _ShinePainter extends CustomPainter {
  const _ShinePainter({
    required this.shader,
    required this.surface,
    required this.effects,
    required this.angle,
    required this.position,
    required this.unit,
    required this.pixelRatio,
    required this.glare,
    required this.seed,
    required this.scroll,
  }) : super(repaint: scroll);

  final ui.FragmentShader shader;
  final StickerSurface surface;
  final StickerEffects effects;
  final double angle;
  final Offset position;
  final double unit;
  final double pixelRatio;
  final double glare;
  final int seed;
  final ScrollController? scroll;

  static const _lamp = -3 * pi / 4;

  /// Board units a sticker moves between one reflection and the next.
  static const _glareInterval = 190.0;

  /// Beyond the border and the outline people usually draw.
  static const _inset = stickerBorderWidth + 8;

  @override
  void paint(Canvas canvas, Size size) {
    final light = Offset.fromDirection(_lamp - angle);
    final scroll = this.scroll;
    final scrolled = scroll != null && scroll.hasClients ? scroll.offset : 0.0;
    final onScreen = position - Offset(0, scrolled / unit);
    final place = Offset.fromDirection(
      onScreen.direction - angle,
      onScreen.distance,
    );
    final passed = (onScreen.dx + onScreen.dy) / _glareInterval;
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, light.dx)
      ..setFloat(3, light.dy)
      // Thin stickers have no room for it that far inside.
      ..setFloat(4, min(_inset, surface.depth * 0.5))
      ..setFloat(5, (passed - passed.floorToDouble()) * 1.7 - 0.95)
      ..setFloat(6, glare)
      ..setFloat(7, size.width / unit)
      ..setFloat(8, 1 / (unit * pixelRatio))
      ..setFloat(9, place.dx)
      ..setFloat(10, place.dy)
      ..setFloat(11, (seed % 997).toDouble())
      ..setFloat(
        12,
        switch (effects.glitter) {
          null => 0,
          GlitterColor.gold => 1,
          GlitterColor.silver => 2,
          GlitterColor.pink => 3,
          GlitterColor.blue => 4,
        },
      )
      ..setFloat(
        13,
        switch (effects.shine) {
          null => 0,
          ShineFinish.glossy => 1,
          ShineFinish.matte => 2,
        },
      )
      ..setImageSampler(0, surface.image);
    canvas.drawRect(Offset.zero & size, Paint()..shader = shader);
  }

  @override
  bool shouldRepaint(_ShinePainter oldDelegate) =>
      oldDelegate.surface != surface ||
      oldDelegate.effects != effects ||
      oldDelegate.angle != angle ||
      oldDelegate.position != position ||
      oldDelegate.unit != unit ||
      oldDelegate.pixelRatio != pixelRatio ||
      oldDelegate.glare != glare ||
      oldDelegate.seed != seed ||
      oldDelegate.scroll != scroll;
}
