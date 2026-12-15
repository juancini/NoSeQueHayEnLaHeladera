import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/sticker_drawing.dart';
import 'sticker_painter.dart';
import 'sticker_shine.dart';
import 'sticker_surface.dart';

/// The effects of a drawing that isn't saved yet, to paint over it.
///
/// They catch up shortly after the drawing changes. Adding or changing one
/// passes a reflection over the sticker, to show what it does when it moves.
class StickerEffectsOverlay extends ConsumerStatefulWidget {
  const StickerEffectsOverlay({
    required this.drawing,
    required this.effects,
    super.key,
  });

  final StickerDrawing drawing;
  final StickerEffects effects;

  @override
  ConsumerState<StickerEffectsOverlay> createState() =>
      _StickerEffectsOverlayState();
}

class _StickerEffectsOverlayState extends ConsumerState<StickerEffectsOverlay>
    with SingleTickerProviderStateMixin {
  /// How far the sticker seems to move while an added effect is shown off.
  static const _demoTravel = 190.0;

  late final AnimationController _demo;
  StickerSurface? _surface;

  /// The drawing [_surface] belongs to, or will once it is ready.
  StickerDrawing? _measured;

  @override
  void initState() {
    super.initState();
    _demo = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    unawaited(_measure());
  }

  @override
  void didUpdateWidget(StickerEffectsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    unawaited(_measure());
    final effects = widget.effects;
    final changed = effects.glitter != null &&
            effects.glitter != oldWidget.effects.glitter ||
        effects.shine != null && effects.shine != oldWidget.effects.shine;
    if (changed && !MediaQuery.disableAnimationsOf(context)) {
      _demo.forward(from: 0);
    }
  }

  Future<void> _measure() async {
    final drawing = widget.drawing;
    if (widget.effects.isEmpty || identical(drawing, _measured)) return;
    _measured = drawing;
    StickerSurface? surface;
    if (!drawing.isEmpty) {
      try {
        surface = await StickerSurface.of(StickerPainter(drawing));
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'sticker effects',
          ),
        );
      }
    }
    // The drawing may have changed again in the meantime.
    if (!mounted || !identical(drawing, _measured)) {
      surface?.dispose();
      return;
    }
    final previous = _surface;
    setState(() => _surface = surface);
    previous?.dispose();
  }

  @override
  void dispose() {
    _demo.dispose();
    _surface?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final surface = _surface;
    if (widget.effects.isEmpty || widget.drawing.isEmpty || surface == null) {
      return const SizedBox.expand();
    }
    final program = ref.watch(stickerShineProgramProvider).when(
          data: (program) => program,
          loading: () => null,
          error: (_, __) => null,
        );
    if (program == null) return const SizedBox.expand();
    return AnimatedBuilder(
      animation: _demo,
      builder: (context, _) => StickerShine(
        program: program,
        surface: surface,
        effects: widget.effects,
        angle: 0,
        position: Offset(_demo.value * _demoTravel, 0),
        unit: 1,
        glare: sin(_demo.value * pi),
        seed: 1,
      ),
    );
  }
}
