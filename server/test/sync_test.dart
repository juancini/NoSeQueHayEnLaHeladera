import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:heladera_server/heladera_server.dart';
import 'package:heladera_server/testing.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

import 'pretend_phone.dart';

const _setupCode = 'a-long-setup-code';

String _uuid(int number) =>
    '00000000-0000-4000-8000-${'$number'.padLeft(12, '0')}';

Uint8List _drawing(String text) => utf8.encode('<svg>$text</svg>');

Matcher _refusal(int status, String reason) => throwsA(
      isA<ServerRefusal>()
          .having((refusal) => refusal.status, 'status', status)
          .having((refusal) => refusal.reason, 'reason', reason),
    );

/// Loses the answer after the server did its part.
class _LosesTheAnswer implements SyncPeer {
  _LosesTheAnswer(this._peer);
  final SyncPeer _peer;

  @override
  Future<Map<String, Object?>> exchange(Map<String, Object?> request) async {
    await _peer.exchange(request);
    throw const SocketException('lost');
  }

  @override
  Future<String> identify() => _peer.identify();
  @override
  Future<Map<String, Object?>> negotiate(Map<String, Object?> request) =>
      _peer.negotiate(request);
  @override
  Future<void> sendImage(String hash, Uint8List bytes) =>
      _peer.sendImage(hash, bytes);
  @override
  Future<Uint8List> getImage(String hash) => _peer.getImage(hash);
}

/// Makes two syncs take turns: 'ABBA…' says whose request is next.
class _Turns {
  _Turns(this._order);

  final String _order;
  int _next = 0;
  final _moved = StreamController<void>.broadcast(sync: true);

  Future<T> take<T>(String who, Future<T> Function() request) async {
    while (_order[_next] != who) {
      await _moved.stream.first;
    }
    final answer = await request();
    _next++;
    _moved.add(null);
    return answer;
  }
}

class _InTurns implements SyncPeer {
  _InTurns(this._who, this._turns, this._peer);

  final String _who;
  final _Turns _turns;
  final SyncPeer _peer;

  @override
  Future<String> identify() => _turns.take(_who, _peer.identify);
  @override
  Future<Map<String, Object?>> negotiate(Map<String, Object?> request) =>
      _turns.take(_who, () => _peer.negotiate(request));
  @override
  Future<Map<String, Object?>> exchange(Map<String, Object?> request) =>
      _turns.take(_who, () => _peer.exchange(request));
  @override
  Future<void> sendImage(String hash, Uint8List bytes) =>
      _peer.sendImage(hash, bytes);
  @override
  Future<Uint8List> getImage(String hash) => _peer.getImage(hash);
}

/// Every way of mixing [a] requests of Ana with [b] of Beto.
Iterable<String> _orders(int a, int b) sync* {
  if (a == 0 || b == 0) {
    yield 'A' * a + 'B' * b;
    return;
  }
  yield* _orders(a - 1, b).map((rest) => 'A$rest');
  yield* _orders(a, b - 1).map((rest) => 'B$rest');
}

