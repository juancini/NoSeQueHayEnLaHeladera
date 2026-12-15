import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../data/sticker_svg.dart';
import '../../domain/entities/sticker_drawing.dart';
import '../providers/grocery_providers.dart';
import 'sticker_outline.dart';
import 'sticker_painter.dart';

/// A sticker ready to be shown, with the [outline] it collides with.
@immutable
class StickerArtwork {
  const StickerArtwork({
    required this.painter,
    required this.outline,
    required this.effects,
  });

  final CustomPainter painter;
  final List<Offset> outline;
  final StickerEffects effects;
}

/// Artwork for each product image in use, or null when its file is missing or
/// has nothing to show.
///
/// Image names are hashes of their contents, so a loaded one never goes stale.
/// It is kept to show its list right away the next time it is opened.
final stickerArtworkProvider =
    FutureProvider.autoDispose.family<StickerArtwork?, String>(
  (ref, imageSrc) async {
    ui.Image? image;
    var disposed = false;
    ref.onDispose(() {
      disposed = true;
      image?.dispose();
    });
    final Uint8List? bytes =
        await ref.watch(drawingImageStorageProvider).read(imageSrc);
    if (bytes == null) return null;
    if (DrawingStore.isSvg(bytes)) {
      final drawing = StickerSvg.decode(bytes);
      final outline = outlineOfDrawing(drawing);
      if (outline == null) return null;
      ref.keepAlive();
      return StickerArtwork(
        painter: StickerPainter(drawing),
        outline: outline,
        effects: drawing.effects,
      );
    }
    final composed = await composeRasterSticker(bytes);
    final outline = await outlineOfImage(composed);
    if (disposed || outline == null) {
      composed.dispose();
      return null;
    }
    image = composed;
    ref.keepAlive();
    return StickerArtwork(
      painter: RasterStickerPainter(composed),
      outline: outline,
      // A PNG can't say which ones it has.
      effects: StickerEffects.standard,
    );
  },
);

/// Shows the sticker saved as [imageSrc], or [placeholder] if there is none.
class StickerView extends ConsumerWidget {
  const StickerView({
    required this.imageSrc,
    required this.placeholder,
    this.grayscale = false,
    super.key,
  });

  final String? imageSrc;
  final Widget placeholder;
  final bool grayscale;

  static const _grayscaleFilter = ColorFilter.matrix([
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0.2126, 0.7152, 0.0722, 0, 0, //
    0, 0, 0, 1, 0, //
  ]);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final source = imageSrc;
    if (source == null) return placeholder;
    return ref.watch(stickerArtworkProvider(source)).when(
          loading: () => const SizedBox.shrink(),
          error: (_, __) => placeholder,
          data: (artwork) {
            if (artwork == null) return placeholder;
            final sticker = AspectRatio(
              aspectRatio: 1,
              child: CustomPaint(painter: artwork.painter),
            );
            return grayscale
                ? ColorFiltered(colorFilter: _grayscaleFilter, child: sticker)
                : sticker;
          },
        );
  }
}
