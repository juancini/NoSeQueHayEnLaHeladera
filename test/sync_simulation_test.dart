import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/core/database/app_database.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/repositories/sqlite_grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/data/repositories/sqlite_household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_data_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// People using the app at random for a while, with connections that drop.
///
/// In the end everyone has to see the same, with nothing missing, whether they
/// sync with each other, only through one device that answers and never asks,
/// like the server, or both ways at once.
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  // To look for something rare, put a bigger number.
  const weeks = 4;
  for (var seed = 0; seed < weeks; seed++) {
    for (final (way, server, wifi) in [
      ('through a server', true, false),
      ('between phones', false, true),
      ('both ways', true, true),
    ]) {
      test(
        '$way, everyone ends up with the same, week $seed',
        () => _week(seed, server: server, wifi: wifi),
        // A slow computer is not a failure.
        timeout: const Timeout(Duration(minutes: 3)),
      );
    }
  }
}

Future<void> _week(
  int seed, {
  required bool server,
  required bool wifi,
}) async {
  final random = Random(seed);
  final root = await Directory.systemTemp.createTemp('simulation-');
  addTearDown(() => root.delete(recursive: true));
  final hub = await _Phone.open(root, 'hub');
  final people = [
    for (final name in ['Ana', 'Beto', 'Caro']) await _Phone.open(root, name),
  ];
  await hub.households.createHousehold('Casa', 'Hub');
  final invite = await hub.households.inviteQrPayload();
  for (final person in people) {
    await person.households.joinFromQr(invite, 'x');
  }

  final added = <String>{};
  final deleted = <String>{};
  final away = <_Phone>{};
  Future<void> sync(_Phone person, {double drops = 0}) async {
    final others = [
      if (server) hub,
      if (wifi)
        for (final other in people)
          if (other != person && !away.contains(other)) other,
    ]..shuffle(random);
    for (final other in others) {
      try {
        // Small parts, so that most syncs take a few.
        await SyncClient(person.store, person.drawings, partRows: 5).syncWith(
          _Connection(person, other, random, drops),
          isCurrent: () => true,
        );
      } on SocketException {
        // It will sync some other time.
      } on SyncInterruptedException {
        // The same.
      }
    }
  }

  for (var step = 0; step < 60; step++) {
    final person = people[random.nextInt(people.length)];
    if (away.contains(person)) {
      if (random.nextInt(3) > 0) continue;
      await person.households.joinFromQr(invite, 'x');
      away.remove(person);
    }
    final products = await person.products;
    final some = products.isEmpty
        ? null
        : products.keys.elementAt(random.nextInt(products.length));
    switch (random.nextInt(10)) {
      case 0 || 1 || 2:
        // Few drawings, so that many products share them.
        final drawing = utf8.encode('<svg>${random.nextInt(5)}</svg>');
        added.add(
          (await person.groceries.addProduct(
            person.list,
            'Producto $step',
            5,
            stickerSvg: random.nextBool() ? drawing : null,
          ))
              .id,
        );
      case 3 when some != null:
        await person.groceries.updateProduct(some, name: 'Cambiado $step');
      case 4 when some != null:
        await person.groceries.markBought(some);
      case 5 when some != null:
        await person.groceries.deleteProduct(some);
        deleted.add(some);
      case 6 when away.isEmpty:
        // What wasn't synced leaves with them.
        await sync(person);
        await sync(person);
        await person.households.createHousehold('Otra', 'x');
        away.add(person);
      default:
        await Future.wait([
          for (final other in people)
            if (!away.contains(other)) sync(other, drops: 0.08),
        ]);
    }
  }
  for (final person in away) {
    await person.households.joinFromQr(invite, 'x');
  }
  for (var i = 0; i < 3; i++) {
    for (final person in people) {
      await sync(person);
    }
  }

  final seen = await people.first.products;
  // A deleted one may be back, if someone changed it later.
  expect(seen.keys, containsAll(added.difference(deleted)));
  for (final other in people.skip(1)) {
    expect(await other.products, seen);
  }
}

class _Phone {
  _Phone(this.database, Directory directory)
      : drawings =
            DrawingImageStorage(documentsDirectory: () async => directory);

  static Future<_Phone> open(Directory root, String name) async {
    final directory = await Directory('${root.path}/$name').create();
    final database =
        await AppDatabase.open(databasePath: '${directory.path}/db');
    addTearDown(database.close);
    // Waiting for the disk on every change took most of the time, and this
    // doesn't have to survive a power cut.
    await database.database.execute('PRAGMA synchronous = OFF');
    return _Phone(database, directory);
  }

  final AppDatabase database;
  final DrawingImageStorage drawings;
  late final households = SqliteHouseholdRepository(database);
  late final groceries =
      SqliteGroceryRepository(database, imageStorage: drawings);
  late final store = SyncDataStore(database, imageStorage: drawings);
  late final host = SyncHost(store, drawings);

  /// The first list of the household, where everything happens.
  late String list;

  /// What each product says, and whether its drawing can be shown.
  Future<Map<String, Object?>> get products async {
    list = firstListIdOf((await households.current())!.id);
    return {
      for (final product in await groceries.watchProducts(list).first)
        product.id: (
          product.name,
          product.lastBoughtAt,
          product.imageSrc,
          product.imageSrc == null ||
              await drawings.read(product.imageSrc) != null,
        ),
    };
  }
}

/// Takes a while, and sometimes drops before or after the other end answers.
class _Connection implements SyncPeer {
  _Connection(this._from, this._to, this._random, this._drops);

  final _Phone _from;
  final _Phone _to;
  final Random _random;
  final double _drops;

  Future<T> _travel<T>(Future<T> Function(String memberId) request) async {
    for (var i = _random.nextInt(4); i > 0; i--) {
      await Future<void>.delayed(Duration.zero);
    }
    if (_random.nextDouble() < _drops) throw const SocketException('before');
    final answer =
        await request((await _from.database.readLocalState('member_id'))!);
    if (_random.nextDouble() < _drops) throw const SocketException('after');
    return answer;
  }

  Map<String, Object?> _copy(Map<String, Object?> data) =>
      jsonDecode(jsonEncode(data)) as Map<String, Object?>;

  @override
  Future<String> identify() =>
      _travel((_) async => (await _to.database.readLocalState('member_id'))!);

  @override
  Future<Map<String, Object?>> negotiate(Map<String, Object?> request) =>
      _travel(
          (id) async => _copy(await _to.host.negotiate(id, _copy(request))));

  @override
  Future<Map<String, Object?>> exchange(Map<String, Object?> request) =>
      _travel((id) async => _copy(await _to.host.exchange(id, _copy(request))));

  @override
  Future<void> sendImage(String hash, Uint8List bytes) =>
      _travel((id) => _to.host.receiveImage(id, hash, bytes));

  @override
  Future<Uint8List> getImage(String hash) =>
      _travel((id) async => (await _to.host.imageFor(id, hash))!);
}
