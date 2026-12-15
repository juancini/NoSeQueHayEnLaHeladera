import 'dart:math';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_placement.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/sticker_board_layout.dart';

StickerBody _body({
  double width = 0.8,
  double height = 0.8,
  double label = 50,
}) =>
    StickerBody(
      outline: [
        Offset(-width / 2, -height / 2),
        Offset(width / 2, -height / 2),
        Offset(width / 2, height / 2),
        Offset(-width / 2, height / 2),
      ],
      labelSize: Size(label, 16),
    );

StickerBody _triangle() => StickerBody(
      outline: const [Offset(-0.4, -0.4), Offset(0.4, -0.4), Offset(-0.4, 0.4)],
      labelSize: const Size(30, 16),
    );

Path _path(PlacedSticker sticker) => Path()
  ..addPolygon(sticker.outline, true)
  ..addRect(sticker.label);

/// Checks overlaps with path operations, independently from the layout's math.
void _expectApart(Iterable<PlacedSticker> stickers) {
  final all = stickers.toList();
  for (var i = 0; i < all.length; i++) {
    expect(all[i].bounds.left, greaterThanOrEqualTo(-0.01));
    expect(all[i].bounds.top, greaterThanOrEqualTo(-0.01));
    expect(
      all[i].bounds.right,
      lessThanOrEqualTo(StickerBoardLayout.width + 0.01),
    );
    for (var j = i + 1; j < all.length; j++) {
      final overlap = Path.combine(
        PathOperation.intersect,
        _path(all[i]),
        _path(all[j]),
      ).getBounds();
      expect(overlap.width * overlap.height, lessThan(0.01),
          reason: 'stickers $i and $j overlap');
    }
  }
}

