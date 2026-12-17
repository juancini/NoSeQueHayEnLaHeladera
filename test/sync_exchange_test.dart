import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/core/database/app_database.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/repositories/sqlite_grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/data/repositories/sqlite_household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/data/sqlite_list_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/entities/shopping_list.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_data_store.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/wifi_sync_peer.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Lets a test do something right after looking for drawings, once.
class _Drawings extends DrawingImageStorage {
  _Drawings({required super.documentsDirectory});

  Future<void> Function()? afterChecking;

  @override
  Future<Set<String>> availableHashes(Iterable<String> imageSources) async {
    final hashes = await super.availableHashes(imageSources);
    final next = afterChecking;
    afterChecking = null;
    await next?.call();
    return hashes;
  }
}

class _Phone {
  _Phone(this.database, Directory directory)
      : drawings = _Drawings(documentsDirectory: () async => directory);

  final AppDatabase database;
  final _Drawings drawings;
  late final households =
      SqliteHouseholdRepository(database, imageStorage: drawings);
  late final groceries =
      SqliteGroceryRepository(database, imageStorage: drawings);
  late final _store = SyncDataStore(database, imageStorage: drawings);
  late final client = SyncClient(_store, drawings, partRows: partRows);
  int partRows = 500;
  DateTime time = DateTime(2026);
  late final host = SyncHost(_store, drawings, now: () => time);

  Future<String> get id async => (await database.readLocalState('member_id'))!;

  Future<String> add(String name, {Uint8List? drawing}) async {
    final list = (await database.database.query('list')).first['id']! as String;
    return (await groceries.addProduct(list, name, 5, stickerSvg: drawing)).id;
  }

  /// The products and the drawing each one can show.
  Future<Map<String, Uint8List?>> get products async => {
        for (final product in await groceries.watchHouseholdProducts().first)
          product.name: await drawings.read(product.imageSrc),
      };

  /// Who is in the household, and the drawing each one can show.
  Future<Map<String, Uint8List?>> get people async => {
        for (final member in await households.watchMembers().first)
          member.name: await drawings.read(member.imageSrc),
      };

  Future<void> syncWith(_Link peer) =>
      client.syncWith(peer, isCurrent: () => true);
}

/// Joins two phones without a network. What travels is converted as if it did.
class _Link implements SyncPeer {
  _Link({required this.from, required this.to});

  final _Phone from;
  final _Phone to;
  final List<String> drawingsSent = [];
  final List<String> drawingsReceived = [];

  /// The names of the products in each part, and what travelled in all.
  final List<List<Object?>> sent = [];
  final List<List<Object?>> received = [];
  int bytes = 0;

  /// Speaks like the versions that didn't know that people have drawings.
  bool isOld = false;

  /// Breaks the connection before this many drawings.
  int? maxDrawings;
  Future<void> Function()? afterNegotiating;
  void Function()? beforeSending;
  Future<void> Function()? beforeFetching;
  Future<void> Function()? beforeExchange;
  void Function()? duringExchange;
  bool losesTheAnswer = false;

  Map<String, Object?> _travel(Map<String, Object?> data) {
    final text = jsonEncode(data);
    bytes += text.length;
    return jsonDecode(text) as Map<String, Object?>;
  }

  List<Object?> _names(Map<String, Object?> data) => [
        for (final change in data['changes']! as List)
          if ((change as Map)['table'] == 'product')
            (change['row'] as Map)['name'],
      ];

  void _countDrawing() {
    final left = maxDrawings;
    if (left == 0) throw const SocketException('dropped');
    if (left != null) maxDrawings = left - 1;
  }

  @override
  Future<String> identify() => to.id;

  @override
  Future<Map<String, Object?>> negotiate(Map<String, Object?> request) async {
    if (isOld) request.remove('member_images');
    final answer =
        _travel(await to.host.negotiate(await from.id, _travel(request)));
    await afterNegotiating?.call();
    return answer;
  }

  @override
  Future<void> sendImage(String hash, Uint8List bytes) async {
    _countDrawing();
    beforeSending?.call();
    drawingsSent.add(hash);
    await to.host.receiveImage(await from.id, hash, bytes);
  }

  @override
  Future<Uint8List> getImage(String hash) async {
    _countDrawing();
    drawingsReceived.add(hash);
    await beforeFetching?.call();
    return (await to.host.imageFor(await from.id, hash))!;
  }

