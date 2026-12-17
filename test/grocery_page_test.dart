import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/sticker_svg.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/product.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_placement.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/repositories/grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/repositories/sticker_placement_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/sticker_board_layout.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/pages/grocery_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/providers/grocery_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/cafe_counter.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/product_tile.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_board.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/sticker_outline.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/member.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/repositories/household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/providers/household_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/entities/shopping_list.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/repositories/list_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/presentation/providers/list_providers.dart';

class _GroceryRepository implements GroceryRepository {
  String? updatedProductId;
  String? updatedName;
  int? updatedLastsDays;
  String? deletedProductId;
  String? boughtProductId;
  String? emptiedProductId;
  String? restickeredProductId;
  Uint8List? stickerSvg;

  @override
  Stream<List<Product>> watchProducts(String listId) => Stream.value(const []);

  @override
  Stream<List<Product>> watchHouseholdProducts() => Stream.value(const []);

  @override
  Future<Product> addProduct(String listId, String name, int lastsDays,
          {Uint8List? stickerSvg}) =>
      throw UnimplementedError();

  @override
  Future<void> updateProduct(String id, {String? name, int? lastsDays}) async {
    updatedProductId = id;
    updatedName = name;
    updatedLastsDays = lastsDays;
  }

  @override
  Future<void> updateSticker(String id, Uint8List stickerSvg) async {
    restickeredProductId = id;
    this.stickerSvg = stickerSvg;
  }

  @override
  Future<void> markBought(String id) async {
    boughtProductId = id;
  }

  @override
  Future<void> markEmpty(String id) async {
    emptiedProductId = id;
  }

  @override
  Future<void> deleteProduct(String id) async {
    deletedProductId = id;
  }
}

const _superList = ShoppingList(
  id: 'list-id',
  householdId: 'home',
  name: 'Súper',
  color: ListColor.pink,
  restocks: true,
);

class _ListRepository implements ListRepository {
  _ListRepository([this.lists = const [_superList]]);

  final List<ShoppingList> lists;

  @override
  Stream<List<ShoppingList>> watchLists() => Stream.value(lists);

  @override
  Future<String?> openListId() async => null;

  @override
  Future<void> saveOpenListId(String id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      super.noSuchMethod(invocation);
}

/// A product tile on its own, sized like on the board.
class _ProductTileHost extends StatelessWidget {
  const _ProductTileHost(this.product);

  final Product product;

  @override
  Widget build(BuildContext context) {
    final sticker = PlacedSticker(
      StickerBody(outline: placeholderOutline, labelSize: const Size(60, 16)),
      const StickerPlacement(position: Offset(200, 200)),
    );
    return SizedBox.fromSize(
      size: sticker.bounds.size,
      child: ProductTile(
        product: product,
        sticker: sticker,
        unit: 1,
        labelStyle: const TextStyle(fontSize: 12),
        textScaler: TextScaler.noScaling,
        onArrange: () {},
      ),
    );
  }
}

Future<void> _pumpTile(
  WidgetTester tester,
  _GroceryRepository repository,
  Product product,
) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [groceryRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          home: Scaffold(body: Center(child: _ProductTileHost(product))),
        ),
      ),
    );

class _PlacementRepository implements StickerPlacementRepository {
  @override
  Future<Map<String, StickerPlacement>> load() async => {};

  @override
  Future<void> save(Map<String, StickerPlacement> placements) async {}
}

class _HouseholdRepository implements HouseholdRepository {
  @override
  Future<Household> createHousehold(String name, String myName) =>
      throw UnimplementedError();

  @override
  Future<Household?> current() async => null;

  @override
  Future<String> inviteQrPayload() => throw UnimplementedError();

  @override
  Future<void> joinFromQr(String payload, String myName) =>
      throw UnimplementedError();

  @override
  Stream<List<Member>> watchMembers() => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('without lists, adding a product leads to the household',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          groceryRepositoryProvider.overrideWithValue(_GroceryRepository()),
          householdRepositoryProvider.overrideWithValue(_HouseholdRepository()),
          listRepositoryProvider.overrideWithValue(_ListRepository(const [])),
        ],
        child: const MaterialApp(home: GroceryPage()),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Agregar'));
    await tester.pumpAndSettle();

