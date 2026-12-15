import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/sticker_svg.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_drawing.dart';

const _red = Color(0xFFE53935);
const _blue = Color(0xFF1E88E5);

StickerShape _square(
  double left,
  double top,
  double side, {
  Color color = _red,
  bool filled = true,
}) {
  // The fourth side is left open, as when the finger lifts early.
  final corners = [
    Offset(left, top),
    Offset(left + side, top),
    Offset(left + side, top + side),
    Offset(left, top + side),
  ];
  return StickerShape.fromPoints(
    [
      for (var i = 0; i < 3; i++)
        for (var step = 0; step < 20; step++)
          Offset.lerp(corners[i], corners[i + 1], step / 20)!,
      corners.last,
    ],
    color: color,
    strokeWidth: 6,
    filled: filled,
  );
}

Uint8List _svg(String body, {String viewBox = '0 0 300 300'}) => utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" viewBox="$viewBox">$body</svg>',
    );

void main() {
  group('StickerShape', () {
    test('a filled stroke closes itself and covers its inside', () {
      final shape = _square(50, 50, 100);

      expect(shape.pathData, endsWith('Z'));
      expect(shape.filled, isTrue);
      expect(shape.hitTest(const Offset(100, 100)), isTrue);
      // On the side nobody drew.
      expect(shape.hitTest(const Offset(50, 100)), isTrue);
      expect(shape.hitTest(const Offset(200, 100)), isFalse);
    });

    test('a line stays open and is only touched on the stroke', () {
      final shape = _square(50, 50, 100, filled: false);

      expect(shape.pathData, isNot(contains('Z')));
      expect(shape.hitTest(const Offset(100, 100)), isFalse);
      expect(shape.hitTest(const Offset(50, 100)), isFalse);
      expect(shape.hitTest(const Offset(150, 100)), isTrue);
    });

    test('smoothing keeps drawn corners in place', () {
      final bounds = _square(50, 50, 100).path.getBounds();

      expect(bounds.left, closeTo(50, 0.2));
      expect(bounds.right, closeTo(150, 2));
      expect(bounds.bottom, closeTo(150, 2));
    });

    test('a tap becomes a dot even with the fill tool', () {
      final dot = StickerShape.fromPoints(
        const [Offset(20, 20)],
        color: _red,
        strokeWidth: 6,
        filled: true,
      );

      expect(dot.filled, isFalse);
      expect(dot.hitTest(const Offset(22, 20)), isTrue);
    });
  });

  test('erasing removes only the topmost shape', () {
    final below = _square(50, 50, 100);
    final above = _square(80, 80, 100, color: _blue);
    final drawing = StickerDrawing([below, above]);

    final erased = drawing.eraseAt(const Offset(100, 100));
    expect(erased.shapes, [below]);
    expect(drawing.shapes, [below, above]);
    expect(drawing.eraseAt(const Offset(290, 10)), same(drawing));
  });

  group('StickerSvg', () {
    test('round-trips a drawing and encodes it the same way every time', () {
      final drawing = StickerDrawing([
        _square(50, 50, 100),
        _square(70, 70, 30, color: _blue, filled: false),
      ]);

      final bytes = StickerSvg.encode(drawing);
      final decoded = StickerSvg.decode(bytes);

      expect(decoded.shapes, drawing.shapes);
      expect(StickerSvg.encode(decoded), bytes);
      expect(utf8.decode(bytes), startsWith('<svg '));
    });

    test('remembers the chosen effects', () {
      final every = [
        for (final glitter in [null, ...GlitterColor.values])
          for (final shine in [null, ...ShineFinish.values])
            StickerEffects(glitter: glitter, shine: shine),
      ];
      for (final effects in every) {
        final drawing = StickerDrawing([_square(50, 50, 100)], effects: effects);
        expect(StickerSvg.decode(StickerSvg.encode(drawing)).effects, effects);
      }
    });

    test('understands stickers from before there were varieties', () {
      StickerEffects decode(String attribute) => StickerSvg.decode(
            utf8.encode('<svg viewBox="0 0 300 300"$attribute></svg>'),
          ).effects;

      // Without a choice they had everything there was.
      expect(decode(''), StickerEffects.standard);
      expect(decode(' data-effects="glitter shine"'), StickerEffects.standard);
      expect(decode(' data-effects=""'), StickerEffects.none);
      // And from a future version with one this app doesn't know.
      expect(
        decode(' data-effects="glitter green"'),
        const StickerEffects(glitter: GlitterColor.gold),
      );
    });

    test('accepts a drawing without shapes', () {
      expect(
        StickerSvg.decode(StickerSvg.encode(StickerDrawing.empty)).isEmpty,
        isTrue,
      );
    });

    test('rejects anything the app does not write', () {
      const style = 'fill="none" stroke="#e53935" stroke-width="6"';
      final invalid = {
        'not SVG': utf8.encode('hola'),
        'not text': Uint8List.fromList([0xFF, 0xFE, 0x00]),
        'other size': _svg('', viewBox: '0 0 10 10'),
        'script': _svg('<script>alert(1)</script>'),
        'external image': _svg('<image href="http://example.com/a.png"/>'),
        'other command': _svg('<path d="M0 0C1 1 2 2 3 3" $style/>'),
        'missing numbers': _svg('<path d="M0 0L5" $style/>'),
        'malformed number': _svg('<path d="M0 0L5 1-2" $style/>'),
        'huge coordinate': _svg('<path d="M0 0L99999 0" $style/>'),
        'missing path': _svg('<path $style/>'),
        'named color': _svg(
          '<path d="M0 0L5 5" fill="none" stroke="red" stroke-width="6"/>',
        ),
        'invalid width': _svg(
          '<path d="M0 0L5 5" fill="none" stroke="#e53935" '
          'stroke-width="NaN"/>',
        ),
      };
      // The style itself is fine, so each case fails for its own reason.
      expect(
        StickerSvg.decode(_svg('<path d="M0 0L5 5" $style/>')).shapes,
        hasLength(1),
      );
      invalid.forEach((reason, bytes) {
        expect(
          () => StickerSvg.decode(bytes),
          throwsFormatException,
          reason: reason,
        );
      });
    });
  });
}