void main() {
  late Directory directory;
  late Directory homesFolder;
  late Registry registry;
  late HomeStore homes;
  late News news;
  late HeladeraServer server;
  late Duration ahead;
  late List<String> log;
  late PretendPhone ana;
  late PretendPhone beto;

  DateTime now() => DateTime.now().add(ahead);

  HomeStore openHomes() => HomeStore(homesFolder, databaseFactoryFfi, now: now);
  HeladeraServer openServer() => HeladeraServer(
        registry,
        homes,
        news: news,
        setupCode: _setupCode,
        log: log.add,
        now: now,
      );

  final send = sendTo(() => server);

  Future<PretendPhone> phone(int home, int member, String name) async {
    final phone = await PretendPhone.inHome(
      _uuid(home),
      Directory('${directory.path}/$name'),
      databaseFactoryFfi,
      send,
      memberId: _uuid(member),
      name: name,
    );
    addTearDown(phone.database.database.close);
    return phone;
  }

  /// Sends [changes] without a phone that checks them first.
  Future<void> exchange(
    PretendPhone phone,
    List<Map<String, Object?>> changes,
  ) async {
    final request = {
      'since': 0,
      'cursor': 1,
      'changes': changes,
      'image_hashes': <String>[],
    };
    final manifest = await phone.peer.negotiate(request);
    await phone.peer
        .exchange({...request, 'snapshot_id': manifest['snapshot_id']});
  }

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('sync-');
    homesFolder = Directory('${directory.path}/homes');
    ahead = Duration.zero;
    log = [];
    registry = await Registry.open(
      databaseFactoryFfi,
      '${directory.path}/central.sqlite',
    );
    homes = openHomes();
    news = News(heartbeat: const Duration(milliseconds: 50));
    server = openServer();
    ana = await phone(1, 1, 'Ana');
    beto = await phone(1, 2, 'Beto');
    await ana.createHome(_setupCode);
    await beto.accept(await ana.invite());
  });
  tearDown(() async {
    await server.close();
    await homes.close();
    await registry.close();
    await directory.delete(recursive: true);
  });

  test('two phones that never meet end up the same', () async {
    await ana.save('milk', 'Leche',
        at: 10, boughtAt: 50, drawing: _drawing('L'));
    await beto.save('bread', 'Pan', at: 10, drawing: _drawing('P'));
    await ana.sync();
    await beto.sync();
    await ana.sync();
    for (final phone in [ana, beto]) {
      expect(await phone.products, {
        'Leche': (50, '<svg>L</svg>'),
        'Pan': (null, '<svg>P</svg>'),
      });
      expect(await phone.people, ['Ana', 'Beto']);
    }

    // Both change the same one without knowing of the other.
    await ana.save('milk', 'Leche entera', at: 30, boughtAt: 50);
    await beto.save('milk', 'Leche', at: 20, boughtAt: 90);
    await beto.save('bread', 'Pan', at: 20, deletedAt: 20);
    await beto.sync();
    await ana.sync();
    await beto.sync();
    for (final phone in [ana, beto]) {
      // The newest name and the newest purchase.
      expect(await phone.products, {'Leche entera': (90, '<svg>L</svg>')});
    }
  });

  test('a home never sees or changes another one', () async {
    final eva = await phone(2, 3, 'Eva');
    await eva.createHome(_setupCode);
    await ana.save('milk', 'Leche', at: 10, drawing: _drawing('L'));
    await eva.save('milk', 'Vino', at: 99);
    await ana.sync();
    await eva.sync();
    await ana.sync();
    expect(await ana.products, {'Leche': (null, '<svg>L</svg>')});
    expect(await eva.products, {'Vino': (null, null)});
    expect(await eva.people, ['Eva']);

    // Not even asking for it by name, or pretending to be from there.
    final hash = (await ana.drawings.availableHashes([
      for (final row in await ana.database.database.query('product'))
        row['image_src']! as String,
    ]))
        .single;
    await expectLater(eva.peer.getImage(hash), _refusal(404, 'not_found'));
    final intruder = await phone(1, 4, 'Intruso');
    await expectLater(intruder.sync(), _refusal(401, 'key'));
    Future<void> sendList(String householdId) => exchange(eva, [
          {
            'table': 'list',
            'row': {
              ...firstListOf(ana.homeId, sequence: 1),
              'household_id': householdId,
              'name': 'Mía',
              'updated_at': 99,
            }..remove('seq'),
          },
        ]);
    await expectLater(sendList(ana.homeId), _refusal(400, 'sync'));
    // It was only because of the home. Even with the same id, it is another list.
    await sendList(eva.homeId);
    await ana.sync();
    expect(
      (await ana.database.database.query('list')).map((row) => row['name']),
      ['Súper'],
    );
  });

  test('nothing of a private list reaches the server', () async {
    await ana.addPrivateList('secret-list', 'Regalos');
    await ana.save(
      'secret-product',
      'Bufanda',
      at: 10,
      listId: 'secret-list',
      drawing: _drawing('bufanda'),
    );
    await ana.save('milk', 'Leche', at: 10, drawing: _drawing('leche'));
    final traffic = <int>[];
    final listening = ServerSyncPeer(
      key: ana.key,
      send: (method, path, {required headers, required body}) {
        traffic
          ..addAll(utf8.encode(path))
          ..addAll(body);
        return send(method, path, headers: headers, body: body);
      },
    );
    await ana.sync(through: listening);
    await homes.close();

    final files = [
      for (final file in homesFolder.listSync(recursive: true))
        if (file is File) ...[file.path, latin1.decode(file.readAsBytesSync())],
    ].join();
    final sent = latin1.decode(traffic);
    // The shared one did arrive, by the same way.
    for (final place in [files, sent]) {
      expect(place, contains('Leche'));
      expect(place, contains('<svg>leche</svg>'));
      expect(place, contains(sha256.convert(_drawing('leche')).toString()));
      for (final secret in [
        'secret',
        'Regalos',
        'Bufanda',
        'bufanda',
        // Not even which drawing it is.
        sha256.convert(_drawing('bufanda')).toString(),
      ]) {
        expect(place, isNot(contains(secret)));
      }
    }
  });

  test('an answer that gets lost is fixed by syncing again', () async {
    await beto.save('bread', 'Pan', at: 10);
    await beto.sync();
    await ana.save('milk', 'Leche', at: 10);
    await expectLater(
      ana.sync(through: _LosesTheAnswer(ana.peer)),
      throwsA(isA<SocketException>()),
    );
    expect((await ana.products).keys, ['Leche']);
    await ana.sync();
    await beto.sync();
    expect((await ana.products).keys, ['Leche', 'Pan']);
    expect((await beto.products).keys, ['Leche', 'Pan']);
  });

  test('a server restored from a backup gets everything back', () async {
    await ana.save('milk', 'Leche', at: 10);
    await ana.sync();
    await beto.sync();
    // Backups leave out the name of the copy.
    await homes.close();
    final home = homesFolder.listSync().single as Directory;
    final backup = File('${home.path}/heladera.sqlite').readAsBytesSync();
    homes = openHomes();
    server = openServer();

    await ana.save('bread', 'Pan', at: 20);
    await ana.sync();
    await homes.close();
    home.listSync().forEach((file) => file.deleteSync(recursive: true));
    File('${home.path}/heladera.sqlite').writeAsBytesSync(backup);
    homes = openHomes();
    server = openServer();

    await ana.sync();
    await beto.sync();
    expect((await beto.products).keys, ['Leche', 'Pan']);
  });

  test('a copy of the whole disk also works, after renaming the copies',
      () async {
    await ana.save('milk', 'Leche', at: 10);
    await ana.sync();
    await beto.sync();
    await homes.close();
    // Like the ones the hosting makes, with everything.
    final disk = Directory('${directory.path}/disk');
    Future<void> copy(Directory from, Directory to) async {
      await to.create(recursive: true);
      await for (final entity in from.list()) {
        final target = '${to.path}/${entity.uri.pathSegments.lastWhere(
          (segment) => segment.isNotEmpty,
        )}';
        if (entity is File) await entity.copy(target);
        if (entity is Directory) await copy(entity, Directory(target));
      }
    }

    await copy(homesFolder, disk);
    homes = openHomes();
    server = openServer();
    await ana.save('bread', 'Pan', at: 20);
    await ana.sync();

    await homes.close();
    await homesFolder.delete(recursive: true);
    await copy(disk, homesFolder);
    expect(await HomeStore.renameCopies(homesFolder), 1);
    expect(await HomeStore.renameCopies(homesFolder), 0);
    homes = openHomes();
    server = openServer();
    await ana.sync();
    await beto.sync();
    expect((await beto.products).keys, ['Leche', 'Pan']);
  });

  test('even a server that lost a home gets it back', () async {
    await ana.save('milk', 'Leche', at: 10, drawing: _drawing('L'));
    await ana.sync();
    await homes.close();
    final home = homesFolder.listSync().single as Directory;
    for (final file in home.listSync()) {
      if (!file.path.endsWith('copy-id')) file.deleteSync(recursive: true);
    }
    homes = openHomes();
    server = openServer();
    await ana.sync();
    await beto.sync();
    expect(await beto.products, {'Leche': (null, '<svg>L</svg>')});
  });

  test('a home that was left half made works the next time', () async {
    await ana.sync();
    await homes.close();
    final home = homesFolder.listSync().single as Directory;
    home.listSync().forEach((file) => file.deleteSync(recursive: true));
    final empty = await HouseholdDatabase.open(
      databaseFactoryFfi,
      '${home.path}/heladera.sqlite',
    );
    await empty.close();
    homes = openHomes();
    server = openServer();

    await ana.save('milk', 'Leche', at: 10);
    await ana.sync();
    await beto.sync();
    expect((await beto.products).keys, ['Leche']);
  });

  test('both phones can sync at the same time', () async {
    for (var i = 0; i < 5; i++) {
      await ana.save('a$i', 'Ana $i', at: i, drawing: _drawing('a$i'));
      await beto.save('b$i', 'Beto $i', at: i, drawing: _drawing('b$i'));
      await Future.wait([ana.sync(), beto.sync()]);
    }
    await ana.sync();
    await beto.sync();
    await ana.sync();
    expect(await ana.products, hasLength(10));
    expect(await beto.products, await ana.products);
  });

  test('two people adding at once lose nothing, in any order', () async {
    final orders = _orders(3, 3).toList();
    expect(orders, hasLength(20));
    for (final (i, order) in orders.indexed) {
      // A new product each, and both change the same one.
      await ana.save('a$i', 'Ana $order', at: i);
      await beto.save('b$i', 'Beto $order', at: i);
      await ana.save('both', 'Leche $order', at: 100 + i, boughtAt: i);
      await beto.save('both', 'Leche', at: 50 + i, boughtAt: 1000 + i);
      final turns = _Turns(order);
      await Future.wait([
        ana.sync(through: _InTurns('A', turns, ana.peer)),
        beto.sync(through: _InTurns('B', turns, beto.peer)),
      ]);
      // Whoever finished first may need one more to see the other's.
      await ana.sync();
      await beto.sync();
      await ana.sync();
      final products = await ana.products;
      expect(products, hasLength(2 * (i + 1) + 1), reason: order);
      expect(products['Leche $order'], (1000 + i, null), reason: order);
      expect(await beto.products, products, reason: order);
    }
  });

  test('homes close when nobody uses them, and open again', () async {
    await ana.save('milk', 'Leche', at: 10);
    await ana.sync();
    ahead = const Duration(minutes: 9);
    await homes.closeIdle();
    expect(homes.openCount, 1);
    ahead = const Duration(minutes: 11);
    // Someone arrives while it is closing.
    final closing = homes.closeIdle();
    final answers = await Future.wait([
      for (var i = 0; i < 3; i++)
        homes.use(
          _uuid(1),
          (home) async => (await home.negotiate('x', {
            'since': 0,
            'changes': <Object?>[],
            'image_hashes': <Object?>[],
          }))['cursor'],
        ),
    ]);
    await closing;
    expect(answers.toSet(), hasLength(1));

    ahead = const Duration(minutes: 30);
    await homes.closeIdle();
    expect(homes.openCount, 0);
    ahead = Duration.zero;
    await beto.sync();
    expect((await beto.products).keys, ['Leche']);
  });

  test('a home in use is not closed', () async {
    await homes.use(_uuid(1), (home) async {
      ahead = const Duration(hours: 1);
      await homes.closeIdle();
      expect(homes.openCount, 1);
    });
  });

  test('the others know at once that something changed, and nothing else',
      () async {
    final eva = await phone(2, 3, 'Eva');
    await eva.createHome(_setupCode);
    // The first time, each one brings their own name.
    for (final phone in [ana, beto, eva]) {
      await phone.sync();
    }
    final heard = {'ana': 0, 'beto': 0, 'eva': 0};
    final raw = <int>[];
    for (final (name, phone) in [('ana', ana), ('beto', beto), ('eva', eva)]) {
      final listening = phone.peer.news((path, {required headers}) async {
        final answer = await openTo(() => server)(path, headers: headers);
        return (
          status: answer.status,
          body: answer.body.map((chunk) {
            raw.addAll(chunk);
            return chunk;
          }),
        );
      }).listen((changed) {
        if (changed) heard[name] = heard[name]! + 1;
      });
      addTearDown(listening.cancel);
    }
    await pumpEventQueue();
    expect(news.listenerCount, 3);

    await ana.save('milk', 'Leche', at: 10);
    await ana.sync();
    await pumpEventQueue();
    expect(heard, {'ana': 0, 'beto': 1, 'eva': 0});
    expect(String.fromCharCodes(raw), matches(r'^[.!]+$'));

    // Finding out what it was is not news for anyone.
    await beto.sync();
    await ana.sync();
    await pumpEventQueue();
    expect(heard, {'ana': 0, 'beto': 1, 'eva': 0});
  });

  test('two copies of the same phone hear each other and end up the same',
      () async {
    await ana.save('milk', 'Leche', at: 1, drawing: utf8.encode('<svg/>'));
    await ana.sync();
    await beto.sync();
    await ana.sync();
    final copy = await ana.copyTo(
      Directory('${directory.path}/copy'),
      databaseFactoryFfi,
    );
    addTearDown(copy.database.database.close);
    expect(copy.key, ana.key);

    final heard = {ana: 0, copy: 0, beto: 0};
    for (final phone in [ana, copy, beto]) {
      final listening = phone.peer.news(openTo(() => server)).listen((changed) {
        if (changed) heard[phone] = heard[phone]! + 1;
      });
      addTearDown(listening.cancel);
    }
    await pumpEventQueue();
    expect(news.listenerCount, 3);

    // Each one does something before knowing about the other.
    await ana.save('bread', 'Pan', at: 10);
    await copy.save('salt', 'Sal', at: 11);
    await copy.save('milk', 'Leche entera', at: 12);
    await ana.sync();
    await pumpEventQueue();
    expect(heard[copy], 1);
    expect(heard[beto], 1);
    await copy.sync();
    await pumpEventQueue();
    final afterBoth = heard[ana]!;
    expect(afterBoth, 2);
    await ana.sync();
    await beto.sync();
    await pumpEventQueue();
    // Asking without bringing anything is not news, so it doesn't go on for ever.
    expect(heard[ana], afterBoth);

    final expected = {
      'Leche entera': (null, '<svg/>'),
      'Pan': (null, null),
      'Sal': (null, null),
    };
    for (final phone in [ana, copy, beto]) {
      expect(await phone.products, expected);
      expect(await phone.people, ['Ana', 'Beto']);
    }
  });

  test('a phone knows whether its home has an owner', () async {
    expect(ana.peer.hasOwner, isNull);
    await ana.sync();
    expect(ana.peer.hasOwner, isFalse);
  });

  test('only phones that are in can listen, with a few requests each',
      () async {
    final open = openTo(() => server);
    final intruder = await phone(1, 4, 'Intruso');
    await expectLater(
      intruder.peer.news(open).first,
      _refusal(401, 'key'),
    );
    final ended = <int>[];
    final listening = <StreamSubscription<bool>>[];
    for (var i = 0; i < 4; i++) {
      listening.add(
        ana.peer.news(open).listen(null, onDone: () => ended.add(i)),
      );
      await pumpEventQueue();
    }
    // The oldest one leaves its place.
    expect(ended, [0]);
    expect(news.listenerCount, 3);

    for (final subscription in listening) {
      await subscription.cancel();
    }
    expect(news.listenerCount, 0);
  });

  test('says that it is still there, and ends when the server stops', () async {
    final heard = <bool>[];
    var ended = false;
    ana.peer
        .news(openTo(() => server))
        .listen(heard.add, onDone: () => ended = true);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(heard.length, greaterThan(2));
    expect(heard, everyElement(isFalse));
    await server.close();
    await pumpEventQueue();
    expect(ended, isTrue);
  });

  test('giving up while connecting leaves nothing open', () async {
    final arrived = Completer<void>();
    final listening = ana.peer.news((path, {required headers}) async {
      await arrived.future;
      return openTo(() => server)(path, headers: headers);
    }).listen(null);
    await pumpEventQueue();
    await listening.cancel();
    arrived.complete();
    await pumpEventQueue();
    expect(news.listenerCount, 0);
  });

  test('a phone with the wrong time is told so', () async {
    for (final (minutes, accepted) in [(4, true), (6, false), (-6, false)]) {
      ahead = Duration(minutes: minutes);
      await expectLater(
        ana.sync(),
        accepted ? completes : _refusal(400, 'clock'),
        reason: '$minutes minutes',
      );
    }
  });

  test('an app that speaks another version is told to update', () async {
    final old = ServerSyncPeer(
      key: ana.key,
      send: (method, path, {required headers, required body}) => send(
        method,
        path,
        headers: {...headers, 'x-protocol': '3'},
        body: body,
      ),
    );
    await expectLater(ana.sync(through: old), _refusal(426, 'protocol'));
  });

  test('a removed phone stops syncing, the others do not', () async {
    await registry
        .removePhone(ConnectedPhone(homeId: _uuid(1), memberId: _uuid(2)));
    await expectLater(beto.sync(), _refusal(401, 'key'));
    await ana.sync();
  });

  test('a drawing deleted while fetching it only means trying again', () async {
    await ana.save('milk', 'Leche', at: 10, drawing: _drawing('L'));
    await ana.sync();
    final slow = ServerSyncPeer(
      key: beto.key,
      send: (method, path, {required headers, required body}) async {
        if (method == 'GET' && path.startsWith('/sync/images/')) {
          await ana.save('milk', 'Leche', at: 20, deletedAt: 20);
          await ana.sync();
        }
        return send(method, path, headers: headers, body: body);
      },
    );
    await expectLater(
      beto.sync(through: slow),
      throwsA(
        isA<ServerRefusal>()
            .having((refusal) => refusal.reason, 'reason', 'try_again')
            .having((refusal) => refusal.isTemporary, 'isTemporary', isTrue),
      ),
    );
    await beto.sync();
    expect(await beto.products, isEmpty);
  });

  test('a full home can change and delete, but not add', () async {
    await ana.sync();
    Map<String, Object?> product(String id, {int? deletedAt}) => {
          'table': 'product',
          'row': {
            'id': id,
            'list_id': firstListIdOf(ana.homeId),
            'name': 'P',
            'lasts_days': 1,
            'updated_at': deletedAt ?? 1,
            'deleted_at': deletedAt,
            'last_writer_member_id': '',
          },
        };
    for (var start = 0; start < Home.maxProducts; start += 1000) {
      await exchange(ana, [
        for (var i = start; i < start + 1000; i++) product('p$i'),
      ]);
    }
    await expectLater(
      exchange(ana, [product('extra')]),
      _refusal(403, 'too_many_products'),
    );
    await exchange(ana, [product('p1')]);
    await exchange(ana, [product('p2', deletedAt: 2), product('extra')]);
    await expectLater(
      exchange(ana, [product('more')]),
      _refusal(403, 'too_many_products'),
    );
  });

  test('drawings have a limit of space, and deleting makes room', () async {
    await ana.save('milk', 'Leche', at: 10, drawing: _drawing('L'));
    await ana.sync();
    final home = homesFolder.listSync().single as Directory;
    final big = File('${home.path}/drawings/big')..createSync(recursive: true);
    big.openSync(mode: FileMode.write)
      ..truncateSync(Home.maxBytes)
      ..closeSync();
    await homes.close();
    homes = openHomes();
    server = openServer();

    await ana.save('bread', 'Pan', at: 10, drawing: _drawing('P'));
    await expectLater(ana.sync(), _refusal(403, 'no_space'));
    big.deleteSync();
    await ana.sync();
    await beto.sync();
    expect((await beto.products)['Pan'], (null, '<svg>P</svg>'));
  });

  test('the log says what was asked, not what was in it', () async {
    await ana.save('milk', 'Leche', at: 10, drawing: _drawing('L'));
    await ana.sync();
    await expectLater(
      ana.peer.negotiate({'changes': 'Leche'}),
      _refusal(400, 'sync'),
    );
    expect(log, contains('POST /sync 200'));
    expect(log, contains('POST /sync/images 200'));
    final text = log.join('\n');
    for (final secret in [
      'Leche',
      'Ana',
      _uuid(1),
      ana.key,
      sha256.convert(_drawing('L')).toString(),
    ]) {
      expect(text, isNot(contains(secret)));
    }
  });
}