void main() {
  test('new stickers fill four columns from the top', () {
    final stickers = StickerBoardLayout.arrange(
      {for (var i = 0; i < 6; i++) '$i': _body()},
      const {},
    );

    _expectApart(stickers.values);
    final tops = [for (final item in stickers.values) item.bounds.top];
    expect(tops.take(4).toSet(), hasLength(1));
    expect(tops[4], greaterThan(tops[0] + 60));
    expect(
      stickers['0']!.placement.position.dx,
      lessThan(stickers['1']!.placement.position.dx),
    );
  });

  test('keeps saved placements and only moves the sticker that overlaps', () {
    const first = StickerPlacement(position: Offset(100, 100), rotation: 0.4);
    const second = StickerPlacement(position: Offset(120, 110));
    final stickers = StickerBoardLayout.arrange(
      {'first': _body(), 'second': _body(), 'new': _body()},
      const {'first': first, 'second': second},
    );

    _expectApart(stickers.values);
    expect(stickers['first']!.placement, first);
    expect(stickers['second']!.placement, isNot(second));
    expect(
      (stickers['second']!.placement.position - second.position).distance,
      lessThan(120),
    );
  });

  test('a sticker cannot be dropped on another one or on its name', () {
    final fixed = PlacedSticker(
      _body(label: 90),
      const StickerPlacement(position: Offset(200, 200)),
    );
    final moving = PlacedSticker(
      _body(),
      const StickerPlacement(position: Offset(60, 60)),
    );

    for (final target in [fixed.placement.position, fixed.label.center]) {
      final moved = StickerBoardLayout.moveToward(
        moving,
        StickerPlacement(position: target),
        [fixed],
      );
      _expectApart([fixed, moved]);
      expect(moved.placement, isNot(moving.placement));
    }
  });

  test('a free spot is reached exactly, past whatever is in between', () {
    final fixed = PlacedSticker(
      _body(),
      const StickerPlacement(position: Offset(200, 200)),
    );
    const target = StickerPlacement(position: Offset(340, 200), rotation: 1);
    final moved = StickerBoardLayout.moveToward(
      PlacedSticker(
        _body(),
        const StickerPlacement(position: Offset(60, 200)),
      ),
      target,
      [fixed],
    );

    expect(moved.placement, target);
  });

  test('collisions follow the outline, not the rectangle around it', () {
    const left = StickerPlacement(position: Offset(180, 200));
    const right = StickerPlacement(position: Offset(233, 200), rotation: pi);
    // Their long sides face each other, so they fit closer than two squares.
    final triangle = PlacedSticker(_triangle(), left);
    final turned = PlacedSticker(_triangle(), right);
    expect(triangle.bounds.overlaps(turned.bounds), isTrue);
    _expectApart([triangle, turned]);
    expect(StickerBoardLayout.isFree(triangle, [turned]), isTrue);
    expect(
      StickerBoardLayout.arrange(
        {'left': _triangle(), 'right': _triangle()},
        const {'left': left, 'right': right},
      ).values.map((sticker) => sticker.placement),
      [left, right],
    );

    // In the same places, squares as wide as them don't.
    final square = _body(label: 30);
    expect(
      StickerBoardLayout.isFree(
        PlacedSticker(square, left),
        [PlacedSticker(square, right)],
      ),
      isFalse,
    );
    // Nor do the triangles once they are too close.
    expect(
      StickerBoardLayout.isFree(
        triangle,
        [turned.shift(const Offset(-60, 0))],
      ),
      isFalse,
    );
  });

  test('a touch follows the outline too', () {
    final triangle = PlacedSticker(
      _triangle(),
      const StickerPlacement(position: Offset(200, 200)),
    );
    expect(triangle.contains(const Offset(180, 180)), isTrue);
    // Inside the rectangle around it, but past its long side.
    expect(triangle.contains(const Offset(230, 230)), isFalse);
    expect(triangle.contains(triangle.label.center), isTrue);
  });

  test('the name stays below the sticker however it is turned', () {
    for (var angle = 0.0; angle < 2 * pi; angle += 0.3) {
      final sticker = PlacedSticker(
        _body(width: 0.3, height: 0.9),
        StickerPlacement(position: const Offset(200, 200), rotation: angle),
      );
      final lowest = sticker.outline.map((point) => point.dy).reduce(max);
      expect(sticker.label.top, greaterThan(lowest));
      expect(sticker.label.center.dx, closeTo(200, 0.01));
    }
  });

  test('growing between two stickers stops when there is no more room', () {
    PlacedSticker at(double x, {double height = 0.8}) => PlacedSticker(
          _body(height: height),
          StickerPlacement(position: Offset(x, 300), scale: 1),
        );
    // Walls taller than the grown sticker, so it can't slip out.
    final walls = [at(60, height: 6), at(340, height: 6)];
    final grown = StickerBoardLayout.moveToward(
      at(200),
      const StickerPlacement(position: Offset(200, 300), scale: 3.5),
      walls,
    );

    _expectApart([...walls, grown]);
    expect(grown.placement.scale, greaterThan(2));
    expect(grown.placement.scale, lessThan(3.5));
  });

  test('random moves, turns and sizes never leave an overlap', () {
    final random = Random(5);
    final bodies = {
      for (var i = 0; i < 14; i++)
        '$i': i.isEven
            ? _body(
                width: 0.3 + random.nextDouble() * 0.7,
                height: 0.3 + random.nextDouble() * 0.7,
                label: 20 + random.nextDouble() * 120,
              )
            : _triangle(),
    };
    var stickers = StickerBoardLayout.arrange(bodies, const {});
    _expectApart(stickers.values);

    for (var step = 0; step < 400; step++) {
      final id = '${random.nextInt(bodies.length)}';
      final moved = StickerBoardLayout.moveToward(
        stickers[id]!,
        StickerPlacement(
          position: Offset(
            random.nextDouble() * 460 - 30,
            random.nextDouble() * 500 - 30,
          ),
          scale: 0.6 + random.nextDouble() * 1.6,
          rotation: random.nextDouble() * 6 - 3,
        ),
        [
          for (final entry in stickers.entries)
            if (entry.key != id) entry.value,
        ],
      );
      stickers = {...stickers, id: moved};
      if (step % 20 == 0) _expectApart(stickers.values);
    }
    _expectApart(stickers.values);

    // Loading the saved result must not move anything.
    final reloaded = StickerBoardLayout.arrange(
      bodies,
      {for (final e in stickers.entries) e.key: e.value.placement},
    );
    for (final id in bodies.keys) {
      expect(reloaded[id]!.placement, stickers[id]!.placement);
    }
  });

  test('removing empty bands keeps stickers apart and side by side', () {
    final stickers = {
      'a': PlacedSticker(
        _body(),
        const StickerPlacement(position: Offset(100, 900)),
      ),
      'b': PlacedSticker(
        _body(),
        const StickerPlacement(position: Offset(300, 920)),
      ),
      'c': PlacedSticker(
        _body(),
        const StickerPlacement(position: Offset(100, 2000)),
      ),
    };

    final compact = StickerBoardLayout.withoutEmptyBands(stickers);

    _expectApart(compact.values);
    expect(compact['a']!.bounds.top, lessThan(20));
    expect(
      compact['b']!.bounds.top - compact['a']!.bounds.top,
      closeTo(20, 0.01),
    );
    expect(compact['c']!.bounds.top, lessThan(150));
  });
}
