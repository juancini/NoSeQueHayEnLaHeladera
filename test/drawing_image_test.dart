import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/sticker_svg.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_drawing.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/pages/draw_product_image_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_painter.dart';

final _canvas = find.byKey(const ValueKey('sticker-canvas'));

class _Result {
  bool closed = false;
  Uint8List? svg;

  StickerDrawing get drawing => StickerSvg.decode(svg!);
}

Future<_Result> _open(WidgetTester tester, {StickerDrawing? initial}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 900);
  addTearDown(tester.view.reset);
  final result = _Result();
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result.svg = await Navigator.of(context).push<Uint8List>(
                MaterialPageRoute(
                  builder: (_) => DrawProductImagePage(initialDrawing: initial),
                ),
              );
              result.closed = true;
            },
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return result;
}

/// Draws three sides of a square around the middle of the canvas.
Future<void> _drawOpenSquare(WidgetTester tester) async {
  final center = tester.getCenter(_canvas);
  final gesture = await tester.startGesture(center + const Offset(-60, -60));
  for (final side in const [Offset(12, 0), Offset(0, 12), Offset(-12, 0)]) {
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(side);
    }
  }
  await gesture.up();
  await tester.pump();
}

int _shapesOnCanvas(WidgetTester tester) => tester
    .widgetList<CustomPaint>(
      find.descendant(of: _canvas, matching: find.byType(CustomPaint)),
    )
    .map((paint) => paint.painter)
    .whereType<StickerPainter>()
    .single
    .drawing
    .shapes
    .length;