    expect(find.text('Tu hogar'), findsOneWidget);
    expect(find.text('Crear un hogar'), findsOneWidget);
    expect(find.text('Agregar producto'), findsNothing);
  });

  testWidgets('renames a product and rejects an empty name', (tester) async {
    final repository = _GroceryRepository();
    const product = Product(
      id: 'milk-id',
      name: 'Leche',
      lastsDays: 5,
      updatedAt: 0,
      sequence: 0,
      lastWriterMemberId: '',
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          groceryRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: _ProductTileHost(product),
            ),
          ),
        ),
      ),
    );

    await tester.longPress(find.byType(ProductTile));
    await tester.pumpAndSettle();
    expect(find.text('Cambiar duración'), findsOneWidget);
    expect(find.text('Eliminar'), findsOneWidget);
    await tester.tap(find.text('Cambiar nombre'));
    await tester.pumpAndSettle();

    expect(find.text('Leche'), findsNWidgets(2));
    await tester.enterText(find.byType(TextFormField), '   ');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(find.text('Escribí un nombre'), findsOneWidget);
    expect(repository.updatedProductId, isNull);

    await tester.enterText(find.byType(TextFormField), '  Leche entera  ');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();

    expect(repository.updatedProductId, 'milk-id');
    expect(repository.updatedName, 'Leche entera');
    expect(find.text('Cambiar nombre'), findsNothing);
  });

  testWidgets('changes the sticker of an existing product', (tester) async {
    final repository = _GroceryRepository();
    const product = Product(
      id: 'milk-id',
      name: 'Leche',
      lastsDays: 5,
      updatedAt: 0,
      sequence: 0,
      lastWriterMemberId: '',
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          groceryRepositoryProvider.overrideWithValue(repository),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: _ProductTileHost(product),
            ),
          ),
        ),
      ),
    );

    await tester.longPress(find.byType(ProductTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cambiar dibujo'));
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const ValueKey('sticker-canvas')),
      const Offset(60, 0),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Usar dibujo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usar dibujo'));
    await tester.pumpAndSettle();

    expect(repository.restickeredProductId, 'milk-id');
    expect(StickerSvg.decode(repository.stickerSvg!).shapes, hasLength(1));
  });

  testWidgets('a short tap switches between bought and empty', (tester) async {
    Future<_GroceryRepository> tap({required int? lastBoughtAt}) async {
      final repository = _GroceryRepository();
      await tester.pumpWidget(const SizedBox());
      await _pumpTile(
        tester,
        repository,
        Product(
          id: 'milk-id',
          name: 'Leche',
          lastsDays: 5,
          lastBoughtAt: lastBoughtAt,
          updatedAt: 0,
          sequence: 0,
          lastWriterMemberId: '',
        ),
      );
      await tester.tap(find.byType(ProductTile));
      await tester.pump();
      return repository;
    }

    final missing = await tap(lastBoughtAt: null);
    expect(missing.boughtProductId, 'milk-id');
    expect(missing.emptiedProductId, isNull);

    final available =
        await tap(lastBoughtAt: DateTime.now().millisecondsSinceEpoch);
    expect(available.boughtProductId, isNull);
    expect(available.emptiedProductId, 'milk-id');
  });

  testWidgets('its menu changes the duration and deletes', (tester) async {
    final repository = _GroceryRepository();
    await _pumpTile(
      tester,
      repository,
      const Product(
        id: 'milk-id',
        name: 'Leche',
        lastsDays: 5,
        updatedAt: 0,
        sequence: 0,
        lastWriterMemberId: '',
      ),
    );
    Future<void> choose(String action) async {
      await tester.longPress(find.byType(ProductTile));
      await tester.pumpAndSettle();
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
    }

    await choose('Cambiar duración');
    await tester.enterText(find.byType(TextFormField), '0');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(repository.updatedProductId, isNull);
    await tester.enterText(find.byType(TextFormField), '12');
    await tester.tap(find.text('Guardar'));
    await tester.pumpAndSettle();
    expect(repository.updatedProductId, 'milk-id');
    expect(repository.updatedLastsDays, 12);
    expect(repository.deletedProductId, isNull);

    await choose('Eliminar');
    expect(repository.deletedProductId, 'milk-id');
  });

  testWidgets('new products fill a scrollable board in four columns',
      (tester) async {
    final products = List.generate(
      32,
      (index) => Product(
        id: 'product-$index',
        name: 'Producto $index',
        lastsDays: 5,
        updatedAt: 0,
        sequence: index,
        lastWriterMemberId: '',
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          groceryRepositoryProvider.overrideWithValue(_GroceryRepository()),
          householdRepositoryProvider.overrideWithValue(_HouseholdRepository()),
          stickerPlacementRepositoryProvider
              .overrideWithValue(_PlacementRepository()),
          listRepositoryProvider.overrideWithValue(_ListRepository()),
          productsProvider.overrideWith((ref, _) => Stream.value(products)),
        ],
        child: const MaterialApp(home: GroceryPage()),
      ),
    );
    await tester.pumpAndSettle();

    Offset position(int index) =>
        tester.getCenter(find.text('Producto $index'));
    expect(position(3).dy, position(0).dy);
    expect(position(4).dy, greaterThan(position(0).dy));
    expect(position(4).dx, closeTo(position(0).dx, 1));
    expect(position(31).dy, greaterThan(600));

    await tester.ensureVisible(find.text('Producto 31'));
    await tester.pumpAndSettle();

    expect(position(31).dy, lessThan(600));
  });

  testWidgets('the whole screen fits narrow phones and large text',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          groceryRepositoryProvider.overrideWithValue(_GroceryRepository()),
          stickerPlacementRepositoryProvider
              .overrideWithValue(_PlacementRepository()),
          listRepositoryProvider.overrideWithValue(_ListRepository()),
          productsProvider.overrideWith(
            (ref, _) => Stream.value(const [
              Product(
                id: 'milk-id',
                name: 'Leche',
                lastsDays: 5,
                updatedAt: 0,
                sequence: 0,
                lastWriterMemberId: '',
              ),
            ]),
          ),
          currentHouseholdProvider.overrideWith(
            (ref) async => const Household(
              id: 'home',
              name: 'La casa de la abuela y todos los primos',
            ),
          ),
        ],
        child: const MaterialApp(home: GroceryPage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // The buttons are outside the board, so they can't cover a sticker.
    expect(
      tester.getRect(find.byType(StickerBoard)).bottom,
      lessThanOrEqualTo(tester.getRect(find.byType(CafeCounter)).top),
    );
    await tester.tap(find.text('Acomodar'));
    await tester.pumpAndSettle();
    expect(find.text('Listo'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
