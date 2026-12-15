import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/product.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_placement.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/repositories/grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/repositories/sticker_placement_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/pages/grocery_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/providers/grocery_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/product_tile.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_board.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_handle.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/providers/household_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/entities/shopping_list.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/repositories/list_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/presentation/providers/list_providers.dart';

const _superList = ShoppingList(
  id: 'list-id',
  householdId: 'home',
  name: 'Súper',
  color: ListColor.pink,
  restocks: true,
);

class _ListRepository implements ListRepository {
  @override
  Stream<List<ShoppingList>> watchLists() => Stream.value(const [_superList]);

  @override
  Future<String?> openListId() async => null;

  @override
  Future<void> saveOpenListId(String id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

class _Placements implements StickerPlacementRepository {
  _Placements(this.saved);

  final Map<String, StickerPlacement> saved;

  @override
  Future<Map<String, StickerPlacement>> load() async => {...saved};

  @override
  Future<void> save(Map<String, StickerPlacement> placements) async =>
      saved.addAll(placements);
}

class _Groceries implements GroceryRepository {
  final List<String> bought = [];

  @override
  Future<void> markBought(String id) async => bought.add(id);

  @override
  Future<void> markEmpty(String id) async {}

  @override
  Stream<List<Product>> watchProducts(String listId) => const Stream.empty();

  @override
  Stream<List<Product>> watchHouseholdProducts() => const Stream.empty();

  @override
  Future<Product> addProduct(String listId, String name, int lastsDays,
          {Uint8List? stickerSvg}) =>
      throw UnimplementedError();

  @override
  Future<void> updateProduct(String id, {String? name, int? lastsDays}) =>
      throw UnimplementedError();

  @override
  Future<void> updateSticker(String id, Uint8List stickerSvg) =>
      throw UnimplementedError();

  @override
  Future<void> deleteProduct(String id) => throw UnimplementedError();
}

Product _product(String id, {bool available = false}) => Product(
      id: id,
      name: id,
      lastsDays: 5,
      lastBoughtAt:
          available ? DateTime.now().toUtc().millisecondsSinceEpoch : null,
      updatedAt: 0,
      sequence: 0,
      lastWriterMemberId: '',
    );

/// Without its margins the board is 400 wide, so its units are logical pixels.
Future<(_Placements, _Groceries)> _pumpPage(
  WidgetTester tester,
  Map<String, StickerPlacement> saved, {
  List<Product>? products,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(450.5, 800);
  addTearDown(tester.view.reset);
  final placements = _Placements({...saved});
  final groceries = _Groceries();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        groceryRepositoryProvider.overrideWithValue(groceries),
        stickerPlacementRepositoryProvider.overrideWithValue(placements),
        listRepositoryProvider.overrideWithValue(_ListRepository()),
        productsProvider.overrideWith(
          (ref, _) => Stream.value(products ?? saved.keys.map(_product).toList()),
        ),
        currentHouseholdProvider.overrideWith(
          (ref) async => const Household(id: 'home', name: 'Casa'),
        ),
      ],
      child: const MaterialApp(home: GroceryPage()),
    ),
  );
  await tester.pumpAndSettle();
  return (placements, groceries);
}

Finder _tile(String id) =>
    find.ancestor(of: find.text(id), matching: find.byType(ProductTile));

/// A point on the sticker itself, above its name.
Offset _stickerCenter(WidgetTester tester, String id) {
  final tile = tester.widget<ProductTile>(_tile(id));
  return tester.getTopLeft(_tile(id)) +
      tile.sticker.placement.position -
      tile.sticker.bounds.topLeft;
}

Future<void> _arrange(WidgetTester tester) async {
  await tester.tap(find.text('Acomodar'));
  await tester.pumpAndSettle();
}