Future<void> _use(WidgetTester tester) async {
  await tester.tap(find.text('Usar dibujo'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an untouched drawing canvas is skipped', (tester) async {
    final result = await _open(tester);

    await _use(tester);

    expect(result.closed, isTrue);
    expect(result.svg, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an outline closes and fills with its own color', (tester) async {
    final result = await _open(tester);

    await tester.tap(find.bySemanticsLabel('Color ffe53935'));
    await tester.pump();
    await _drawOpenSquare(tester);
    await _use(tester);

    final shape = result.drawing.shapes.single;
    expect(shape.filled, isTrue);
    expect(shape.color, const Color(0xFFE53935));
    expect(shape.hitTest(const Offset(150, 150)), isTrue);
  });

  testWidgets('the line tool does not fill', (tester) async {
    final result = await _open(tester);

    await tester.tap(find.text('Línea'));
    await tester.pump();
    await _drawOpenSquare(tester);
    await _use(tester);

    final shape = result.drawing.shapes.single;
    expect(shape.filled, isFalse);
    expect(shape.hitTest(const Offset(150, 150)), isFalse);
  });

  testWidgets('the eraser removes a shape and undo brings it back',
      (tester) async {
    final result = await _open(tester);
    await _drawOpenSquare(tester);

    await tester.tap(find.text('Borrador'));
    await tester.pump();
    await tester.tapAt(tester.getCenter(_canvas));
    await tester.pump();
    expect(_shapesOnCanvas(tester), 0);
    await tester.tap(find.byTooltip('Deshacer'));
    await tester.pump();
    await _use(tester);

    expect(result.drawing.shapes, hasLength(1));
  });

  testWidgets('undo, redo and clear step through the drawing', (tester) async {
    final result = await _open(tester);
    await _drawOpenSquare(tester);
    await _drawOpenSquare(tester);
    expect(_shapesOnCanvas(tester), 2);

    for (final (button, shapes) in [
      ('Limpiar', 0),
      ('Deshacer', 2),
      ('Deshacer', 1),
      ('Deshacer', 0),
      ('Rehacer', 1),
    ]) {
      await tester.tap(find.byTooltip(button));
      await tester.pump();
      expect(_shapesOnCanvas(tester), shapes, reason: button);
    }
    await _use(tester);

    expect(result.drawing.shapes, hasLength(1));
  });

  testWidgets('a second finger does not disturb the stroke', (tester) async {
    final result = await _open(tester);
    final center = tester.getCenter(_canvas);

    final first = await tester.startGesture(center, pointer: 1);
    final second =
        await tester.startGesture(center + const Offset(90, 90), pointer: 2);
    await first.moveBy(const Offset(-40, 0));
    await second.moveBy(const Offset(10, 0));
    await second.up();
    await first.moveBy(const Offset(0, -40));
    await first.up();
    await tester.pump();
    await _use(tester);

    final shape = result.drawing.shapes.single;
    expect(shape.path.getBounds().right, lessThan(160));
  });

  testWidgets('drawing does not scroll the page on a short screen',
      (tester) async {
    await _open(tester);
    // Part of the canvas is below the fold, but not where this draws.
    tester.view.physicalSize = const Size(400, 650);
    await tester.pumpAndSettle();
    final before = tester.getTopLeft(_canvas);

    await tester.dragFrom(before + const Offset(60, 60), const Offset(0, -50));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(_canvas), before);
    expect(_shapesOnCanvas(tester), 1);

    // Beside the canvas the same drag does scroll, so it was the canvas.
    await tester.dragFrom(before + const Offset(-20, 60), const Offset(0, -50));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_canvas).dy, lessThan(before.dy - 20));
  });

  testWidgets('editing keeps the existing shapes and cannot end up empty',
      (tester) async {
    final existing = StickerShape.fromPoints(
      const [Offset(10, 10), Offset(40, 10), Offset(40, 40)],
      color: const Color(0xFF43A047),
      strokeWidth: 6,
      filled: true,
    );
    final result = await _open(tester, initial: StickerDrawing([existing]));

    await tester.tap(find.byTooltip('Limpiar'));
    await tester.pump();
    await _use(tester);
    expect(result.closed, isFalse);

    await tester.tap(find.byTooltip('Deshacer'));
    await tester.pump();
    await _drawOpenSquare(tester);
    await _use(tester);

    expect(result.drawing.shapes, hasLength(2));
    expect(result.drawing.shapes.first, existing);
  });

  group('effects', () {
    // Their buttons stay at the bottom of the page, whatever is drawn.
    Future<StickerEffects> choose(
      WidgetTester tester,
      List<String> taps, {
      StickerDrawing? initial,
    }) async {
      final result = await _open(tester, initial: initial);
      if (initial?.isEmpty ?? true) await _drawOpenSquare(tester);
      for (final label in taps) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }
      await _use(tester);
      expect(tester.takeException(), isNull);
      return result.drawing.effects;
    }

    testWidgets('are all there in a new drawing', (tester) async {
      expect(await choose(tester, []), StickerEffects.standard);
      expect(
        await choose(tester, [], initial: StickerDrawing.empty),
        StickerEffects.standard,
      );
    });

    testWidgets('can be removed and added back on their own', (tester) async {
      expect(
        await choose(tester, ['Brillo']),
        const StickerEffects(glitter: GlitterColor.gold),
      );
      expect(
        await choose(tester, ['Brillo', 'Glitter', 'Brillo']),
        const StickerEffects(shine: ShineFinish.glossy),
      );
      expect(await choose(tester, ['Glitter', 'Brillo']), StickerEffects.none);
    });

    testWidgets('come in varieties that also add them', (tester) async {
      final result = await _open(tester);
      await _drawOpenSquare(tester);
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Glitter'));
      await tap(find.text('Brillo'));
      // So quickly that the page has no time to update in between.
      await tester.tap(find.bySemanticsLabel('Glitter rosa'));
      await tap(find.text('Mate'));
      // Removing and adding one back keeps the variety.
      await tap(find.text('Glitter'));
      await tap(find.text('Glitter'));
      await _use(tester);

      expect(
        result.drawing.effects,
        const StickerEffects(
          glitter: GlitterColor.pink,
          shine: ShineFinish.matte,
        ),
      );
    });

    testWidgets('of an existing sticker can be changed without drawing',
        (tester) async {
      final existing = StickerDrawing(
        [
          StickerShape.fromPoints(
            const [Offset(10, 10), Offset(40, 10), Offset(40, 40)],
            color: const Color(0xFF43A047),
            strokeWidth: 6,
            filled: true,
          ),
        ],
        effects: StickerEffects.standard,
      );
      expect(
        await choose(tester, ['Brillo'], initial: existing),
        const StickerEffects(glitter: GlitterColor.gold),
      );
    });

    testWidgets('stay as chosen when undoing strokes', (tester) async {
      final result = await _open(tester);
      await _drawOpenSquare(tester);
      await _drawOpenSquare(tester);
      await tester.tap(find.text('Glitter'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Deshacer'));
      await tester.pump();
      await _use(tester);

      expect(result.drawing.shapes, hasLength(1));
      expect(result.drawing.effects, const StickerEffects(shine: ShineFinish.glossy));
    });
  });
}
