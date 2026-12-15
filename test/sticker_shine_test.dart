import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_drawing.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_painter.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_shine.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_surface.dart';

const _side = 334.0;

/// A circle of radius 90 around the center.
final _circle = StickerPainter(
  StickerDrawing([
    StickerShape.fromPoints(
      [
        for (var i = 0; i < 120; i++)
          const Offset(150, 150) + Offset.fromDirection(2 * pi * i / 120, 90),
      ],
      color: const Color(0xFFE53935),
      strokeWidth: 6,
      filled: true,
    ),
  ]),
);

void main() {
  testWidgets('the surface knows the way and distance to the edge',
      (tester) async {
    await tester.runAsync(() async {
      final surface = await StickerSurface.of(_circle);
      final data = (await surface.image.toByteData())!;
      // Radius of the circle with half its stroke and the white border.
      const radius = 90.0 + 3 + stickerBorderWidth;
      // Smoothing rounds off the innermost point.
      expect(surface.depth, inInclusiveRange(radius - 10, radius));

      for (var angle = 0.1; angle < 2 * pi; angle += 0.5) {
        final direction = Offset.fromDirection(angle);
        final point = const Offset(_side, _side) / 2 + direction * 80;
        final pixel = point * (surface.image.width / _side);
        final i =
            (pixel.dy.floor() * surface.image.width + pixel.dx.floor()) * 4;
        final outward = Offset(
          data.getUint8(i) / 127.5 - 1,
          data.getUint8(i + 1) / 127.5 - 1,
        );
        expect((outward - direction).distance, lessThan(0.12));
        expect(data.getUint8(i + 2) / 255 * 64, closeTo(radius - 80, 2));
      }
      surface.dispose();
    });
  });

  group('the shine', () {
    const key = ValueKey('canvas');
    const center = Offset(_side / 2, _side / 2);
    late ui.FragmentProgram program;
    late StickerSurface surface;

    Future<void> load(WidgetTester tester) => tester.runAsync(() async {
          program = await ui.FragmentProgram.fromAsset(
            'assets/shaders/sticker_shine.frag',
          );
          surface = await StickerSurface.of(_circle);
        });

    /// Paints only what goes over the sticker, as colors by screen position.
    Future<Color Function(Offset)> paint(
      WidgetTester tester, {
      double angle = 0,
      Offset position = Offset.zero,
      double glare = 0,
      int seed = 1,
      StickerEffects effects = StickerEffects.standard,
    }) async {
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox.square(
              dimension: _side,
              child: Transform.rotate(
                angle: angle,
                child: StickerShine(
                  program: program,
                  surface: surface,
                  effects: effects,
                  angle: angle,
                  position: position,
                  unit: 1,
                  glare: glare,
                  seed: seed,
                ),
              ),
            ),
          ),
        ),
      );
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      final (data, width) = (await tester.runAsync(() async {
        final image = await boundary.toImage();
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        return (data!, image.width);
      }))!;
      return (point) {
        final i = (point.dy.round() * width + point.dx.round()) * 4;
        return Color.fromARGB(
          data.getUint8(i + 3),
          data.getUint8(i),
          data.getUint8(i + 1),
          data.getUint8(i + 2),
        );
      };
    }

    /// Points spread over the middle of the sticker.
    final middle = [
      for (var x = -50.0; x <= 50; x++)
        for (var y = -50.0; y <= 50; y++) center + Offset(x, y),
    ];

    double difference(
      Color Function(Offset) a,
      Color Function(Offset) b,
    ) =>
        middle
            .map((point) => (a(point).a - b(point).a).abs())
            .reduce((a, b) => a + b) /
        middle.length;

    testWidgets('has its glint toward the lamp however the sticker is turned',
        (tester) async {
      await load(tester);
      for (final angle in [0.0, 1.0, pi, 5.0]) {
        final color = await paint(tester, angle: angle);
        // Averaged because there are flakes too. The glint is 25.5 inside.
        double opacity(double direction) {
          const samples = 60;
          var total = 0.0;
          for (var i = 0; i < samples; i++) {
            final along = direction + (i / samples - 0.5) * 0.6;
            total += color(center + Offset.fromDirection(along, 106 - 25.5)).a;
          }
          return total / samples;
        }

        expect(opacity(-3 * pi / 4), greaterThan(0.65), reason: '$angle');
        expect(opacity(pi / 4), lessThan(0.3), reason: '$angle');
        // Nothing is painted outside the sticker.
        expect(color(center + const Offset(-115, 0)).a, 0);
        expect(color(const Offset(5, 5)).a, 0);
      }
      await tester.pumpWidget(const SizedBox());
      surface.dispose();
    });

    testWidgets('has glitter that twinkles only when the sticker moves or turns',
        (tester) async {
      await load(tester);
      final still = await paint(tester);
      expect(difference(still, await paint(tester)), 0);
      expect(
        difference(still, await paint(tester, position: const Offset(30, 0))),
        greaterThan(0.01),
      );
      // As little as it shakes while carried.
      expect(
        difference(still, await paint(tester, angle: 0.05)),
        greaterThan(0.01),
      );
      expect(difference(still, await paint(tester, seed: 2)),
          greaterThan(0.01));
      await tester.pumpWidget(const SizedBox());
      surface.dispose();
    });

    testWidgets('paints only the effects the sticker has', (tester) async {
      await load(tester);
      // In the glint, and in the middle, where only glitter reaches.
      final glint = center + Offset.fromDirection(-3 * pi / 4, 106 - 25.5);
      double covered(Color Function(Offset) color) =>
          middle.map((point) => color(point).a).reduce(max);

      final none = await paint(tester, effects: StickerEffects.none);
      expect(none(glint).a, 0);
      expect(covered(none), 0);

      final shine =
          await paint(tester, effects: const StickerEffects(shine: ShineFinish.glossy));
      expect(shine(glint).a, greaterThan(0.7));
      expect(covered(shine), lessThan(0.3));

      final glitter =
          await paint(tester, effects: const StickerEffects(glitter: GlitterColor.gold));
      expect(covered(glitter), greaterThan(0.8));
      await tester.pumpWidget(const SizedBox());
      surface.dispose();
    });

    testWidgets('has no sharp glint when it is matte', (tester) async {
      await load(tester);
      Future<double> sharpest(ShineFinish finish) async {
        final color =
            await paint(tester, effects: StickerEffects(shine: finish));
        // The largest step while crossing the glint from the edge inward.
        final along = [
          for (var depth = 4.0; depth < 60; depth++)
            color(
              center + Offset.fromDirection(-3 * pi / 4, 106 - depth),
            ).a,
        ];
        expect(along.reduce(max), greaterThan(0.2));
        return [
          for (var i = 1; i < along.length; i++)
            (along[i] - along[i - 1]).abs(),
        ].reduce(max);
      }

      expect(await sharpest(ShineFinish.glossy), greaterThan(0.15));
      expect(await sharpest(ShineFinish.matte), lessThan(0.04));
      await tester.pumpWidget(const SizedBox());
      surface.dispose();
    });

    testWidgets('has glitter of the chosen color', (tester) async {
      await load(tester);
      Future<Color> average(GlitterColor glitter) async {
        final color =
            await paint(tester, effects: StickerEffects(glitter: glitter));
        final flakes =
            middle.map(color).where((color) => color.a > 0.5).toList();
        expect(flakes, isNotEmpty);
        double mean(double Function(Color) channel) =>
            flakes.map(channel).reduce((a, b) => a + b) / flakes.length;
        return Color.from(
          alpha: 1,
          red: mean((color) => color.r),
          green: mean((color) => color.g),
          blue: mean((color) => color.b),
        );
      }

      final gold = await average(GlitterColor.gold);
      expect(gold.r, greaterThan(gold.g + 0.05));
      expect(gold.g, greaterThan(gold.b + 0.1));
      final silver = await average(GlitterColor.silver);
      expect(silver.r, closeTo(silver.b, 0.05));
      final pink = await average(GlitterColor.pink);
      expect(pink.r, greaterThan(pink.b + 0.05));
      expect(pink.b, greaterThan(pink.g));
      final blue = await average(GlitterColor.blue);
      expect(blue.b, greaterThan(blue.g + 0.05));
      expect(blue.g, greaterThan(blue.r + 0.1));
      await tester.pumpWidget(const SizedBox());
      surface.dispose();
    });
  });
}
