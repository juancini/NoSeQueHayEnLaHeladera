import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui';

import '../domain/entities/sticker_drawing.dart';

/// Reads and writes stickers as standalone SVG files.
///
/// Files are valid SVG for any viewer, but [decode] only accepts the few
/// elements [encode] writes. Stickers also arrive from other phones, so
/// anything else is rejected instead of being partially rendered.
///
/// The chosen effects are an attribute that other viewers ignore, such as
/// `glitter pink shine matte`. Gold and glossy aren't written, as they came
/// first. Stickers from before effects could be chosen don't have the attribute,
/// and show the standard ones.
class StickerSvg {
  const StickerSvg._();

  static const _size = '300';
  static const _maxStrokeWidth = 100;
  static const _effects = 'data-effects';
  static const _glitter = 'glitter';
  static const _shine = 'shine';
  static const _glitterColors = {
    'silver': GlitterColor.silver,
    'pink': GlitterColor.pink,
    'blue': GlitterColor.blue,
  };
  static const _matte = 'matte';

  static final _document = RegExp(
    r'^\s*<svg((?:\s+[\w:-]+="[^"<>]*")*)\s*>(.*)</svg>\s*$',
    dotAll: true,
  );
  static final _path = RegExp(r'\s*<path((?:\s+[\w:-]+="[^"<>]*")*)\s*/>\s*');
  static final _attribute = RegExp(r'([\w:-]+)="([^"]*)"');
  static final _hexColor = RegExp(r'^#[0-9a-f]{6}$');

  static Uint8List encode(StickerDrawing drawing) {
    final effects = _encodeEffects(drawing.effects);
    final buffer = StringBuffer(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $_size $_size" '
      '$_effects="$effects">',
    );
    for (final shape in drawing.shapes) {
      final color = _formatColor(shape.color);
      buffer.write(
        '<path d="${shape.pathData}" fill="${shape.filled ? color : 'none'}" '
        'stroke="$color" stroke-width="${shape.strokeWidth}" '
        'stroke-linecap="round" stroke-linejoin="round"/>',
      );
    }
    buffer.write('</svg>');
    return utf8.encode(buffer.toString());
  }

  /// Throws a [FormatException] when [bytes] are not a sticker.
  static StickerDrawing decode(Uint8List bytes) {
    final document = _document.firstMatch(utf8.decode(bytes));
    if (document == null) throw const FormatException('Not a sticker SVG');
    final attributes = _attributes(document.group(1)!);
    if (attributes['viewBox'] != '0 0 $_size $_size') {
      throw const FormatException('Unexpected sticker size');
    }
    final body = document.group(2)!;
    final shapes = <StickerShape>[];
    var position = 0;
    while (position < body.length) {
      final match = _path.matchAsPrefix(body, position);
      if (match == null) {
        throw const FormatException('Unsupported sticker element');
      }
      shapes.add(_decodeShape(_attributes(match.group(1)!)));
      position = match.end;
    }
    return StickerDrawing(
      shapes,
      effects: _decodeEffects(attributes[_effects]),
    );
  }

  static String _encodeEffects(StickerEffects effects) => [
        if (effects.glitter case final color?) ...[
          _glitter,
          for (final entry in _glitterColors.entries)
            if (entry.value == color) entry.key,
        ],
        if (effects.shine case final finish?) ...[
          _shine,
          if (finish == ShineFinish.matte) _matte,
        ],
      ].join(' ');

  static StickerEffects _decodeEffects(String? value) {
    if (value == null) return StickerEffects.standard;
    final names = value.split(' ');
    return StickerEffects(
      glitter: names.contains(_glitter)
          ? names.map((name) => _glitterColors[name]).firstWhere(
                (color) => color != null,
                orElse: () => GlitterColor.gold,
              )
          : null,
      shine: !names.contains(_shine)
          ? null
          : names.contains(_matte)
              ? ShineFinish.matte
              : ShineFinish.glossy,
    );
  }

  static StickerShape _decodeShape(Map<String, String> attributes) {
    final stroke = attributes['stroke'] ?? '';
    final fill = attributes['fill'];
    final width = double.tryParse(attributes['stroke-width'] ?? '');
    if (!_hexColor.hasMatch(stroke) ||
        (fill != 'none' && fill != stroke) ||
        width == null ||
        !(width > 0 && width <= _maxStrokeWidth)) {
      throw const FormatException('Unsupported sticker style');
    }
    return StickerShape(
      pathData: attributes['d'] ?? '',
      color: Color(0xFF000000 | int.parse(stroke.substring(1), radix: 16)),
      strokeWidth: width,
      filled: fill != 'none',
    );
  }

  static Map<String, String> _attributes(String source) => {
        for (final match in _attribute.allMatches(source))
          match.group(1)!: match.group(2)!,
      };

  static String _formatColor(Color color) {
    final rgb = color.toARGB32() & 0xFFFFFF;
    return '#${rgb.toRadixString(16).padLeft(6, '0')}';
  }
}
