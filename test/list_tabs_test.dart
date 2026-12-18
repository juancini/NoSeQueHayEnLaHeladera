import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/product.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_placement.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/repositories/grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/repositories/sticker_placement_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/pages/grocery_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/providers/grocery_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/presentation/widgets/notebook_page.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/presentation/providers/household_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/entities/shopping_list.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/repositories/list_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/presentation/providers/list_providers.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/presentation/widgets/list_color_picker.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/vault_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/presentation/providers/vault_providers.dart';

ShoppingList _list(
  String name, {
  String? household,
  bool restocks = true,
  ListColor color = ListColor.pink,
}) =>
    ShoppingList(
      id: name,
      householdId: household,
      name: name,
      color: color,
      restocks: restocks,
    );

class _Lists implements ListRepository {
  _Lists(this._lists, {this.lastOpen});

  List<ShoppingList> _lists;
  String? lastOpen;
  final _changes = StreamController<void>.broadcast();

  void _set(List<ShoppingList> lists) {
    _lists = lists;
    _changes.add(null);
  }

  @override
  Stream<List<ShoppingList>> watchLists() async* {
    yield _lists;
    yield* _changes.stream.map((_) => _lists);
  }

  @override
  Future<ShoppingList> createList(
    String name, {
    required ListColor color,
    required bool shared,
    required bool restocks,
  }) async {
    final list = _list(
      name,
      household: shared ? 'home' : null,
      restocks: restocks,
      color: color,
    );
    _set([..._lists, list]);
    return list;
  }

  @override
  Future<void> renameList(String id, String name) async => _set([
        for (final list in _lists)
          list.id == id
              ? ShoppingList(
                  id: id,
                  householdId: list.householdId,
                  name: name,
                  color: list.color,
                  restocks: list.restocks,
                )
              : list,
      ]);

  @override
  Future<void> changeColor(String id, ListColor color) async => _set([
        for (final list in _lists)
          list.id == id
              ? _list(
                  id,
                  household: list.householdId,
                  restocks: list.restocks,
                  color: color,
                )
              : list,
      ]);

  @override
  Future<ShoppingList> shareList(String id) async {
    final private = _lists.firstWhere((list) => list.id == id);
    final shared = _list(id, household: 'home', restocks: private.restocks);
    _set([for (final list in _lists) list.id == id ? shared : list]);
    return shared;
  }

  @override
  Future<void> deleteList(String id) async =>
      _set([..._lists.where((list) => list.id != id)]);

  @override
  Future<String?> openListId() async => lastOpen;

  @override
  Future<void> saveOpenListId(String id) async => lastOpen = id;
}

class _Groceries implements GroceryRepository {
  /// List, name and duration of each product added.
  final List<(String, String, int)> added = [];