  @override
  Future<Map<String, Object?>> exchange(Map<String, Object?> request) async {
    await beforeExchange?.call();
    final answering = to.host.exchange(await from.id, _travel(request));
    duringExchange?.call();
    final answer = _travel(await answering);
    sent.add(_names(request));
    received.add(_names(answer));
    if (losesTheAnswer) throw const SocketException('lost');
    return answer;
  }
}

Uint8List _drawing(String text) => utf8.encode('<svg>$text</svg>');

void main() {
  late Directory root;
  late _Phone ana;
  late _Phone beto;

  Future<_Phone> open(String name) async {
    final directory = await Directory('${root.path}/$name').create();
    final database =
        await AppDatabase.open(databasePath: '${directory.path}/db');
    addTearDown(database.close);
    return _Phone(database, directory);
  }

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('exchange-');
    ana = await open('ana');
    beto = await open('beto');
    await ana.households.createHousehold('Casa', 'Ana');
    await beto.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Beto');
  });
  tearDown(() => root.delete(recursive: true));

  test('one sync leaves both phones with the same products and drawings',
      () async {
    final (milk, bread) = (_drawing('leche'), _drawing('pan'));
    await ana.add('Leche', drawing: milk);
    await beto.add('Pan', drawing: bread);
    await beto.add('Sal');

    final link = _Link(from: ana, to: beto);
    await ana.syncWith(link);
    for (final phone in [ana, beto]) {
      expect(await phone.products, {'Leche': milk, 'Pan': bread, 'Sal': null});
    }
    expect([link.drawingsSent.length, link.drawingsReceived.length], [1, 1]);

    // The drawings that are already there don't travel again.
    await ana.add('Yerba', drawing: bread);
    final again = _Link(from: ana, to: beto);
    await ana.syncWith(again);
    expect((await beto.products)['Yerba'], bread);
    expect([again.drawingsSent, again.drawingsReceived], [isEmpty, isEmpty]);
  });

  test('a phone that lost a drawing does not take it from the others',
      () async {
    final milk = _drawing('leche');
    final id = await ana.add('Leche', drawing: milk);
    await ana.syncWith(_Link(from: ana, to: beto));

    final row = (await ana.database.database.query('product')).single;
    await ana.drawings.delete(row['image_src']! as String);
    await ana.groceries.updateProduct(id, name: 'Leche entera');

    // Someone who never had it gets the product at least.
    final caro = await open('caro');
    await caro.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Caro');
    await ana.syncWith(_Link(from: ana, to: caro));
    expect(await caro.products, {'Leche entera': null});

    // And someone who has it notices, and gives it back the next time.
    await ana.syncWith(_Link(from: ana, to: beto));
    expect(await beto.products, {'Leche entera': milk});
    await ana.syncWith(_Link(from: ana, to: beto));
    expect(await ana.products, {'Leche entera': milk});
  });

  test('coming back to a household brings its products again', () async {
    final milk = _drawing('leche');
    await ana.add('Leche', drawing: milk);
    final bread = await ana.add('Pan');
    // Beto only answers, like the server, so nobody sends them unasked.
    Future<void> sync() => ana.syncWith(_Link(from: ana, to: beto));
    for (var i = 0; i < 3; i++) {
      await sync();
    }

    final invite = await ana.households.inviteQrPayload();
    await ana.households.createHousehold('Otra', 'Ana');
    await beto.groceries.deleteProduct(bread);
    await ana.households.joinFromQr(invite, 'Ana');
    expect(await ana.products, isEmpty);
    await sync();
    expect(await ana.products, {'Leche': milk});

    // What Ana took with her is not the same bread.
    await sync();
    expect(await beto.products, {'Leche': milk});
  });

  test('a drawing deleted in the middle of a sync only means trying again',
      () async {
    final shared = _drawing('compartido');
    Future<void> interrupted(_Link link) => expectLater(
          ana.syncWith(link),
          throwsA(isA<SyncInterruptedException>()),
        );

    // Ana is about to fetch it.
    final milk = await beto.add('Leche', drawing: shared);
    final fetching = _Link(from: ana, to: beto)
      ..beforeFetching = () => beto.groceries.deleteProduct(milk);
    await interrupted(fetching);
    await ana.syncWith(_Link(from: ana, to: beto));
    expect(await ana.products, isEmpty);

    // Or about to send it, and another phone told her to delete it.
    final salt = await ana.add('Sal', drawing: shared);
    await interrupted(
      _Link(from: ana, to: beto)
        ..afterNegotiating = () => ana.groceries.deleteProduct(salt),
    );
    await ana.syncWith(_Link(from: ana, to: beto));
    expect(await beto.products, isEmpty);

    // Ana has the same one, so it doesn't travel, and Beto deletes his.
    final bread = await beto.add('Pan', drawing: shared);
    await ana.add('Yerba', drawing: shared);
    await interrupted(
      _Link(from: ana, to: beto)
        ..beforeExchange = () => beto.groceries.deleteProduct(bread),
    );
    expect(await beto.products, isEmpty);
    await ana.syncWith(_Link(from: ana, to: beto));
    expect(await beto.products, {'Yerba': shared});
  });

  test('a drawing is not deleted while another phone is counting on it',
      () async {
    final shared = _drawing('compartido');
    final caro = await open('caro');
    await caro.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Caro');
    final old = await ana.add('Vieja', drawing: shared);
    await ana.syncWith(_Link(from: ana, to: beto));

    // Beto has just checked that Caro's drawing is there when Ana, who deleted
    // the only product with it, starts saving too.
    await ana.groceries.deleteProduct(old);
    await caro.add('Nueva', drawing: shared);
    late final Future<void> deleting;
    await caro.syncWith(
      _Link(from: caro, to: beto)
        ..beforeExchange = () async {
          beto.drawings.afterChecking = () async {
            deleting = ana.syncWith(_Link(from: ana, to: beto));
            await Future.any([
              deleting,
              Future<void>.delayed(const Duration(milliseconds: 300)),
            ]);
          };
        },
    );
    await deleting;
    expect(await beto.products, {'Nueva': shared});
  });

  test('syncing again fixes an answer that got lost', () async {
    await ana.add('Leche', drawing: _drawing('leche'));
    await beto.add('Pan');
    await expectLater(
      ana.syncWith(_Link(from: ana, to: beto)..losesTheAnswer = true),
      throwsA(isA<SocketException>()),
    );
    expect((await beto.products).keys, ['Leche', 'Pan']);
    expect((await ana.products).keys, ['Leche']);

    await ana.syncWith(_Link(from: ana, to: beto));
    expect((await ana.products).keys, ['Leche', 'Pan']);
    expect((await beto.products).keys, ['Leche', 'Pan']);
  });

  test('syncing without news is small, however many drawings there are',
      () async {
    for (var i = 0; i < 40; i++) {
      await ana.add('Producto $i', drawing: _drawing('$i'));
    }
    await ana.syncWith(_Link(from: ana, to: beto));
    // The size doesn't depend on the household, so this is small for any.
    final quiet = _Link(from: ana, to: beto);
    await ana.syncWith(quiet);
    expect(quiet.bytes, lessThan(1024));

    await beto.add('Pan', drawing: _drawing('pan'));
    final news = _Link(from: ana, to: beto);
    await ana.syncWith(news);
    expect(news.bytes, lessThan(3 * 1024));
    expect(await ana.products, await beto.products);
  });

  test('nobody gets back what they just sent', () async {
    for (final name in ['Leche', 'Pan', 'Sal']) {
      await ana.add(name);
    }
    final first = _Link(from: ana, to: beto);
    await ana.syncWith(first);
    expect(first.sent, [
      ['Leche', 'Pan', 'Sal'],
    ]);
    for (final (from, to) in [(ana, beto), (beto, ana), (ana, beto)]) {
      final next = _Link(from: from, to: to);
      await from.syncWith(next);
      expect([next.sent.single, next.received.single], [isEmpty, isEmpty]);
    }

    // Nor what they have just received.
    await beto.add('Yerba');
    final second = _Link(from: ana, to: beto);
    await ana.syncWith(second);
    expect(second.received.single, ['Yerba']);
    final third = _Link(from: ana, to: beto);
    await ana.syncWith(third);
    expect([third.sent.single, third.received.single], [isEmpty, isEmpty]);

    // Someone else still gets it from whoever received it.
    final caro = await open('caro');
    await caro.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Caro');
    final relayed = _Link(from: caro, to: beto);
    await caro.syncWith(relayed);
    expect(relayed.received.single, ['Leche', 'Pan', 'Sal', 'Yerba']);
  });

  test('what happens during a sync is not taken for something known', () async {
    final milk = await ana.add('Leche');
    await ana.syncWith(_Link(from: ana, to: beto));

    // Both add something after saying what they had.
    await ana.groceries.markBought(milk);
    await ana.syncWith(
      _Link(from: ana, to: beto)
        ..beforeExchange = () async {
          await ana.add('De Ana');
          await beto.add('De Beto');
        },
    );
    expect((await ana.products).keys, isNot(contains('De Beto')));
    await ana.syncWith(_Link(from: ana, to: beto));
    expect((await ana.products).keys, ['De Ana', 'De Beto', 'Leche']);
    expect((await beto.products).keys, ['De Ana', 'De Beto', 'Leche']);
  });

  test('a big household travels in parts, and goes on where it was', () async {
    ana.partRows = beto.partRows = 10;
    // Beto has more, so he still has parts left when Ana has none.
    final lists = SqliteListRepository(ana.database);
    final pharmacy = await lists.createList(
      'Farmacia',
      color: ListColor.blue,
      shared: true,
      restocks: true,
    );
    for (var i = 0; i < 14; i++) {
      await ana.groceries.addProduct(pharmacy.id, 'A$i', 5);
    }
    for (var i = 0; i < 35; i++) {
      await beto.add('B$i');
    }
    // Ana's list changes after its products, and has to arrive before them.
    await lists.renameList(pharmacy.id, 'Botiquín');

    var parts = 0;
    final first = _Link(from: ana, to: beto)
      ..beforeExchange = () async {
        if (++parts == 2) throw const SocketException('dropped');
      };
    await expectLater(ana.syncWith(first), throwsA(isA<SocketException>()));
    expect(first.sent, hasLength(1));
    final arrived = first.sent.single.toSet();
    expect(arrived, isNotEmpty);

    final second = _Link(from: ana, to: beto);
    await ana.syncWith(second);
    final rest = second.sent.expand((names) => names).toSet();
    expect(rest.intersection(arrived), isEmpty);
    for (final part in [...first.sent, ...second.sent, ...second.received]) {
      expect(part.length, lessThanOrEqualTo(10));
    }
    expect(await ana.products, hasLength(49));
    expect(await beto.products, await ana.products);
    expect(
      (await SqliteListRepository(beto.database).watchLists().first)
          .map((list) => list.name),
      ['Súper', 'Botiquín'],
    );

    // Someone new gets all of it at once, and has nothing to send back.
    final caro = await open('caro')
      ..partRows = 10;
    await caro.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Caro');
    final joining = _Link(from: caro, to: beto);
    await caro.syncWith(joining);
    expect(await caro.products, await beto.products);
    expect(joining.received.length, greaterThan(4));
    expect(joining.sent.expand((names) => names), isEmpty);
  });

  test('drawings that arrived before a cut do not travel again', () async {
    for (var i = 0; i < 6; i++) {
      await ana.add('A$i', drawing: _drawing('a$i'));
      await beto.add('B$i', drawing: _drawing('b$i'));
    }
    final sent = <String>[];
    final received = <String>[];
    for (final drawings in [4, 5, null]) {
      final link = _Link(from: ana, to: beto)..maxDrawings = drawings;
      await ana.syncWith(link).onError<SocketException>((_, __) {});
      sent.addAll(link.drawingsSent);
      received.addAll(link.drawingsReceived);
    }
    expect([sent.length, received.length], [6, 6]);
    expect(await ana.products, hasLength(12));
    expect(await beto.products, await ana.products);
    expect((await beto.products).values, everyElement(isNotNull));
  });

  test('a drawing that arrived and then went missing is asked for again',
      () async {
    final milk = _drawing('leche');
    await ana.add('Leche', drawing: milk);
    final cut = _Link(from: ana, to: beto)
      ..beforeExchange = () async => throw const SocketException('dropped');
    await expectLater(ana.syncWith(cut), throwsA(isA<SocketException>()));
    final row = (await ana.database.database.query('product')).single;
    await beto.drawings.delete(row['image_src']! as String);

    await expectLater(
      ana.syncWith(_Link(from: ana, to: beto)),
      throwsA(isA<SyncInterruptedException>()),
    );
    await ana.syncWith(_Link(from: ana, to: beto));
    expect(await beto.products, {'Leche': milk});
  });

  test('a slow connection can take longer than a negotiation lasts', () async {
    for (var i = 0; i < 6; i++) {
      await ana.add('A$i', drawing: _drawing('$i'));
    }
    final slow = _Link(from: ana, to: beto)
      ..beforeSending =
          () => beto.time = beto.time.add(const Duration(minutes: 2));
    await ana.syncWith(slow);
    expect(await beto.products, hasLength(6));
  });

  test('an answer that got lost is not taken for known by the other one',
      () async {
    await beto.add('Pan');
    await expectLater(
      ana.syncWith(_Link(from: ana, to: beto)..losesTheAnswer = true),
      throwsA(isA<SocketException>()),
    );
    // Beto believes that Ana has it, so he doesn't mention it.
    await beto.syncWith(_Link(from: beto, to: ana));
    await ana.syncWith(_Link(from: ana, to: beto));
    expect((await ana.products).keys, ['Pan']);
  });

  test('stopping halfway changes nothing on the phone that asked', () async {
    await beto.add('Pan');
    var current = true;
    await ana.client.syncWith(
      _Link(from: ana, to: beto)..beforeExchange = () async => current = false,
      isCurrent: () => current,
    );
    expect(await ana.products, isEmpty);
  });

  test('a phone that stops answers nothing from before', () async {
    await ana.add('Leche', drawing: _drawing('leche'));
    await expectLater(
      ana.syncWith(
        _Link(from: ana, to: beto)
          ..beforeExchange = () async => beto.host.reset(),
      ),
      throwsFormatException,
    );
    // Also when it was already answering.
    await expectLater(
      ana.syncWith(
        _Link(from: ana, to: beto)..duringExchange = beto.host.reset,
      ),
      throwsA(isA<SyncInterruptedException>()),
    );
    expect(await beto.products, isEmpty);
  });

  test('a negotiation is only good for five minutes', () async {
    await ana.add('Leche');
    _Link waiting(Duration wait) => _Link(from: ana, to: beto)
      ..beforeExchange = () async => beto.time = beto.time.add(wait);

    await expectLater(
      ana.syncWith(waiting(const Duration(minutes: 6))),
      throwsFormatException,
    );
    expect(await beto.products, isEmpty);
    await ana.syncWith(waiting(const Duration(minutes: 4)));
    expect((await beto.products).keys, ['Leche']);
  });

  test('only what was negotiated is accepted', () async {
    final bread = _drawing('pan');
    await ana.add('Leche');
    await beto.add('Pan', drawing: bread);
    final breadHash = sha256.convert(bread).toString();
    final link = _Link(from: ana, to: beto);
    final request = {
      ...await SyncDataStore(ana.database, imageStorage: ana.drawings)
          .requestFor('', peerId: await beto.id),
      'image_hashes': <String>[],
    };

    // Nobody asked for it yet.
    final other = _drawing('otro');
    expect(await beto.host.imageFor(await ana.id, breadHash), isNull);
    final manifest = await link.negotiate(request);
    expect(await beto.host.imageFor(await ana.id, breadHash), bread);
    expect(await beto.host.imageFor('someone', breadHash), isNull);
    await expectLater(
      beto.host.receiveImage(
        await ana.id,
        sha256.convert(other).toString(),
        other,
      ),
      throwsFormatException,
    );

    final offer = {...request, 'snapshot_id': manifest['snapshot_id']};
    for (final (who, change) in [
      ('someone', <String, Object?>{}),
      (await ana.id, {'snapshot_id': 'other'}),
      (await ana.id, {'changes': <Object?>[]}),
      (await ana.id, {'cursor': 99}),
    ]) {
      await expectLater(
        beto.host.exchange(who, {...offer, ...change}),
        throwsFormatException,
        reason: '$who $change',
      );
    }
    expect((await beto.products).keys, ['Pan']);
    await beto.host.exchange(await ana.id, offer);
    expect((await beto.products).keys, ['Leche', 'Pan']);
    // Each negotiation is for one exchange.
    await expectLater(
      beto.host.exchange(await ana.id, offer),
      throwsFormatException,
    );
  });

  group('people', () {
    final (ana1, ana2) = (_drawing('ana'), _drawing('ana otra vez'));
    Future<void> sync(_Phone from, _Phone to) =>
        from.syncWith(_Link(from: from, to: to));

    test('their drawings travel like the ones of the products', () async {
      await ana.households.updateMyDrawing(ana1);
      final first = _Link(from: ana, to: beto);
      await ana.syncWith(first);
      for (final phone in [ana, beto]) {
        expect(await phone.people, {'Ana': ana1, 'Beto': null});
      }
      final mine = await beto.households.watchMembers().first;
      expect(mine.map((member) => (member.name, member.isMe)), [
        ('Beto', true),
        ('Ana', false),
      ]);

      // Also to who asks for it, and when it changes.
      await beto.households.updateMyDrawing(_drawing('beto'));
      await ana.households.updateMyDrawing(ana2);
      await sync(beto, ana);
      for (final phone in [ana, beto]) {
        expect(await phone.people, {'Ana': ana2, 'Beto': _drawing('beto')});
      }
      // The old one is gone from both.
      for (final phone in [ana, beto]) {
        expect(
          await phone.drawings.readHash(sha256.convert(ana1).toString()),
          isNull,
        );
      }
      // Beto still has to confirm what he got.
      await sync(ana, beto);
      final quiet = _Link(from: ana, to: beto);
      await ana.syncWith(quiet);
      expect(quiet.bytes, lessThan(1024));
    });

    test('an older version still syncs, and erases nothing', () async {
      await beto.households.updateMyDrawing(ana1);
      await beto.add('Pan', drawing: _drawing('pan'));
      await beto.syncWith(_Link(from: beto, to: ana));

      // It would take a drawing it doesn't know about for a mistake.
      final caro = await open('caro');
      await caro.households
          .joinFromQr(await ana.households.inviteQrPayload(), 'Caro');
      final old = _Link(from: caro, to: beto)..isOld = true;
      await caro.syncWith(old);
      expect(old.drawingsReceived, [
        sha256.convert(_drawing('pan')).toString(),
      ]);

      // And it sends people without any.
      final row =
          (await ana.database.database.query('member', where: "name = 'Beto'"))
              .single;
      await ana.database.database.update(
        'member',
        {
          'name': 'Alberto',
          'updated_at': (row['updated_at']! as int) + 1,
          'image_src': null,
          'image_updated_at': null,
          'seq': 9999
        },
        where: 'id = ?',
        whereArgs: [row['id']],
      );
      await ana.database.writeLocalState('seq_counter', '9999');
      await sync(ana, beto);
      expect((await beto.people)['Alberto'], ana1);
    });

    test('changing a drawing deletes the one that nobody uses', () async {
      await ana.households.updateMyDrawing(ana1);
      await ana.households.updateMyDrawing(ana1);
      expect((await ana.people)['Ana'], ana1);
      await ana.households.updateMyDrawing(ana2);
      expect(
        await ana.drawings.readHash(sha256.convert(ana1).toString()),
        isNull,
      );
    });

    test('a drawing shared with a product stays while someone uses it',
        () async {
      await ana.households.updateMyDrawing(ana1);
      final milk = await ana.add('Leche', drawing: ana1);
      await sync(ana, beto);
      await ana.groceries.deleteProduct(milk);
      await sync(ana, beto);
      for (final phone in [ana, beto]) {
        expect((await phone.people)['Ana'], ana1);
      }

      await ana.add('Pan', drawing: ana1);
      await ana.households.updateMyDrawing(ana2);
      await sync(ana, beto);
      for (final phone in [ana, beto]) {
        expect((await phone.products)['Pan'], ana1);
        expect((await phone.people)['Ana'], ana2);
      }
    });

    test('who left can be taken off the list, for everyone', () async {
      final caro = await open('caro');
      final invite = await ana.households.inviteQrPayload();
      await caro.households.joinFromQr(invite, 'Caro');
      await caro.households.updateMyDrawing(_drawing('caro'));
      await sync(caro, ana);
      await sync(beto, ana);
      expect((await beto.people).keys, ['Beto', 'Ana', 'Caro']);

      await caro.households.createHousehold('Otra', 'Caro');
      await ana.households.removeMember(
        (await ana.households.watchMembers().first)
            .singleWhere((member) => member.name == 'Caro')
            .id,
      );
      await sync(ana, beto);
      for (final phone in [ana, beto]) {
        expect(await phone.people, {'Ana': null, 'Beto': null});
        expect(
          await phone.drawings
              .readHash(sha256.convert(_drawing('caro')).toString()),
          isNull,
        );
      }
      // And coming back is being someone new.
      await caro.households.joinFromQr(invite, 'Caro');
      await sync(caro, ana);
      expect((await ana.people).keys, ['Ana', 'Beto', 'Caro']);
    });

    test('someone who was taken off by mistake comes back', () async {
      await beto.households.updateMyDrawing(ana1);
      await sync(beto, ana);
      await expectLater(
        ana.households.removeMember(await ana.id),
        throwsArgumentError,
      );
      await ana.households.removeMember(await beto.id);
      expect((await ana.people).keys, ['Ana']);

      for (var i = 0; i < 2; i++) {
        await sync(ana, beto);
        await sync(beto, ana);
      }
      for (final phone in [ana, beto]) {
        expect((await phone.people)['Beto'], ana1);
      }
      final quiet = _Link(from: ana, to: beto);
      await ana.syncWith(quiet);
      expect(quiet.bytes, lessThan(1024));
    });
  });

  test('updating the app keeps the people and syncs from zero once', () async {
    final path = '${root.path}/v6.sqlite';
    final old = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (db, _) async {
          for (final table in [
            'member (id TEXT PRIMARY KEY, household_id TEXT NOT NULL, name TEXT NOT NULL, updated_at INTEGER NOT NULL, deleted_at INTEGER, seq INTEGER NOT NULL)',
            'peer (member_id TEXT PRIMARY KEY, pull_cursor INTEGER NOT NULL DEFAULT 0, push_cursor INTEGER NOT NULL DEFAULT 0, address TEXT)',
            'local_state (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          ]) {
            await db.execute('CREATE TABLE $table');
          }
          await db.insert('member', {
            'id': 'me',
            'household_id': 'home',
            'name': 'Ana',
            'updated_at': 1,
            'seq': 1,
          });
          await db.insert('local_state', {'key': 'member_id', 'value': 'me'});
          await db.insert('peer', {'member_id': 'beto', 'pull_cursor': 40});
        },
      ),
    );
    await old.close();
    final database = await AppDatabase.open(databasePath: path);
    addTearDown(database.close);
    final me =
        (await SqliteHouseholdRepository(database).watchMembers().first).single;
    expect((me.name, me.imageSrc, me.isMe), ('Ana', null, true));
    expect(await database.database.query('peer'), isEmpty);
  });

  test('the app tries again by itself when trying again helps', () {
    for (final (error, retries) in [
      (const SocketException('x'), true),
      (const HttpException('x (503)'), true),
      (const SyncInterruptedException(), true),
      (const FormatException('x'), false),
      (const SyncAuthenticationException(), false),
    ]) {
      expect(WifiSyncPeer.isRetryable(error), retries, reason: '$error');
    }
  });

  test('signatures only check with the same secret, content and time', () {
    final signature = SyncSignature(base64UrlEncode(List.filled(32, 7)));
    final other = SyncSignature(base64UrlEncode(List.filled(32, 8)));
    final body = utf8.encode('Leche');
    String minutesAgo(int minutes) =>
        '${DateTime.now().millisecondsSinceEpoch - minutes * 60000}';
    final now = SyncSignature.now();
    final signed = signature.sign(now, body);

    expect(signature.verify(now, body, signed), isTrue);
    expect(other.verify(now, body, signed), isFalse);
    expect(signature.verify(now, utf8.encode('Pan'), signed), isFalse);
    expect(signature.verify(minutesAgo(1), body, signed), isFalse);
    expect(signature.verify(now, body, signed.toUpperCase()), isFalse);
    for (final (minutes, accepted) in [
      (4, true),
      (-4, true),
      (6, false),
      (-6, false)
    ]) {
      final time = minutesAgo(minutes);
      expect(
        signature.verify(time, body, signature.sign(time, body)),
        accepted,
        reason: '$minutes minutes ago',
      );
    }
    expect(
      () => SyncSignature(base64UrlEncode(List.filled(16, 7))),
      throwsA(isA<SyncAuthenticationException>()),
    );
  });
}
