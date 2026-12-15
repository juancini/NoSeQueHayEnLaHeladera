import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

/// Makes a sticker look peeled off the board while it is [held]: it rises over
/// a shadow, shakes as it is carried and presses back when released.
///
/// This only changes how it looks. Where it is and what it collides with don't
/// depend on it.
class LiftedSticker extends StatefulWidget {
  const LiftedSticker({
    required this.held,
    required this.shakes,
    required this.position,
    required this.unit,
    required this.rotation,
    required this.alignment,
    required this.child,
    this.buildShine,
    super.key,
  });

  /// How far up it goes and how much wider it gets, in board units.
  static const rise = 6.0;
  static const growth = 9.0;

  final bool held;

  /// Whether it also shakes while held. Turning and resizing need it steady.
  final bool shakes;

  /// Position on the board, in board units. Its changes drive the shaking.
  final Offset position;

  /// Logical pixels per board unit.
  final double unit;

  /// Clockwise turn of [child] around [alignment], in radians.
  final double rotation;

  /// Center of the sticker inside [child].
  final Alignment alignment;

  /// The sticker before turning it.
  final Widget child;

  /// Builds what shines over [child], given how much the sticker is turned and
  /// how lifted it is, from 0 to 1.
  final Widget Function(double angle, double lift)? buildShine;

  @override
  State<LiftedSticker> createState() => _LiftedStickerState();
}