void main() {
  const leche = StickerPlacement(position: Offset(80, 80));
  const pan = StickerPlacement(position: Offset(280, 80));

  testWidgets('dragging moves a sticker and remembers where it was left',
      (tester) async {
    final (placements, groceries) =
        await _pumpPage(tester, {'Leche': leche, 'Pan': pan});
    await _arrange(tester);

    await tester.timedDragFrom(
      _stickerCenter(tester, 'Leche'),
      const Offset(40, 200),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();

    expect(
      (placements.saved['Leche']!.position - const Offset(120, 280)).distance,
      lessThan(1),
    );
    expect(placements.saved['Pan'], pan);
    expect(groceries.bought, isEmpty);
  });

  testWidgets('a sticker dragged onto another one stops beside it',
      (tester) async {
    final (placements, _) =
        await _pumpPage(tester, {'Leche': leche, 'Pan': pan});
    await _arrange(tester);

    await tester.timedDragFrom(
      _stickerCenter(tester, 'Leche'),
      const Offset(185, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pumpAndSettle();

    final distance =
        (placements.saved['Leche']!.position - pan.position).distance;
    expect(distance, greaterThan(55));
    expect(distance, lessThan(120));
    expect(
      tester.getRect(find.text('Leche')).overlaps(
            tester.getRect(find.text('Pan')),
          ),
      isFalse,
    );
  });

  testWidgets('one handle only turns and the other only resizes',
      (tester) async {
    final (placements, _) = await _pumpPage(
      tester,
      {'Leche': const StickerPlacement(position: Offset(200, 250))},
    );
    await _arrange(tester);
    final center = _stickerCenter(tester, 'Leche');
    await tester.tapAt(center);
    await tester.pumpAndSettle();

    // Every drag goes a third of a turn around and 1.3 times farther away.
    Future<StickerPlacement> drag(StickerHandle handle) async {
      final start = tester.getCenter(find.byKey(ValueKey(handle)));
      final arm = start - center;
      final gesture = await tester.startGesture(start);
      for (var step = 1; step <= 10; step++) {
        await gesture.moveTo(
          center +
              Offset.fromDirection(
                arm.direction + 2 * pi / 3 * step / 10,
                arm.distance * (1 + 0.03 * step),
              ),
        );
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      return placements.saved['Leche']!;
    }

    final turned = await drag(StickerHandle.rotate);
    expect(turned.rotation, closeTo(2 * pi / 3, 0.02));
    expect(turned.scale, 1);

    final resized = await drag(StickerHandle.resize);
    expect(resized.rotation, turned.rotation);
    expect(resized.scale, closeTo(1.3, 0.02));
    expect((resized.position - const Offset(200, 250)).distance, lessThan(1));
  });

  testWidgets('a held sticker rises over a shadow until it is released',
      (tester) async {
    final shadow = find.byKey(const ValueKey('sticker-shadow'));
    final (placements, _) =
        await _pumpPage(tester, {'Leche': leche, 'Pan': pan});
    await _arrange(tester);
    expect(shadow, findsNothing);

    final gesture =
        await tester.startGesture(_stickerCenter(tester, 'Leche'));
    await gesture.moveBy(const Offset(0, 150));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.descendant(of: _tile('Leche'), matching: shadow),
        findsOneWidget);
    expect(find.descendant(of: _tile('Pan'), matching: shadow), findsNothing);
    expect(find.byType(StickerHandleButton), findsNothing);

    await gesture.up();
    await tester.pumpAndSettle();
    expect(shadow, findsNothing);
    expect(find.byType(StickerHandleButton), findsNWidgets(2));
    // Shaking must not leave the sticker turned.
    expect(placements.saved['Leche']!.rotation, 0);
  });

  testWidgets('a second finger anywhere resizes and turns', (tester) async {
    final (placements, _) = await _pumpPage(
      tester,
      {'Leche': const StickerPlacement(position: Offset(200, 250))},
    );
    await _arrange(tester);
    final center = _stickerCenter(tester, 'Leche');

    final first = await tester.startGesture(center, pointer: 1);
    final second =
        await tester.startGesture(center + const Offset(100, 0), pointer: 2);
    await second.moveTo(center + const Offset(0, 150));
    await second.up();
    await first.up();
    await tester.pumpAndSettle();

    final saved = placements.saved['Leche']!;
    expect(saved.scale, closeTo(1.5, 0.01));
    expect(saved.rotation, closeTo(pi / 2, 0.01));
  });

  testWidgets('taps change status only when not arranging', (tester) async {
    final (_, groceries) = await _pumpPage(tester, {'Leche': leche});

    await _arrange(tester);
    await tester.tapAt(_stickerCenter(tester, 'Leche'));
    await tester.pumpAndSettle();
    expect(groceries.bought, isEmpty);

    await tester.tap(find.text('Listo'));
    await tester.pumpAndSettle();
    await tester.tapAt(_stickerCenter(tester, 'Leche'));
    await tester.pumpAndSettle();
    expect(groceries.bought, ['Leche']);
    expect(find.byType(StickerHandleButton), findsNothing);
  });

  testWidgets('the product menu starts arranging that sticker',
      (tester) async {
    await _pumpPage(tester, {'Leche': leche, 'Pan': pan});

    await tester.longPressAt(_stickerCenter(tester, 'Pan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mover o girar'));
    await tester.pumpAndSettle();

    expect(find.text('Listo'), findsOneWidget);
    final handles = find.byType(StickerHandleButton);
    expect(handles, findsNWidgets(2));
    for (var i = 0; i < 2; i++) {
      final handle = tester.getCenter(handles.at(i));
      expect((handle - _stickerCenter(tester, 'Pan')).distance, lessThan(80));
    }
  });

  testWidgets('the back button leaves arranging before leaving the app',
      (tester) async {
    await _pumpPage(tester, {'Leche': leche});
    await _arrange(tester);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.text('Acomodar'), findsOneWidget);
  });

  testWidgets('the empty board scrolls while arranging, stickers do not',
      (tester) async {
    await _pumpPage(tester, {
      'Leche': leche,
      'Lejos': const StickerPlacement(position: Offset(80, 1500)),
    });
    await _arrange(tester);
    final before = tester.getTopLeft(_tile('Leche')).dy;

    await tester.dragFrom(const Offset(300, 600), const Offset(0, -150));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(_tile('Leche')).dy, lessThan(before - 100));

    await tester.dragFrom(const Offset(300, 300), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(_tile('Leche')).dy, before);

    final far = tester.getTopLeft(_tile('Lejos'));
    // Down and back up: at the top, the board could only scroll with the second.
    for (final (dy, moved) in [(150.0, 150), (-100.0, 50)]) {
      await tester.dragFrom(_stickerCenter(tester, 'Leche'), Offset(0, dy));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(_tile('Leche')).dy, closeTo(before + moved, 1));
      expect(tester.getTopLeft(_tile('Lejos')), far);
    }
  });

  testWidgets('a mouse scrolls by dragging the background or the scrollbar',
      (tester) async {
    final (placements, groceries) = await _pumpPage(tester, {
      'Leche': leche,
      'Lejos': const StickerPlacement(position: Offset(80, 1500)),
    });
    double top() => tester.getTopLeft(_tile('Leche')).dy;
    Future<void> drag(Offset from, Offset by) async {
      await tester.dragFrom(from, by, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
    }

    for (final arranging in [false, true]) {
      if (arranging) await _arrange(tester);
      final start = top();
      await drag(const Offset(300, 600), const Offset(0, -150));
      expect(top(), lessThan(start - 100));
      await drag(const Offset(300, 400), const Offset(0, 300));
      expect(top(), closeTo(start, 0.5));

      // The scrollbar goes the other way and covers more.
      final board = tester.getRect(find.byType(StickerBoard));
      await drag(board.topRight + const Offset(-14, 40), const Offset(0, 150));
      expect(top(), lessThan(start - 250));
      await drag(board.topRight + const Offset(-14, 190), const Offset(0, -300));
      expect(top(), closeTo(start, 0.5));
    }
    expect(placements.saved['Leche'], leche);
    expect(groceries.bought, isEmpty);
  });

  testWidgets('holding a sticker at the bottom edge scrolls the board',
      (tester) async {
    final (placements, _) = await _pumpPage(tester, {
      'Leche': leche,
      'Lejos': const StickerPlacement(position: Offset(80, 1500)),
    });
    await _arrange(tester);

    final gesture = await tester.startGesture(
      _stickerCenter(tester, 'Leche'),
      kind: PointerDeviceKind.touch,
    );
    await gesture.moveTo(const Offset(250, 790));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(placements.saved['Leche']!.position.dy, greaterThan(750));
  });

  testWidgets('the shopping filter closes gaps without saving them',
      (tester) async {
    const lejos = StickerPlacement(position: Offset(80, 2500));
    final (placements, _) = await _pumpPage(
      tester,
      {'Leche': leche, 'Lejos': lejos},
      products: [_product('Leche', available: true), _product('Lejos')],
    );

    await tester.tap(find.text('Para comprar'));
    await tester.pumpAndSettle();

    expect(find.text('Leche'), findsNothing);
    expect(tester.getRect(_tile('Lejos')).bottom, lessThan(400));
    expect(placements.saved['Lejos'], lejos);
  });

  testWidgets('a board from another screen size keeps its proportions',
      (tester) async {
    await _pumpPage(tester, {'Leche': leche, 'Pan': pan});
    final wide = tester.getCenter(_tile('Pan')).dx - 30.25;
    tester.view.physicalSize = const Size(370.5, 800);
    await tester.pumpAndSettle();

    expect(tester.getCenter(_tile('Pan')).dx - 30.25, closeTo(wide * 0.8, 0.5));
    expect(tester.takeException(), isNull);
  });
}
