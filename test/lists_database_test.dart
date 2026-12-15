import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/core/database/app_database.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/repositories/sqlite_grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/repositories/sqlite_sticker_placement_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_placement.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/data/repositories/sqlite_household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household_invite.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/data/sqlite_list_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/entities/shopping_list.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_data_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A phone with everything but the network.
class _Phone {
  _Phone._(this.database, this.directory)
      : storage =
            DrawingImageStorage(documentsDirectory: () async => directory);

  static Future<_Phone> open(Directory root, String name) async {
    final directory = await Directory('${root.path}/$name').create();
    final database = await AppDatabase.open(
      databasePath: '${directory.path}/heladera.sqlite',
    );
    addTearDown(database.close);
    return _Phone._(database, directory);
  }

  final AppDatabase database;
  final Directory directory;
  final DrawingImageStorage storage;
  late final households = SqliteHouseholdRepository(database);
  late final lists = SqliteListRepository(database, imageStorage: storage);
  late final groceries =
      SqliteGroceryRepository(database, imageStorage: storage);
  late final store = SyncDataStore(database, imageStorage: storage);

  Future<List<ShoppingList>> get allLists => lists.watchLists().first;

  Future<ShoppingList> list(String name) async =>
      (await allLists).singleWhere((list) => list.name == name);

  Future<List<String>> products(ShoppingList list) async => [
        for (final product in await groceries.watchProducts(list.id).first)
          product.name,
      ];

  /// Everything this phone would send to one it never synced with.
  Future<String> get outgoing async => jsonEncode([
        (await store.snapshotAfter(0)).changes,
        (await store.requestFor('', peerId: 'stranger'))['changes'],
        (await store.availableImageHashes()).toList(),
      ]);

  /// Everything this phone knows, also what the app doesn't show.
  Future<String> get contents async => jsonEncode([
        for (final table in ['list', 'product', 'member', 'household'])
          await database.database.query(table),
        await for (final file in directory.list(recursive: true)) file.path,
      ]);

  /// A whole sync started by this phone. Returns what each one sent.
  Future<({List<Object?> sent, List<Object?> received})> syncWith(
    _Phone other,
  ) async {
    final id = (await database.readLocalState('member_id'))!;
    final otherId = (await other.database.readLocalState('member_id'))!;
    final request = await store.requestFor('', peerId: otherId);
    final snapshot = await other.store.snapshotAfter(request['since']! as int);
    final response = await other.store.exchange(
      id,
      request,
      responseChanges: snapshot.changes,
      responseCursor: snapshot.cursor,
    );
    await store.applyResponse(
      peerId: otherId,
      peerAddress: '',
      sentThrough: request['cursor']! as int,
      response: response,
    );
    List<Object?> names(Object? changes) => [
          for (final change in changes! as List)
            ((change as Map)['row'] as Map)['name'],
        ];
    return (
      sent: names(request['changes']),
      received: names(response['changes'])
    );
  }

  /// Receives a single [row], made up as another phone could.
  Future<void> receiveRow(String table, Map<String, Object?> row) =>
      store.applyResponse(
        peerId: 'peer',
        peerAddress: '',
        sentThrough: 0,
        response: {
          'cursor': 1,
          'changes': [
            {'table': table, 'row': row},
          ],
        },
      );

  /// Receives what [other] has that this phone doesn't know yet.
  Future<void> receiveFrom(_Phone other) async {
    final id = (await other.database.readLocalState('member_id'))!;
    final request = await store.requestFor('', peerId: id);
    final snapshot = await other.store.snapshotAfter(request['since']! as int);
    await store.applyResponse(
      peerId: id,
      peerAddress: id,
      sentThrough: 0,
      response: {
        'cursor': snapshot.cursor,
        // As it travels.
        'changes': jsonDecode(jsonEncode(snapshot.changes)),
      },
    );
  }
}

