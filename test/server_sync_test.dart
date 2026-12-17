import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_server/heladera_server.dart';
import 'package:heladera_server/testing.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/core/database/app_database.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/repositories/sqlite_grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/data/repositories/sqlite_household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/data/sqlite_list_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/lists/domain/entities/shopping_list.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/server_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _setupCode = 'a-long-setup-code';

/// Long enough for nothing to happen by itself unless a test asks for it.
const _never = Duration(hours: 1);

/// The app of one person, down to what it would send.
class _Phone {
  _Phone(this.database, Directory directory, this._server)
      : drawings =
            DrawingImageStorage(documentsDirectory: () async => directory);

  final AppDatabase database;
  final DrawingImageStorage drawings;
  final ServerSend _server;
  late final households =
      SqliteHouseholdRepository(database, imageStorage: drawings);
  late final lists = SqliteListRepository(database, imageStorage: drawings);
  late final groceries =
      SqliteGroceryRepository(database, imageStorage: drawings);

  /// Without a connection when false.
  bool online = true;

  /// Answers instead of the server.
  ({int status, String reason})? refusal;
  Future<void> Function(String path)? beforeAsking;
  final List<String> asked = [];
  final List<int> traffic = [];

  Future<({int status, Uint8List body})> send(
    String method,
    String path, {
    required Map<String, String> headers,
    required List<int> body,
  }) async {
    await beforeAsking?.call(path);
    asked.add('$method $path');
    if (!online) throw const SocketException('offline');
    if (refusal case final refusal?) {
      return (
        status: refusal.status,
        body: utf8.encode(jsonEncode({'error': refusal.reason})),
      );
    }
    traffic
      ..addAll(utf8.encode(path))
      ..addAll(body);
    return _server(method, path, headers: headers, body: body);
  }

  ServerSync? _sync;
  ServerSync get sync => _sync ??= open();

  /// Opens the app, or opens it again.
  ServerSync open([
    ServerSyncTimes times = const ServerSyncTimes(
      afterChange: _never,
      whileOpen: _never,
      firstRetry: _never,
      longestRetry: _never,
    ),
    ServerOpen? listen,
  ]) {
    final sync = ServerSync(
      database,
      drawings: drawings,
      send: send,
      open: listen,
      times: times,
    );
    addTearDown(sync.dispose);
    return _sync = sync;
  }

  Future<void> add(String name, {String? drawing, ShoppingList? to}) async {
    final list = to?.id ?? firstListIdOf((await households.current())!.id);
    await groceries.addProduct(
      list,
      name,
      5,
      stickerSvg: drawing == null ? null : utf8.encode('<svg>$drawing</svg>'),
    );
  }

  Future<List<String>> get products async => [
        for (final product in await groceries.watchHouseholdProducts().first)
          product.name,
      ];

  Future<Map<String, Object?>> get savedAboutServer async => {
        for (final row in await database.database
            .query('local_state', where: "key LIKE 'server_%'"))
          if (row['key'] != 'server_synced_at')
            row['key']! as String: row['value'],
      };
}

