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
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_data_store.dart';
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
  late final households = SqliteHouseholdRepository(database);
  late final groceries =
      SqliteGroceryRepository(database, imageStorage: drawings);
  late final _store = SyncDataStore(database, imageStorage: drawings);
  late final client = SyncClient(_store, drawings);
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
  Future<void> Function()? beforeFetching;
  Future<void> Function()? beforeExchange;
  void Function()? duringExchange;
  bool losesTheAnswer = false;

  Map<String, Object?> _travel(Map<String, Object?> data) =>
      jsonDecode(jsonEncode(data)) as Map<String, Object?>;

  @override
  Future<String> identify() => to.id;

  @override
  Future<Map<String, Object?>> negotiate(Map<String, Object?> request) async =>
      _travel(await to.host.negotiate(await from.id, _travel(request)));

  @override
  Future<void> sendImage(String hash, Uint8List bytes) async {
    drawingsSent.add(hash);
    await to.host.receiveImage(await from.id, hash, bytes);
  }

  @override
  Future<Uint8List> getImage(String hash) async {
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

    // And someone who has it gives it back.
    await ana.syncWith(_Link(from: ana, to: beto));
    expect(await beto.products, {'Leche entera': milk});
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