  @override
  Future<Product> addProduct(
    String listId,
    String name,
    int lastsDays, {
    Uint8List? stickerSvg,
  }) async {
    added.add((listId, name, lastsDays));
    return Product(
      id: name,
      name: name,
      lastsDays: lastsDays,
      updatedAt: 0,
      sequence: 0,
      lastWriterMemberId: '',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Placements implements StickerPlacementRepository {
  @override
  Future<Map<String, StickerPlacement>> load() async => {};

  @override
  Future<void> save(Map<String, StickerPlacement> placements) async {}
}

/// The private lists are saved in the account, or not.
class _Vault implements VaultSync {
  _Vault({required this.isOn});

  @override
  final bool isOn;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pump(
  WidgetTester tester,
  _Lists lists, {
  _Groceries? groceries,
  bool household = true,
  VaultSync? vault,
  Size size = const Size(400, 800),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        listRepositoryProvider.overrideWithValue(lists),
        vaultSyncProvider.overrideWithValue(vault),
        groceryRepositoryProvider.overrideWithValue(groceries ?? _Groceries()),
        stickerPlacementRepositoryProvider.overrideWithValue(_Placements()),
        // Every list has a product named after it.
        productsProvider.overrideWith(
          (ref, listId) => Stream.value([
            Product(
              id: 'in-$listId',
              name: 'En $listId',
              lastsDays: 5,
              updatedAt: 0,
              sequence: 0,
              lastWriterMemberId: '',
              restocks: listId != 'Regalos',
            ),
          ]),
        ),
        currentHouseholdProvider.overrideWith(
          (ref) async =>
              household ? const Household(id: 'home', name: 'Casa') : null,
        ),
      ],
      child: const MaterialApp(home: GroceryPage()),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  final shared = _list('Súper', household: 'home');
  final gifts = _list('Regalos', restocks: false, color: ListColor.mint);

  testWidgets('each tab opens its own list and says who sees it',
      (tester) async {
    final lists = _Lists([shared, gifts]);
    await _pump(tester, lists);
    expect(find.text('En Súper'), findsOneWidget);
    expect(find.text('Casa'), findsOneWidget);
    // All of the tab works, not only its text.
    final label = tester.getRect(find.text('Regalos'));
    await tester.tapAt(label.topCenter - const Offset(0, 5));
    await tester.pumpAndSettle();
    expect(find.text('En Regalos'), findsOneWidget);
    expect(find.text('En Súper'), findsNothing);
    expect(find.text('Solo la ves vos'), findsOneWidget);
    expect(find.text('Casa'), findsNothing);
    expect(lists.lastOpen, 'Regalos');
  });

  testWidgets('opens the list that was open the last time', (tester) async {
    await _pump(tester, _Lists([shared, gifts], lastOpen: 'Regalos'));
    expect(find.text('En Regalos'), findsOneWidget);

    // Unless it is gone.
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, _Lists([shared], lastOpen: 'Regalos'));
    expect(find.text('En Súper'), findsOneWidget);
  });

  testWidgets('a new list is private unless chosen otherwise', (tester) async {
    await _pump(tester, _Lists([shared]));
    await _tap(tester, find.byIcon(Icons.add));
    // It needs a name.
    await _tap(tester, find.text('Crear'));
    expect(find.text('Nueva lista'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'Navidad');
    await tester.pump();
    await _tap(tester, find.text('Crear'));
    expect(find.text('En Navidad'), findsOneWidget);
    expect(find.text('Solo la ves vos'), findsOneWidget);
  });

  testWidgets('a new list can be for the household', (tester) async {
    await _pump(tester, _Lists([shared]));
    await _tap(tester, find.byIcon(Icons.add));
    await tester.enterText(find.byType(TextField), 'Farmacia');
    await _tap(tester, find.text('Mi hogar'));
    await _tap(tester, find.text('Crear'));
    expect(find.text('En Farmacia'), findsOneWidget);
    expect(find.text('Casa'), findsOneWidget);
  });

  testWidgets('sharing asks first, and shared lists cannot be taken back',
      (tester) async {
    await _pump(tester, _Lists([shared, gifts], lastOpen: 'Regalos'));
    await _tap(tester, find.text('Regalos'));
    await _tap(tester, find.text('Compartir con mi hogar'));
    expect(find.textContaining('Casa van a ver'), findsOneWidget);
    await _tap(tester, find.text('Cancelar'));
    expect(find.text('Solo la ves vos'), findsOneWidget);

    await _tap(tester, find.text('Regalos'));
    await _tap(tester, find.text('Compartir con mi hogar'));
    await _tap(tester, find.text('Compartir'));
    expect(find.text('Casa'), findsOneWidget);
    expect(find.text('Solo la ves vos'), findsNothing);

    await _tap(tester, find.text('Regalos'));
    expect(find.text('Eliminar lista'), findsOneWidget);
    expect(find.text('Compartir con mi hogar'), findsNothing);
  });

  testWidgets('lists are renamed and deleted from their tab', (tester) async {
    await _pump(tester, _Lists([shared, gifts]));
    // Holding works for any tab, without opening it.
    await tester.longPress(find.text('Regalos'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Cambiar nombre'));
    await tester.enterText(find.byType(TextField), 'Reyes');
    await _tap(tester, find.text('Guardar'));
    expect(find.text('Reyes'), findsOneWidget);
    expect(find.text('En Súper'), findsOneWidget);

    await tester.longPress(find.text('Reyes'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Eliminar lista'));
    expect(find.textContaining('No hay otra copia'), findsOneWidget);
    await _tap(tester, find.text('Cancelar'));
    expect(find.text('Reyes'), findsOneWidget);

    await tester.longPress(find.text('Reyes'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Eliminar lista'));
    expect(find.textContaining('No hay otra copia'), findsOneWidget);
    await _tap(tester, find.text('Eliminar'));
    expect(find.text('Reyes'), findsNothing);
    expect(find.text('En Súper'), findsOneWidget);
  });

  testWidgets('deleting a private list says where else it is deleted from',
      (tester) async {
    for (final isOn in [true, false]) {
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, _Lists([gifts]), vault: _Vault(isOn: isOn));
      await tester.longPress(find.text('Regalos'));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Eliminar lista'));
      expect(
        find.textContaining('también de tu cuenta'),
        isOn ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('No hay otra copia'),
        isOn ? findsNothing : findsOneWidget,
      );
    }
  });

  testWidgets('a keyboard rising over the page redoes almost nothing',
      (tester) async {
    await _pump(tester, _Lists([shared, gifts]));
    await _tap(tester, find.text('Agregar'));
    final page = tester.getSize(find.byType(NotebookPage));

    final rebuilt = <Type>{};
    debugOnRebuildDirtyWidget =
        (element, _) => rebuilt.add(element.widget.runtimeType);
    addTearDown(() => debugOnRebuildDirtyWidget = null);
    for (var i = 1; i <= 10; i++) {
      tester.view.viewInsets = FakeViewPadding(bottom: i * 30);
      await tester.pump(const Duration(milliseconds: 16));
    }
    debugOnRebuildDirtyWidget = null;

    // The page behind stays as it was, and so does the form over it.
    expect(tester.getSize(find.byType(NotebookPage)), page);
    expect(
      rebuilt.map((type) => '$type'),
      isNot(anyOf(contains('ProductTile'), contains('TextFormField'))),
    );
    // But the sheet did move up.
    expect(
      tester.getBottomLeft(find.text('Agregar producto')).dy,
      lessThan(800 - 300),
    );
    tester.view.resetViewInsets();
  });

  testWidgets('the color of the paper is chosen and changed', (tester) async {
    Color paper() =>
        tester.widget<NotebookPage>(find.byType(NotebookPage)).paper;
    await _pump(tester, _Lists([shared]));
    expect(paper(), ListColor.pink.paper);

    await _tap(tester, find.byIcon(Icons.add));
    await tester.enterText(find.byType(TextField), 'Farmacia');
    // Another one than the first list has, unless something else is chosen.
    expect(
      tester.widget<ListColorPicker>(find.byType(ListColorPicker)).selected,
      ListColor.mint,
    );
    await _tap(tester, find.bySemanticsLabel('Celeste'));
    await _tap(tester, find.text('Crear'));
    expect(find.text('En Farmacia'), findsOneWidget);
    expect(paper(), ListColor.blue.paper);

    await _tap(tester, find.text('Farmacia'));
    await _tap(tester, find.text('Cambiar color'));
    await _tap(tester, find.bySemanticsLabel('Amarillo'));
    expect(paper(), ListColor.yellow.paper);
    // The other list keeps its own.
    await _tap(tester, find.text('Súper'));
    expect(paper(), ListColor.pink.paper);
  });

  testWidgets('products are added to the list that is open', (tester) async {
    final groceries = _Groceries();
    await _pump(tester, _Lists([shared, gifts]), groceries: groceries);
    await _tap(tester, find.text('Agregar'));
    // It needs a name.
    await _tap(tester, find.text('Agregar').last);
    expect(groceries.added, isEmpty);
    await tester.enterText(find.byType(TextFormField), 'Yerba');
    await _tap(tester, find.text('1 semana'));
    await _tap(tester, find.text('Agregar').last);
    expect(find.text('Agregar producto'), findsNothing);

    await _tap(tester, find.text('Regalos'));
    await _tap(tester, find.text('Agregar'));
    await tester.enterText(find.byType(TextFormField), 'Bufanda');
    await _tap(tester, find.text('Agregar').last);

    expect(groceries.added, [
      ('Súper', 'Yerba', 7),
      ('Regalos', 'Bufanda', 3),
    ]);
  });

  testWidgets('what is bought once has no duration', (tester) async {
    await _pump(tester, _Lists([shared, gifts]));
    await _tap(tester, find.text('Agregar'));
    expect(find.text('¿Cuántos días suele durar?'), findsOneWidget);
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();

    await _tap(tester, find.text('Regalos'));
    await _tap(tester, find.text('Agregar'));
    expect(find.text('Agregar producto'), findsOneWidget);
    expect(find.text('¿Cuántos días suele durar?'), findsNothing);
    await tester.tapAt(const Offset(200, 20));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('En Regalos'));
    await tester.pumpAndSettle();
    expect(find.text('Cambiar dibujo'), findsOneWidget);
    expect(find.text('Cambiar duración'), findsNothing);
  });

  testWidgets('someone without a household can have private lists',
      (tester) async {
    await _pump(tester, _Lists([]), household: false);
    expect(find.text('Todavía no hay listas'), findsOneWidget);
    await _tap(tester, find.byIcon(Icons.add));
    await tester.enterText(find.byType(TextField), 'Mías');
    // Not available yet.
    await _tap(tester, find.text('Mi hogar'));
    await _tap(tester, find.text('Crear'));
    expect(find.text('En Mías'), findsOneWidget);
    expect(find.text('Solo la ves vos'), findsOneWidget);
  });

  testWidgets('many tabs and large text fit a narrow phone', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _pump(
      tester,
      _Lists([
        shared,
        for (var i = 0; i < 12; i++) _list('Una lista de nombre largo $i'),
      ]),
      size: const Size(320, 568),
    );
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byIcon(Icons.add),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.byIcon(Icons.add));
    expect(find.text('Nueva lista'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