/// Waits for something that happens by itself.
Future<void> _until(FutureOr<bool> Function() condition) async {
  final watch = Stopwatch()..start();
  while (!await condition()) {
    if (watch.elapsed > const Duration(seconds: 10)) fail('It never happened');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Registry registry;
  late HomeStore homes;
  late HeladeraServer server;
  late News news;
  late _Phone ana;
  late _Phone beto;

  void setForeground({required bool foreground}) {
    const away = [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ];
    final states = foreground
        ? [...away.reversed.skip(1), AppLifecycleState.resumed]
        : away;
    states.forEach(binding.handleAppLifecycleStateChanged);
  }

  Future<_Phone> phone(String name) async {
    final directory = await Directory('${root.path}/$name').create();
    final database =
        await AppDatabase.open(databasePath: '${directory.path}/db');
    addTearDown(database.close);
    return _Phone(database, directory, sendTo(() => server));
  }

  HeladeraServer newServer() => HeladeraServer(
        registry,
        homes,
        news: news,
        setupCode: _setupCode,
        log: (_) {},
      );

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('server-sync-');
    registry =
        await Registry.open(databaseFactoryFfi, '${root.path}/central.sqlite');
    homes = HomeStore(Directory('${root.path}/homes'), databaseFactoryFfi);
    news = News();
    server = newServer();
    ana = await phone('ana');
    beto = await phone('beto');
    await ana.households.createHousehold('Casa', 'Ana');
    await beto.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Beto');
  });
  tearDown(() async {
    await server.close();
    await homes.close();
    await registry.close();
    await root.delete(recursive: true);
  });

  Future<void> connectBoth() async {
    await ana.sync.createHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    expect(ana.sync.state.phase, ServerPhase.synced);
    expect(beto.sync.state.phase, ServerPhase.synced);
  }

  test('two apps that never meet share a list through the server', () async {
    await ana.add('Leche', drawing: 'leche');
    await beto.add('Pan');
    await connectBoth();
    await ana.sync.sync();
    expect(await ana.products, ['Leche', 'Pan']);
    expect(await beto.products, ['Leche', 'Pan']);
    expect(ana.sync.state.lastSyncedAt, isNotNull);

    // The next time it opens, it is still in.
    await beto.add('Sal');
    await beto.open().refresh();
    await ana.sync.sync();
    expect(await ana.products, ['Leche', 'Pan', 'Sal']);
  });

  test('remembers when it last worked, apart from the wifi sync', () async {
    await ana.sync.createHome(_setupCode);
    // This is what the wifi one shows, and it never worked.
    expect(await ana.database.readLocalState('last_sync_at'), isNull);

    ana.online = false;
    await ana.open().refresh();
    expect(ana.sync.state.phase, ServerPhase.retrying);
    final last = ana.sync.state.lastSyncedAt!;
    expect(
        DateTime.now().difference(last), lessThan(const Duration(minutes: 1)));

    // Another household has never synced.
    await ana.households.createHousehold('Otra', 'Ana');
    await ana.sync.refresh();
    expect(await ana.savedAboutServer, isEmpty);
    await ana.sync.join('a-code-to-use-later');
    expect(ana.sync.state.phase, ServerPhase.retrying);
    expect(ana.sync.state.lastSyncedAt, isNull);
  });

  test('the drawings of people go through the server too', () async {
    await connectBoth();
    final face = utf8.encode('<svg>Ana</svg>');
    await ana.households.updateMyDrawing(face);
    await ana.sync.sync();
    await beto.sync.sync();
    final members = await beto.households.watchMembers().first;
    expect(members.map((member) => member.name), ['Beto', 'Ana']);
    expect(await beto.drawings.read(members.last.imageSrc), face);
  });

  test('a household that is not on the server asks it nothing', () async {
    await ana.sync.refresh();
    await ana.sync.sync();
    expect(ana.asked, isEmpty);
    expect(ana.sync.state.phase, ServerPhase.disconnected);
    expect(await ana.sync.createInvite(), isNull);
    expect(await ana.savedAboutServer, isEmpty);
  });

  test('a wrong setup code can be typed again', () async {
    await expectLater(
      ana.sync.createHome('wrong'),
      throwsA(
        isA<ServerRefusal>()
            .having((refusal) => refusal.reason, 'reason', 'setup_code'),
      ),
    );
    expect(ana.sync.state.phase, ServerPhase.disconnected);
    expect(await ana.sync.createInvite(), isNull);
    await ana.sync.createHome(_setupCode);
    expect(ana.sync.state.phase, ServerPhase.synced);
  });

  test('joining without a connection works when it comes back', () async {
    await ana.sync.createHome(_setupCode);
    await ana.add('Leche');
    await ana.sync.sync();
    final code = (await ana.sync.createInvite())!;

    beto.online = false;
    await beto.sync.join(code);
    expect(beto.sync.state.phase, ServerPhase.retrying);
    expect(await beto.sync.createInvite(), isNull);
    // Even closing the app in between.
    beto.online = true;
    await beto.open().refresh();
    expect(beto.sync.state.phase, ServerPhase.synced);
    expect(await beto.products, ['Leche']);
  });

  test('getting in works even if the answer gets lost', () async {
    final real = sendTo(() => server);
    var losses = 0;
    Future<({int status, Uint8List body})> unreliable(
      String method,
      String path, {
      required Map<String, String> headers,
      required List<int> body,
    }) async {
      final answer = await real(method, path, headers: headers, body: body);
      if (!path.startsWith('/sync') && losses++ < 1) {
        throw const SocketException('lost');
      }
      return answer;
    }

    final sync = ServerSync(
      ana.database,
      drawings: ana.drawings,
      send: unreliable,
    );
    addTearDown(sync.dispose);
    await expectLater(
      sync.createHome(_setupCode),
      throwsA(isA<SocketException>()),
    );
    await sync.createHome(_setupCode);
    expect(sync.state.phase, ServerPhase.synced);
  });

  test('a code that no longer works is not tried for ever', () async {
    await ana.sync.createHome(_setupCode);
    final code = (await ana.sync.createInvite())!;
    await beto.sync.join(code);
    final caro = await phone('caro');
    await caro.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Caro');
    await caro.sync.join(code);
    expect(caro.sync.state.phase, ServerPhase.disconnected);
    expect(caro.sync.state.reason, 'invite_used');
    expect(await caro.savedAboutServer, isEmpty);

    // Another one does.
    await caro.sync.join((await ana.sync.createInvite())!);
    expect(caro.sync.state.phase, ServerPhase.synced);
  });

  test('what the app does when the server says no', () async {
    await connectBoth();
    await ana.add('Leche');
    for (final (status, reason, phase) in [
      (400, 'clock', ServerPhase.refused),
      (426, 'protocol', ServerPhase.refused),
      (403, 'too_many_products', ServerPhase.refused),
      (403, 'no_space', ServerPhase.refused),
      (503, 'try_again', ServerPhase.retrying),
      (500, 'internal', ServerPhase.retrying),
      (429, 'too_many_attempts', ServerPhase.retrying),
    ]) {
      ana.refusal = (status: status, reason: reason);
      await ana.sync.sync();
      expect(ana.sync.state.phase, phase, reason: reason);
      expect(ana.sync.state.reason, reason);
      // And it goes on when the server stops saying so.
      ana.refusal = null;
      await ana.sync.sync();
      expect(ana.sync.state.phase, ServerPhase.synced, reason: reason);
    }
    ana.online = false;
    await ana.sync.sync();
    expect(ana.sync.state.phase, ServerPhase.retrying);
    expect(ana.sync.state.lastSyncedAt, isNotNull);
  });

  test('a phone that was removed keeps its list and can come back', () async {
    await connectBoth();
    await ana.add('Leche');
    await ana.sync.sync();
    await beto.sync.sync();
    await registry.removePhone(
      ConnectedPhone(
        homeId: (await beto.households.current())!.id,
        memberId: (await beto.database.readLocalState('member_id'))!,
      ),
    );

    await beto.sync.sync();
    expect(beto.sync.state.phase, ServerPhase.disconnected);
    expect(beto.sync.state.reason, 'key');
    expect(await beto.products, ['Leche']);
    final before = beto.asked.length;
    await beto.sync.sync();
    expect(beto.asked, hasLength(before));
    expect(beto.sync.state.reason, 'key');

    await beto.add('Pan');
    await beto.sync.join((await ana.sync.createInvite())!);
    expect(beto.sync.state.phase, ServerPhase.synced);
    await ana.sync.sync();
    expect(await ana.products, ['Leche', 'Pan']);
  });

  test('changes go by themselves, and several go together', () async {
    await connectBoth();
    // Longer than it takes to write them, even on a busy computer.
    ana.open(
      const ServerSyncTimes(
        afterChange: Duration(seconds: 1),
        whileOpen: _never,
        firstRetry: _never,
      ),
    );
    await ana.sync.refresh();
    ana.asked.clear();
    await ana.add('Leche');
    await ana.add('Pan');
    expect(ana.asked, isEmpty);
    await _until(() => ana.asked.contains('POST /sync'));
    await ana.sync.sync();
    await beto.sync.sync();
    expect(await beto.products, ['Leche', 'Pan']);
  });

  test('asks once in a while, except in the background', () async {
    await connectBoth();
    const soon = Duration(milliseconds: 30);
    beto.open(const ServerSyncTimes(afterChange: _never, whileOpen: soon));
    await beto.sync.refresh();
    await ana.add('Sal');
    await ana.sync.sync();
    await _until(() async => (await beto.products).contains('Sal'));

    setForeground(foreground: false);
    // The one that was halfway ends.
    await beto.sync.sync();
    final resting = beto.asked.length;
    await Future<void>.delayed(soon * 10);
    expect(beto.asked, hasLength(resting));
    setForeground(foreground: true);
    await _until(() => beto.asked.length > resting);
  });

  group('news', () {
    /// Only news can make anything happen here.
    const onlyNews = ServerSyncTimes(
      afterChange: Duration(milliseconds: 10),
      whileOpen: _never,
      firstRetry: Duration(milliseconds: 50),
    );

    test('what one does, the others see at once', () async {
      await connectBoth();
      for (final phone in [ana, beto]) {
        await phone.open(onlyNews, openTo(() => server)).refresh();
      }
      await _until(() => news.listenerCount == 2);
      await ana.add('Leche', drawing: 'leche');
      await _until(() async => (await beto.products).contains('Leche'));
      await beto.add('Pan');
      await _until(() async => (await ana.products).contains('Pan'));

      // And then they leave each other alone.
      await Future<void>.delayed(const Duration(milliseconds: 200));
      final asked = (ana.asked.length, beto.asked.length);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect((ana.asked.length, beto.asked.length), asked);
    });

    test('what happened while connecting is not missed', () async {
      await connectBoth();
      final open = openTo(() => server);
      beto.open(onlyNews, (path, {required headers}) async {
        // Beto has just synced, and can't hear yet.
        await ana.add('Leche');
        await ana.sync.sync();
        return open(path, headers: headers);
      });
      await beto.sync.refresh();
      await _until(() async => (await beto.products).contains('Leche'));
    });

    test('listens again when the server comes back', () async {
      await connectBoth();
      await beto.open(onlyNews, openTo(() => server)).refresh();
      await _until(() => news.listenerCount == 1);
      await server.close();
      news = News();
      server = newServer();
      await _until(() => news.listenerCount == 1);
      await ana.add('Leche');
      await ana.sync.sync();
      await _until(() async => (await beto.products).contains('Leche'));
    });

    test('notices a connection that died without saying so', () async {
      await connectBoth();
      var opened = 0;
      beto.open(
        const ServerSyncTimes(
          afterChange: _never,
          whileOpen: _never,
          firstRetry: Duration(milliseconds: 20),
          silence: Duration(milliseconds: 100),
        ),
        (path, {required headers}) async {
          opened++;
          return (status: 200, body: StreamController<List<int>>().stream);
        },
      );
      await beto.sync.refresh();
      await _until(() => opened >= 2);
    });

    test('does not listen in the background or once it is out', () async {
      await connectBoth();
      await beto.open(onlyNews, openTo(() => server)).refresh();
      await _until(() => news.listenerCount == 1);
      setForeground(foreground: false);
      await _until(() => news.listenerCount == 0);
      setForeground(foreground: true);
      await _until(() => news.listenerCount == 1);

      await beto.households.createHousehold('Otra', 'Beto');
      await beto.sync.refresh();
      await _until(() => news.listenerCount == 0);
    });

    test('without news, it still asks once in a while', () async {
      await connectBoth();
      var tries = 0;
      beto.open(
        const ServerSyncTimes(
          afterChange: _never,
          whileOpen: Duration(milliseconds: 30),
          firstRetry: _never,
          longestRetry: _never,
        ),
        (path, {required headers}) async {
          tries++;
          throw const SocketException('x');
        },
      );
      await beto.sync.refresh();
      await ana.add('Leche');
      await ana.sync.sync();
      await _until(() async => (await beto.products).contains('Leche'));
      expect(tries, 1);
      expect(beto.sync.state.phase, ServerPhase.synced);
    });
  });

  test('joining again when it is already in changes nothing', () async {
    await connectBoth();
    final before = await beto.savedAboutServer;
    final code = (await ana.sync.createInvite())!;
    await beto.sync.join(code);
    expect(beto.sync.state.phase, ServerPhase.synced);
    expect(await beto.savedAboutServer, before);
    // The code is still good for someone else.
    final caro = await phone('caro');
    await caro.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Caro');
    await caro.sync.join(code);
    expect(caro.sync.state.phase, ServerPhase.synced);
  });

  test('tries again by itself, waiting longer each time', () async {
    await connectBoth();
    beto.online = false;
    beto.open(
      const ServerSyncTimes(
        afterChange: _never,
        whileOpen: _never,
        firstRetry: Duration(milliseconds: 40),
        longestRetry: Duration(milliseconds: 160),
      ),
    );
    final times = <DateTime>[];
    beto.beforeAsking = (_) async => times.add(DateTime.now());
    await beto.sync.refresh();
    await _until(() => times.length >= 5);
    final waits = [
      for (var i = 1; i < 5; i++) times[i].difference(times[i - 1]),
    ];
    for (final (i, least) in [40, 80, 160, 160].indexed) {
      expect(waits[i].inMilliseconds, greaterThanOrEqualTo(least - 2));
    }
    beto.online = true;
    await _until(() => beto.sync.state.phase == ServerPhase.synced);
  });

  test('when only updating helps, it does not insist', () async {
    await connectBoth();
    beto
      ..refusal = (status: 426, reason: 'protocol')
      ..open(
        const ServerSyncTimes(
          afterChange: _never,
          whileOpen: Duration(milliseconds: 10),
          firstRetry: Duration(milliseconds: 10),
          longestRetry: Duration(milliseconds: 10),
        ),
      );
    await beto.sync.refresh();
    final asked = beto.asked.length;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(beto.asked, hasLength(asked));
  });

  test('asking while it syncs syncs once more, not twice', () async {
    await connectBoth();
    var late = false;
    ana
      ..asked.clear()
      ..beforeAsking = (path) async {
        if (path != '/sync/manifest' || late) return;
        late = true;
        await ana.add('Leche');
        unawaited(ana.sync.sync());
        unawaited(ana.sync.sync());
      };
    await ana.sync.sync();
    expect(ana.asked.where((path) => path == 'POST /sync'), hasLength(2));
    await beto.sync.sync();
    expect(await beto.products, ['Leche']);
  });

  for (final path in ['/sync', '/sync/manifest']) {
    test('changing household in the middle mixes nothing ($path)', () async {
      await connectBoth();
      await ana.add('Leche');
      await ana.sync.sync();
      final old = ana.traffic.length;

      var changed = false;
      ana.beforeAsking = (asked) async {
        if (asked != path || changed) return;
        changed = true;
        await ana.households.createHousehold('Otra', 'Ana');
        await ana.add('Secreto');
      };
      await ana.add('Pan');
      await ana.sync.sync();
      expect(ana.sync.state.phase, ServerPhase.retrying);
      expect(
        latin1.decode(ana.traffic.sublist(old)),
        isNot(contains('Secreto')),
      );
      expect(await ana.products, ['Secreto']);
      // Nothing is remembered of the old one.
      expect(await ana.savedAboutServer, isEmpty);
      expect(await ana.database.database.query('peer'), isEmpty);
      await ana.sync.refresh();
      expect(ana.sync.state.phase, ServerPhase.disconnected);
    });
  }

  test('nothing of a private list reaches the server from the app', () async {
    await connectBoth();
    final gifts = await ana.lists.createList(
      'Regalos',
      color: ListColor.mint,
      shared: false,
      restocks: false,
    );
    await ana.add('Bufanda', to: gifts, drawing: 'bufanda');
    await ana.add('Leche', drawing: 'leche');
    await ana.sync.sync();

    final sent = latin1.decode(ana.traffic);
    // The shared one did go, by the same way.
    expect(sent, contains('Leche'));
    expect(sent, contains('<svg>leche</svg>'));
    for (final secret in [gifts.id, 'Regalos', 'Bufanda', 'bufanda']) {
      expect(sent, isNot(contains(secret)));
    }
  });

  test('only https, except for a computer nearby', () {
    expect(ServerSync.parseAddress(''), isNull);
    for (final address in [
      'https://heladera.example',
      'http://192.168.1.20:8080',
      'http://10.0.2.2:8080',
      'http://localhost:8080',
    ]) {
      expect(ServerSync.parseAddress(address), Uri.parse(address));
    }
    for (final address in [
      'http://heladera.example',
      'http://8.8.8.8',
      'http://172.32.0.1',
      'ftp://192.168.1.20',
      'heladera.example',
    ]) {
      expect(
        () => ServerSync.parseAddress(address),
        throwsArgumentError,
        reason: address,
      );
    }
  });
}