class _LiftedStickerState extends State<LiftedSticker>
    with TickerProviderStateMixin {
  static const _shadowDrop = 9.0;
  static const _shadowBlur = 5.0;
  static const _shadowOpacity = 0.32;

  static const _shakeAngle = 0.055;
  static const _shakesPerSecond = 6.5;

  /// Speeds, in board units per second, for the strongest shake and lean.
  static const _shakeSpeed = 250.0;
  static const _leanSpeed = 1000.0;
  static const _leanAngle = 0.16;

  /// 0 on the board and 1 in the air. It overshoots both to feel springy.
  late final _lift = AnimationController(
    vsync: this,
    value: 0,
    lowerBound: -0.5,
    upperBound: 1.5,
  );
  late final Ticker _ticker = createTicker(_shake);
  final _angle = ValueNotifier<double>(0);

  final _stickerKey = GlobalKey();
  _StickerShadow? _shadow;

  Duration _lastTick = Duration.zero;
  Offset _travel = Offset.zero;
  double _energy = 0;
  double _lean = 0;
  double _phase = 0;

  @override
  void initState() {
    super.initState();
    _lift.addStatusListener((status) {
      if (status.isAnimating || widget.held || _shadow == null) return;
      setState(_removeShadow);
    });
  }

  void _removeShadow() {
    _shadow?.dispose();
    _shadow = null;
  }

  /// Blurring is slow, so it is done once per lift and not on every frame.
  void _createShadow() {
    if (!mounted || !widget.held) return;
    final sticker = _stickerKey.currentContext?.findRenderObject();
    if (sticker is! RenderRepaintBoundary) return;
    setState(() {
      _removeShadow();
      _shadow = _StickerShadow.of(sticker, blur: _shadowBlur * widget.unit);
    });
  }

  @override
  void didUpdateWidget(LiftedSticker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shakes = widget.held &&
        widget.shakes &&
        !MediaQuery.disableAnimationsOf(context);
    if (widget.held != oldWidget.held) {
      _lift.animateTo(
        widget.held ? 1 : 0,
        duration: Duration(milliseconds: widget.held ? 220 : 300),
        curve: Curves.easeOutBack,
      );
      if (shakes) _energy = 1;
      if (widget.held) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _createShadow());
      }
    }
    if (!shakes) return;
    if (oldWidget.held) _travel += widget.position - oldWidget.position;
    if (!_ticker.isActive && (_energy > 0 || _travel != Offset.zero)) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  void _shake(Duration elapsed) {
    final seconds =
        ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.001, 0.05);
    _lastTick = elapsed;
    final velocity = _travel / seconds;
    _travel = Offset.zero;
    _energy = max(
      _energy * exp(-seconds / 0.22),
      min(1, velocity.distance / _shakeSpeed),
    );
    // Carried from its center, the rest of the sticker trails behind.
    final lean = (velocity.dx / _leanSpeed).clamp(-1.0, 1.0) * _leanAngle;
    _lean += (lean - _lean) * (1 - exp(-seconds / 0.08));
    _phase += seconds * 2 * pi * _shakesPerSecond;
    if (_energy < 0.02 && _lean.abs() < 0.002) {
      _energy = _lean = _phase = 0;
      _angle.value = 0;
      _ticker.stop();
      return;
    }
    _angle.value = _lean + sin(_phase) * _energy * _shakeAngle;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _lift.dispose();
    _angle.dispose();
    _removeShadow();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: Listenable.merge([_lift, _angle]),
        child: RepaintBoundary(key: _stickerKey, child: widget.child),
        builder: (context, child) {
          final lift = _lift.value;
          final shadow = _shadow;
          final buildShine = widget.buildShine;
          return LayoutBuilder(
            builder: (context, constraints) {
              Widget move(double dy, Widget child) => Transform.translate(
                    offset: Offset(0, dy * lift * widget.unit),
                    child: Transform.rotate(
                      angle: widget.rotation + _angle.value,
                      alignment: widget.alignment,
                      child: Transform.scale(
                        scale: 1 +
                            LiftedSticker.growth *
                                lift *
                                widget.unit /
                                constraints.biggest.shortestSide,
                        alignment: widget.alignment,
                        child: child,
                      ),
                    ),
                  );
              return Stack(
                clipBehavior: Clip.none,
                fit: StackFit.expand,
                children: [
                  if (shadow != null && lift > 0)
                    KeyedSubtree(
                      key: const ValueKey('sticker-shadow'),
                      child: move(
                        _shadowDrop,
                        CustomPaint(
                          painter: _ShadowPainter(
                            shadow,
                            _shadowOpacity * min(1, lift),
                          ),
                        ),
                      ),
                    ),
                  KeyedSubtree(
                    key: const ValueKey('sticker'),
                    child: move(
                      -LiftedSticker.rise,
                      Stack(
                        fit: StackFit.expand,
                        children: [
                          child!,
                          if (buildShine != null)
                            buildShine(
                              widget.rotation + _angle.value,
                              lift.clamp(0, 1),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      );
}

/// A blurred silhouette of a sticker, larger than it to fit the blur.
class _StickerShadow {
  _StickerShadow._(this.image, this.overflow);

  factory _StickerShadow.of(
    RenderRepaintBoundary sticker, {
    required double blur,
  }) {
    // Nobody can tell the resolution of something blurred.
    const resolution = 0.5;
    final margin = blur * 3;
    final size = sticker.size;
    final silhouette = sticker.toImageSync(pixelRatio: resolution);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawImage(
      silhouette,
      Offset(margin, margin) * resolution,
      Paint()
        ..colorFilter = const ColorFilter.mode(Colors.black, BlendMode.srcIn)
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: blur * resolution,
          sigmaY: blur * resolution,
          tileMode: TileMode.decal,
        ),
    );
    final picture = recorder.endRecording();
    try {
      return _StickerShadow._(
        picture.toImageSync(
          ((size.width + margin * 2) * resolution).ceil(),
          ((size.height + margin * 2) * resolution).ceil(),
        ),
        margin / size.shortestSide,
      );
    } finally {
      picture.dispose();
      silhouette.dispose();
    }
  }

  final ui.Image image;

  /// How much it sticks out on each side, relative to the sticker's box.
  final double overflow;

  void dispose() => image.dispose();
}

class _ShadowPainter extends CustomPainter {
  const _ShadowPainter(this.shadow, this.opacity);

  final _StickerShadow shadow;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(
        shadow.image,
        Offset.zero &
            Size(shadow.image.width.toDouble(), shadow.image.height.toDouble()),
        (Offset.zero & size).inflate(size.shortestSide * shadow.overflow),
        Paint()
          ..color = Colors.black.withValues(alpha: opacity)
          ..filterQuality = FilterQuality.low,
      );

  @override
  bool shouldRepaint(_ShadowPainter oldDelegate) =>
      oldDelegate.shadow != shadow || oldDelegate.opacity != opacity;
}