void main() {
  late Directory root;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async => root = await Directory.systemTemp.createTemp('lists-'));
  tearDown(() => root.delete(recursive: true));

  Future<(_Phone, _Phone)> sharedHousehold() async {
    final first = await _Phone.open(root, 'first');
    final second = await _Phone.open(root, 'second');
    await first.households.createHousehold('Casa', 'Ana');
    await second.households
        .joinFromQr(await first.households.inviteQrPayload(), 'Beto');
    await second.receiveFrom(first);
    await first.receiveFrom(second);
    return (first, second);
  }

  test('nothing of a private list ever reaches another phone', () async {
    final (phone, other) = await sharedHousehold();
    final public = await phone.list('Súper');
    final gifts = await phone.lists.createList(
      'Regalos secretos',
      color: ListColor.mint,
      shared: false,
      restocks: false,
    );
    final scarf = await phone.groceries.addProduct(
      gifts.id,
      'Bufanda secreta',
      3,
      stickerSvg: utf8.encode('<svg>secreto</svg>'),
    );
    final secrets = {
      'secret',
      gifts.id,
      scarf.id,
      phone.storage.hashFromSource(scarf.imageSrc)!,
    };

    final changes = <String, Future<void> Function()>{
      'creating it': () async {},
      'buying': () => phone.groceries.markBought(scarf.id),
      'emptying': () => phone.groceries.markEmpty(scarf.id),
      'renaming the product': () =>
          phone.groceries.updateProduct(scarf.id, name: 'Gorro secreto'),
      'changing the sticker': () async {
        await phone.groceries
            .updateSticker(scarf.id, utf8.encode('<svg>otro secreto</svg>'));
        final changed =
            (await phone.groceries.watchProducts(gifts.id).first).single;
        secrets.add(phone.storage.hashFromSource(changed.imageSrc)!);
      },
      'renaming the list': () =>
          phone.lists.renameList(gifts.id, 'Navidad secreta'),
      'changing its color': () =>
          phone.lists.changeColor(gifts.id, ListColor.yellow),
      'deleting the product': () => phone.groceries.deleteProduct(scarf.id),
      'deleting the list': () => phone.lists.deleteList(gifts.id),
    };
    for (final MapEntry(key: step, value: change) in changes.entries) {
      await change();
      // Something shared goes along, to know that the sync did happen.
      await phone.groceries.addProduct(public.id, 'Pan de $step', 5);
      await other.receiveFrom(phone);

      final outgoing = await phone.outgoing;
      final received = await other.contents;
      expect(outgoing, contains('Pan de $step'));
      expect(received, contains('Pan de $step'));
      for (final secret in secrets) {
        expect(outgoing, isNot(contains(secret)), reason: 'sent by $step');
        expect(received, isNot(contains(secret)), reason: 'received by $step');
      }
    }
  });

  test('a private list stays private in the next household too', () async {
    final (phone, _) = await sharedHousehold();
    final gifts = await phone.lists.createList(
      'Regalos secretos',
      color: ListColor.mint,
      shared: false,
      restocks: false,
    );
    await phone.groceries.addProduct(gifts.id, 'Bufanda secreta', 3);

    final next = await _Phone.open(root, 'next');
    await next.households.createHousehold('Otra', 'Caro');
    await phone.households
        .joinFromQr(await next.households.inviteQrPayload(), 'Ana');
    final public = (await phone.allLists).firstWhere((list) => !list.isPrivate);
    await phone.groceries.addProduct(public.id, 'Pan', 5);
    await next.receiveFrom(phone);

    expect(await phone.products(gifts), ['Bufanda secreta']);
    final received = await next.contents;
    expect(received, contains('Pan'));
    expect(received, isNot(contains('secret')));
    expect(received, isNot(contains(gifts.id)));
  });

  test('private products are not in reminders', () async {
    final (phone, _) = await sharedHousehold();
    final gifts = await phone.lists.createList('Regalos',
        color: ListColor.mint, shared: false, restocks: false);
    await phone.groceries.addProduct(gifts.id, 'Bufanda', 3);
    await phone.groceries
        .addProduct((await phone.list('Súper')).id, 'Leche', 3);

    final products = await phone.groceries.watchHouseholdProducts().first;
    expect(products.map((product) => product.name), ['Leche']);
  });

  test('both phones have the same first list without agreeing on it', () async {
    final (first, second) = await sharedHousehold();
    expect((await first.allLists).map((list) => list.name), ['Súper']);
    expect((await first.list('Súper')).id, (await second.list('Súper')).id);

    await first.groceries
        .addProduct((await first.list('Súper')).id, 'Leche', 5);
    await second.receiveFrom(first);
    expect(await second.products(await second.list('Súper')), ['Leche']);
  });

  test('shared lists travel with their products and changes', () async {
    final (first, second) = await sharedHousehold();
    final pharmacy = await first.lists.createList(
      'Farmacia',
      color: ListColor.blue,
      shared: true,
      restocks: false,
    );
    await first.groceries.addProduct(pharmacy.id, 'Curitas', 5);
    await second.receiveFrom(first);

    final received = await second.list('Farmacia');
    expect(received.restocks, isFalse);
    expect(received.color, ListColor.blue);
    expect(await second.products(received), ['Curitas']);

    await second.lists.renameList(received.id, 'Botiquín');
    await first.receiveFrom(second);
    expect((await first.list('Botiquín')).id, pharmacy.id);
    // The old name doesn't come back.
    await second.receiveFrom(first);
    expect((await second.list('Botiquín')).id, pharmacy.id);

    await second.lists.changeColor(received.id, ListColor.lilac);
    await first.receiveFrom(second);
    expect((await first.list('Botiquín')).color, ListColor.lilac);

    await first.lists.deleteList(pharmacy.id);
    await second.receiveFrom(first);
    expect((await second.allLists).map((list) => list.name), ['Súper']);
  });

  test('a sync sends only what changed since the last one', () async {
    final (first, second) = await sharedHousehold();
    final list = await first.list('Súper');
    final milk = await first.groceries.addProduct(list.id, 'Leche', 5);
    await second.groceries.addProduct(list.id, 'Pan', 5);
    expect((await first.syncWith(second)).sent, contains('Leche'));
    for (final phone in [first, second]) {
      expect(await phone.products(list), ['Leche', 'Pan']);
    }

    // Each one may send back what it just got, and then there is nothing left.
    await first.syncWith(second);
    var sync = await first.syncWith(second);
    expect([sync.sent, sync.received], [isEmpty, isEmpty]);

    await first.groceries.markBought(milk.id);
    sync = await first.syncWith(second);
    expect(sync.sent, ['Leche']);
    expect(sync.received, isEmpty);
  });

  test('older changes from another phone do not replace newer ones', () async {
    final (phone, _) = await sharedHousehold();
    for (final (table, name) in [('list', 'Súper'), ('member', 'Beto')]) {
      Future<Map<String, Object?>> row() async =>
          (await phone.database.database.query(table))
              .singleWhere((row) => row['id'] == 'known');
      await phone.database.database.update(
        table,
        {'id': 'known', 'updated_at': 100},
        where: 'name = ?',
        whereArgs: [name],
      );
      final known = await row();

      await phone.receiveRow(table, {...known, 'name': 'A', 'updated_at': 99});
      expect((await row())['name'], name);
      await phone.receiveRow(table, {...known, 'name': 'B', 'updated_at': 101});
      expect((await row())['name'], 'B');
    }
  });

  test('nothing from another household is accepted', () async {
    final (phone, _) = await sharedHousehold();
    for (final table in ['list', 'member']) {
      final known = (await phone.database.database.query(table)).first;
      final before = await phone.contents;
      await expectLater(
        phone.receiveRow(
          table,
          {...known, 'id': 'new', 'household_id': 'another'},
        ),
        throwsFormatException,
      );
      expect(await phone.contents, before);
      // It was only because of the household.
      await phone.receiveRow(table, {...known, 'id': 'new'});
      expect(await phone.contents, isNot(before));
    }
  });

  test('products are edited and deleted', () async {
    final phone = await _Phone.open(root, 'alone');
    final list = await phone.lists.createList('Mías',
        color: ListColor.mint, shared: false, restocks: true);
    final milk = await phone.groceries.addProduct(list.id, 'Leche', 5);
    Future<List<(String, int)>> saved() async => [
          for (final product
              in await phone.groceries.watchProducts(list.id).first)
            (product.name, product.lastsDays),
        ];

    await phone.groceries.updateProduct(milk.id, name: ' Leche entera ');
    expect(await saved(), [('Leche entera', 5)]);
    await phone.groceries.updateProduct(milk.id, lastsDays: 7);
    expect(await saved(), [('Leche entera', 7)]);

    for (final change in [
      () => phone.groceries.updateProduct(milk.id, lastsDays: 0),
      () => phone.groceries.updateProduct(milk.id, name: ' '),
      () => phone.groceries.addProduct(list.id, 'Pan', 0),
      () => phone.groceries.addProduct(list.id, ' ', 5),
    ]) {
      await expectLater(change(), throwsArgumentError);
    }
    expect(await saved(), [('Leche entera', 7)]);

    await phone.groceries.deleteProduct(milk.id);
    expect(await saved(), isEmpty);
  });

  test('sharing a private list sends what it already had', () async {
    final (first, second) = await sharedHousehold();
    final gifts = await first.lists.createList('Regalos',
        color: ListColor.mint, shared: false, restocks: false);
    await first.groceries.addProduct(gifts.id, 'Bufanda', 3);
    // The other phone is up to date with everything it could know.
    await first.groceries
        .addProduct((await first.list('Súper')).id, 'Leche', 5);
    await second.receiveFrom(first);
    expect((await second.allLists).map((list) => list.name), ['Súper']);

    await first.lists.shareList(gifts.id);
    await second.receiveFrom(first);
    expect(await second.products(await second.list('Regalos')), ['Bufanda']);
  });

  test('another phone cannot touch a private list', () async {
    final (first, second) = await sharedHousehold();
    final gifts = await first.lists.createList('Regalos',
        color: ListColor.mint, shared: false, restocks: false);
    final scarf = await first.groceries.addProduct(gifts.id, 'Bufanda', 3);
    final member = (await second.database.readLocalState('member_id'))!;
    final shared = (await second.store.snapshotAfter(0)).changes;
    final listRow =
        shared.firstWhere((change) => change['table'] == 'list')['row']! as Map;
    await second.groceries
        .addProduct((await second.list('Súper')).id, 'Leche', 5);
    final productRow = (await second.store.snapshotAfter(0))
        .changes
        .firstWhere((change) => change['table'] == 'product')['row']! as Map;

    // Knowing the ids is not enough to make it shared or to change it.
    for (final change in [
      {
        'table': 'list',
        'row': {...listRow, 'id': gifts.id, 'updated_at': 9999999999999},
      },
      {
        'table': 'product',
        'row': {...productRow, 'id': scarf.id, 'updated_at': 9999999999999},
      },
      {
        'table': 'product',
        'row': {...productRow, 'id': 'new', 'list_id': gifts.id},
      },
    ]) {
      await expectLater(
        first.store.applyResponse(
          peerId: member,
          peerAddress: '',
          sentThrough: 0,
          response: {
            'cursor': 99,
            'changes': [change],
          },
        ),
        throwsFormatException,
      );
    }
    expect((await first.list('Regalos')).isPrivate, isTrue);
    expect(await first.products(gifts), ['Bufanda']);
  });

  test('changing household keeps the old lists as private copies', () async {
    final (first, second) = await sharedHousehold();
    final old = await first.list('Súper');
    final milk = await first.groceries.addProduct(old.id, 'Leche', 5);
    await SqliteStickerPlacementRepository(first.database)
        .save({milk.id: const StickerPlacement(position: Offset(80, 90))});
    final backHome = await first.households.inviteQrPayload();

    final invite = HouseholdInvite(
      householdId: 'other-home',
      householdName: 'Otra',
      secret: base64UrlEncode(List.filled(32, 7)),
    ).toPayload();
    await first.households.joinFromQr(invite, 'Ana');

    final lists = await first.allLists;
    expect(lists.map((list) => list.isPrivate), [false, true]);
    expect(await first.products(lists.first), isEmpty);
    expect(await first.products(lists.last), ['Leche']);
    final copy =
        (await first.groceries.watchProducts(lists.last.id).first).single;
    final placements =
        await SqliteStickerPlacementRepository(first.database).load();
    expect(placements[copy.id]?.position, const Offset(80, 90));
    expect(await first.outgoing, isNot(contains('Leche')));

    // What is added to the copy stays here even after coming back.
    await first.groceries.addProduct(lists.last.id, 'Diario íntimo', 5);
    await first.households.joinFromQr(backHome, 'Ana');
    await first.receiveFrom(second);
    expect(await first.outgoing, isNot(contains('Diario')));
  });

  test('deleting a private list leaves nothing behind', () async {
    final (phone, _) = await sharedHousehold();
    final gifts = await phone.lists.createList('Regalos',
        color: ListColor.mint, shared: false, restocks: false);
    final scarf = await phone.groceries.addProduct(
      gifts.id,
      'Bufanda',
      3,
      stickerSvg: utf8.encode('<svg>bufanda</svg>'),
    );
    final placements = SqliteStickerPlacementRepository(phone.database);
    await placements
        .save({scarf.id: const StickerPlacement(position: Offset(80, 90))});
    await phone.lists.deleteList(gifts.id);

    expect(await placements.load(), isEmpty);
    expect(await phone.storage.read(scarf.imageSrc), isNull);
    expect(await phone.database.database.query('product'), isEmpty);
    expect((await phone.allLists).map((list) => list.name), ['Súper']);
  });

  test('private lists need no household, and shared ones do', () async {
    final phone = await _Phone.open(root, 'alone');
    final mine = await phone.lists.createList('Mías',
        color: ListColor.mint, shared: false, restocks: true);
    await phone.groceries.addProduct(mine.id, 'Mate', 5);
    expect(await phone.products(mine), ['Mate']);
    await expectLater(
      phone.lists.createList('Nuestras',
          color: ListColor.mint, shared: true, restocks: true),
      throwsStateError,
    );
    await expectLater(phone.lists.shareList(mine.id), throwsStateError);
    await expectLater(
      phone.lists.createList('  ',
          color: ListColor.mint, shared: false, restocks: true),
      throwsArgumentError,
    );
  });

  test('new lists are suggested the colors that are used the least', () async {
    final phone = await _Phone.open(root, 'colors');
    for (var i = 0; i < ListColor.values.length; i++) {
      await phone.lists.createList(
        '$i',
        color: ListColor.leastUsedIn(await phone.allLists),
        shared: false,
        restocks: true,
      );
    }
    expect(
      (await phone.allLists).map((list) => list.color).toSet(),
      ListColor.values.toSet(),
    );
  });

  test('the previous version moves its products to the first list', () async {
    final path = '${root.path}/v5.sqlite';
    final old = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 5,
        onCreate: (db, _) async {
          for (final table in [
            'household (id TEXT PRIMARY KEY, name TEXT NOT NULL)',
            'member (id TEXT PRIMARY KEY, household_id TEXT NOT NULL, name TEXT NOT NULL, updated_at INTEGER NOT NULL, deleted_at INTEGER, seq INTEGER NOT NULL)',
            'product (id TEXT PRIMARY KEY, household_id TEXT, name TEXT NOT NULL, lasts_days INTEGER NOT NULL, last_bought_at INTEGER, last_emptied_at INTEGER, updated_at INTEGER NOT NULL, deleted_at INTEGER, seq INTEGER NOT NULL, last_writer_member_id TEXT NOT NULL DEFAULT \'\', image_src TEXT, image_updated_at INTEGER)',
            'peer (member_id TEXT PRIMARY KEY, pull_cursor INTEGER NOT NULL DEFAULT 0, push_cursor INTEGER NOT NULL DEFAULT 0, address TEXT)',
            'local_state (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
            'sticker_placement (product_id TEXT PRIMARY KEY, x REAL NOT NULL, y REAL NOT NULL, scale REAL NOT NULL, rotation REAL NOT NULL)',
          ]) {
            await db.execute('CREATE TABLE $table');
          }
          await db.insert('household', {'id': 'home', 'name': 'Casa'});
          await db.insert('local_state', {'key': 'seq_counter', 'value': '40'});
          for (final (id, household, deleted) in [
            ('milk', 'home', null),
            ('gone', 'home', 5),
            ('mine', null, null),
            ('theirs', 'old-home', null),
          ]) {
            await db.insert('product', {
              'id': id,
              'household_id': household,
              'name': id,
              'lasts_days': 5,
              'updated_at': 1,
              'deleted_at': deleted,
              'seq': 3,
            });
            await db.insert('sticker_placement', {
              'product_id': id,
              'x': 50.0,
              'y': 60.0,
              'scale': 2.0,
              'rotation': 0.5,
            });
          }
        },
      ),
    );
    await old.close();

    final database = await AppDatabase.open(databasePath: path);
    addTearDown(database.close);
    final lists = await SqliteListRepository(database).watchLists().first;
    final groceries = SqliteGroceryRepository(database);
    Future<List<String>> names(ShoppingList list) async => [
          for (final product in await groceries.watchProducts(list.id).first)
            product.name,
        ];
    expect(lists.map((list) => list.householdId), ['home', null]);
    expect(await names(lists.first), ['milk']);
    // Nobody else saw these before, so nobody does now.
    expect(await names(lists.last), ['mine', 'theirs']);

    final placements = await SqliteStickerPlacementRepository(database).load();
    for (final list in lists) {
      for (final product in await groceries.watchProducts(list.id).first) {
        expect(placements[product.id]?.scale, 2);
      }
    }
    final sent = (await SyncDataStore(database).snapshotAfter(0)).changes;
    // The deletion is still news for other phones.
    expect(
      sent.map((change) => (change['row']! as Map)['name']).toSet(),
      {'Súper', 'milk', 'gone'},
    );
    // Phones that were up to date hear about the list.
    expect(
      (await SyncDataStore(database).snapshotAfter(40))
          .changes
          .map((change) => change['table']),
      ['list'],
    );
  });
}
