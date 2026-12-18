import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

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
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/account_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/server_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/key_guard.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/vault_key.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/vault_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _setupCode = 'a-long-setup-code';
const _ana = 'ana@example.com';
const _never = Duration(hours: 1);

/// A lock that only the phone it was made on can open.
class _Guard implements KeyGuard {
  _Guard(this.phone);

  final String phone;

  @override
  Future<String> protect(String secret) async => '$phone:$secret';

  @override
  Future<String?> reveal(String saved) async =>
      saved.startsWith('$phone:') ? saved.substring(phone.length + 1) : null;
}

class _Mailbox implements EmailSender {
  late String lastCode;

  @override
  Future<void> sendCode(String email, String code) async => lastCode = code;
}

/// The app of one person, down to what it would send.
class _Phone {
  _Phone(this.database, this.directory, this._server);

  final AppDatabase database;
  final Directory directory;
  final ServerSend _server;
  late final drawings = DrawingImageStorage(
    documentsDirectory: () async => directory,
  );
  late final households = SqliteHouseholdRepository(
    database,
    imageStorage: drawings,
  );
  late final lists = SqliteListRepository(database, imageStorage: drawings);
  late final groceries = SqliteGroceryRepository(
    database,
    imageStorage: drawings,
  );
  late final sync = ServerSync(
    database,
    drawings: drawings,
    send: send,
    times: const ServerSyncTimes(
      afterChange: _never,
      whileOpen: _never,
      firstRetry: _never,
      longestRetry: _never,
    ),
  );
  late final account = AccountSync(database, send: send, server: sync);
  late VaultSync vault = openVault();

  /// Changes when Android copies the app to another phone.
  late KeyGuard guard = _Guard(directory.path);

  VaultSync openVault([Duration afterChange = _never]) => VaultSync(
        database,
        drawings: drawings,
        account: account,
        guard: guard,
        times: VaultTimes(
          afterChange: afterChange,
          whileOpen: _never,
          firstRetry: _never,
          longestRetry: _never,
        ),
      );

  bool online = true;

  /// Whether the next answer of each kind of request gets lost.
  bool Function(String request)? loses;

  /// Runs before the request gets to the server.
  Future<void> Function(String request)? beforeAsking;
  final List<String> asked = [];
  final List<int> traffic = [];

  Future<({int status, Uint8List body})> send(
    String method,
    String path, {
    required Map<String, String> headers,
    required List<int> body,
  }) async {
    final request = '$method ${Uri.parse(path).path}';
    asked.add(request);
    await beforeAsking?.call(request);
    if (!online) throw const SocketException('offline');
    traffic
      ..addAll(utf8.encode(path))
      ..addAll(body);
    final answer = await _server(method, path, headers: headers, body: body);
    if (loses?.call(request) ?? false) throw const SocketException('lost');
    return answer;
  }

  Future<ShoppingList> addList(String name) => lists.createList(
        name,
        color: ListColor.mint,
        shared: false,
        restocks: true,
      );

  Future<void> add(String list, String name, {String? drawing}) async =>
      groceries.addProduct(
        (await this.list(list)).id,
        name,
        5,
        stickerSvg: drawing == null ? null : utf8.encode('<svg>$drawing</svg>'),
      );

  Future<ShoppingList> list(String name) async =>
      (await lists.watchLists().first).firstWhere((list) => list.name == name);

  /// Each private list and what it has, with the drawings.
  Future<Map<String, List<String>>> get private async => {
        for (final list in await lists.watchLists().first)
          if (list.isPrivate)
            list.name: [
              for (final product
                  in await groceries.watchProducts(list.id).first)
                [
                  product.name,
                  if (product.imageSrc != null)
                    utf8.decode(
                      await drawings.read(product.imageSrc) ?? utf8.encode('?'),
                    ),
                ].join(' '),
            ],
      };

  Future<Map<String, Object?>> get savedAboutVault async => {
        for (final row in await database.database.query(
          'local_state',
          where: "key LIKE 'vault_%'",
        ))
          row['key']! as String: row['value'],
      };
}

void main() {
  late Directory root;
  late Registry registry;
  late HomeStore homes;
  late HeladeraServer server;
  late _Mailbox mailbox;
  late DateTime now;
  late _Phone ana;

  Future<_Phone> phone(String name) async {
    final directory = await Directory('${root.path}/$name').create();
    final database = await AppDatabase.open(
      databasePath: '${directory.path}/db',
    );
    final phone = _Phone(database, directory, sendTo(() => server));
    addTearDown(() async {
      await phone.vault.dispose();
      await phone.account.dispose();
      await phone.sync.dispose();
      await database.close();
    });
    return phone;
  }

  Future<void> signIn(_Phone phone, [String email = _ana]) async {
    now = now.add(const Duration(minutes: 1, seconds: 1));
    await phone.account.requestCode(email);
    await phone.account.signIn(email: email, code: mailbox.lastCode);
    // What happens by itself when someone signs in.
    await phone.vault.sync();
  }

  Future<_Phone> another(String name) async {
    final other = await phone(name);
    await signIn(other);
    return other;
  }

  Matcher refuses(String reason) => throwsA(
        isA<ServerRefusal>()
            .having((refusal) => refusal.reason, 'reason', reason),
      );

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('vault-sync-');
    now = DateTime.now();
    registry = await Registry.open(
      databaseFactoryFfi,
      '${root.path}/central.sqlite',
      now: () => now,
    );
    homes = HomeStore(Directory('${root.path}/homes'), databaseFactoryFfi);
    mailbox = _Mailbox();
    server = HeladeraServer(
      registry,
      homes,
      emails: mailbox,
      setupCode: _setupCode,
      log: (_) {},
    );
    ana = await phone('ana');
    await ana.households.createHousehold('Casa', 'Ana');
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    await ana.addList('Regalos');
    await ana.add('Regalos', 'Bufanda', drawing: 'bufanda');
  });
  tearDown(() async {
    await server.close();
    await homes.close();
    await registry.close();
    await root.delete(recursive: true);
  });

  test(
    'a new phone gets the private lists back, and nobody can read them',
    () async {
      expect(ana.vault.state.phase, VaultPhase.off);
      expect(ana.asked, isNot(contains('PUT /account/vault')));
      ana.traffic.clear();
      await ana.vault.turnOn();
      expect(ana.vault.state.phase, VaultPhase.saved);
      expect(ana.account.state.hasVault, isTrue);
      final code = (await ana.vault.recoveryCode)!;

      final fresh = await another('new');
      expect(fresh.account.state.hasVault, isTrue);
      expect(fresh.vault.state.phase, VaultPhase.off);
      expect(await fresh.private, isEmpty);
      await fresh.vault.unlock(code);
      expect(fresh.vault.state.phase, VaultPhase.saved);
      expect(await fresh.private, {
        'Regalos': ['Bufanda <svg>bufanda</svg>'],
      });

      // Neither what was sent nor what the server keeps says anything.
      final drawing = ana.drawings.hashFromSource(
        (await ana.database.database.query('product')).single['image_src']!
            as String,
      )!;
      final kept = [
        for (final file in root.listSync())
          if (file is File) ...file.readAsBytesSync(),
      ];
      for (final (name, bytes) in [('sent', ana.traffic), ('kept', kept)]) {
        final text = latin1.decode(bytes);
        expect(text, isNotEmpty);
        for (final secret in [
          'Regalos',
          'Bufanda',
          base64.encode(utf8.encode('Regalos')).substring(0, 8),
          drawing,
          code,
          code.replaceAll('-', ''),
        ]) {
          expect(text, isNot(contains(secret)), reason: '$name: $secret');
        }
      }
    },
  );

  for (final interruptions in [1, 2]) {
    test(
      'two phones of the same person end up the same, $interruptions',
      () async {
        await ana.vault.turnOn();
        final other = await another('tablet');
        await other.addList('Farmacia');
        await other.vault.unlock((await ana.vault.recoveryCode)!);
        await ana.vault.sync();
        expect((await ana.private).keys, ['Regalos', 'Farmacia']);

        // Both at once, and one of them in between.
        await ana.add('Regalos', 'Libro');
        await other.add('Farmacia', 'Curitas', drawing: 'curitas');
        var times = 0;
        ana.beforeAsking = (request) async {
          if (request != 'PUT /account/vault' || times++ >= interruptions) {
            return;
          }
          await other.add('Regalos', 'Taza $times');
          await other.vault.sync();
          expect(other.vault.state.phase, VaultPhase.saved);
        };
        await ana.vault.sync();
        expect(ana.vault.state.phase, VaultPhase.saved);
        final expected = {
          'Regalos': [
            'Bufanda <svg>bufanda</svg>',
            'Libro',
            for (var i = 1; i <= interruptions; i++) 'Taza $i',
          ],
          'Farmacia': ['Curitas <svg>curitas</svg>'],
        };
        // The other one may get lost right now, so nothing can wait for it.
        expect(await ana.private, expected);
        final fresh = await another('new');
        await fresh.vault.unlock((await ana.vault.recoveryCode)!);
        expect(await fresh.private, expected);
        await other.vault.sync();
        expect(await other.private, expected);
      },
    );
  }

  test('the key is saved locked, and a copy of the app cannot open it',
      () async {
    await ana.vault.turnOn();
    final code = (await ana.vault.recoveryCode)!;
    expect(
      (await ana.savedAboutVault)['vault_key'],
      '${ana.directory.path}:$code',
    );

    // The same data, on a phone that didn't lock it.
    await ana.vault.dispose();
    ana.guard = _Guard('another phone');
    ana.vault = ana.openVault();
    ana.asked.clear();
    await ana.vault.sync();
    expect(ana.vault.state.phase, VaultPhase.off);
    expect(await ana.vault.recoveryCode, isNull);
    expect(ana.asked, isEmpty);
    expect(await ana.private, hasLength(1));
    // The account still says that there is something to bring.
    await ana.account.refresh();
    expect(ana.account.state.hasVault, isTrue);

    await ana.vault.unlock(code);
    expect(ana.vault.state.phase, VaultPhase.saved);
    expect(
      (await ana.savedAboutVault)['vault_key'],
      'another phone:$code',
    );
  });

  test('what is deleted does not come back', () async {
    await ana.addList('Farmacia');
    await ana.add('Farmacia', 'Curitas', drawing: 'curitas');
    await ana.add('Regalos', 'Libro');
    await ana.vault.turnOn();
    final other = await another('tablet');
    await other.vault.unlock((await ana.vault.recoveryCode)!);

    await ana.lists.deleteList((await ana.list('Farmacia')).id);
    final book = (await ana.groceries
            .watchProducts((await ana.list('Regalos')).id)
            .first)
        .firstWhere((product) => product.name == 'Libro');
    await ana.groceries.deleteProduct(book.id);
    // The other one was using it, without knowing.
    await other.add('Farmacia', 'Alcohol');
    await other.vault.sync();
    await ana.vault.sync();
    await other.vault.sync();
    await ana.vault.sync();
    const expected = {
      'Regalos': ['Bufanda <svg>bufanda</svg>'],
    };
    expect(await ana.private, expected);
    expect(await other.private, expected);
    // Nothing of it stays on either, nor its drawing.
    for (final phone in [ana, other]) {
      final lists = await phone.database.database.query(
        'list',
        where: 'deleted_at IS NOT NULL',
      );
      expect(lists.single['name'], isEmpty);
      expect(
        Directory('${phone.directory.path}/drawings').listSync(),
        hasLength(1),
      );
    }
    final fresh = await another('new');
    await fresh.vault.unlock((await ana.vault.recoveryCode)!);
    expect(await fresh.private, expected);
  });

  test('sharing a private list moves it to the home, on every phone', () async {
    await ana.vault.turnOn();
    final other = await phone('tablet');
    await other.households.joinFromQr(
      await ana.households.inviteQrPayload(),
      'Ana',
    );
    await other.sync.join((await ana.sync.createInvite())!);
    await signIn(other);
    await other.vault.unlock((await ana.vault.recoveryCode)!);
    expect(await other.private, hasLength(1));

    final shared = await ana.lists.shareList((await ana.list('Regalos')).id);
    expect(shared.isPrivate, isFalse);
    expect(await ana.private, isEmpty);
    await ana.sync.sync();
    await ana.vault.sync();
    // Whatever arrives first.
    await other.sync.sync();
    expect(other.sync.state.phase, ServerPhase.synced);
    await other.vault.sync();
    expect(await other.private, isEmpty);
    expect(
      (await other.groceries.watchProducts(shared.id).first).single.name,
      'Bufanda',
    );
  });

  test('leaving a home saves its lists as private ones', () async {
    await ana.groceries.addProduct(
      firstListIdOf((await ana.households.current())!.id),
      'Pan',
      5,
    );
    await ana.vault.turnOn();
    await ana.households.createHousehold('Otra', 'Ana');
    await ana.vault.sync();
    expect(ana.vault.state.phase, VaultPhase.saved);
    final fresh = await another('new');
    await fresh.vault.unlock((await ana.vault.recoveryCode)!);
    expect(await fresh.private, {
      'Súper': ['Pan'],
      'Regalos': ['Bufanda <svg>bufanda</svg>'],
    });
  });

  test('only with the right code', () async {
    await ana.vault.turnOn();
    final other = await another('tablet');
    await expectLater(
      other.vault.unlock('123'),
      throwsA(isA<InvalidRecoveryCode>()),
    );
    await expectLater(
      other.vault.unlock(VaultKey.random().code),
      throwsA(isA<WrongVaultKey>()),
    );
    expect(await other.savedAboutVault, isEmpty);
    expect(await other.private, isEmpty);
    // Nor over what there is, by mistake.
    await expectLater(other.vault.turnOn(), throwsA(isA<VaultExists>()));
    await ana.vault.sync();
    expect(ana.vault.state.phase, VaultPhase.saved);

    // Someone else who signs in on that phone has nothing to do with it.
    await other.account.signOut();
    await signIn(other, 'eva@example.com');
    await expectLater(
      other.vault.unlock((await ana.vault.recoveryCode)!),
      refuses('vault_empty'),
    );
  });

  test(
    'starting over leaves the other phones out until the new code',
    () async {
      await ana.vault.turnOn();
      final old = (await ana.vault.recoveryCode)!;
      final other = await another('tablet');
      await other.addList('Farmacia');
      await other.vault.turnOn(replace: true);
      final code = (await other.vault.recoveryCode)!;
      expect(code, isNot(old));

      await ana.add('Regalos', 'Libro');
      await ana.vault.sync();
      expect(ana.vault.state.phase, VaultPhase.locked);
      // It doesn't write over it, nor lose anything.
      expect((await ana.private).keys, ['Regalos']);
      expect(await ana.vault.recoveryCode, old);
      await ana.vault.unlock(code);
      await other.vault.sync();
      final expected = {
        'Regalos': ['Bufanda <svg>bufanda</svg>', 'Libro'],
        'Farmacia': <String>[],
      };
      expect(await ana.private, expected);
      expect(await other.private, expected);
    },
  );

  test('turning it off erases it from the account, and nothing else', () async {
    await ana.vault.turnOn();
    final other = await another('tablet');
    await other.vault.unlock((await ana.vault.recoveryCode)!);
    final before = await ana.private;

    ana.online = false;
    await expectLater(ana.vault.turnOff(), throwsA(isA<SocketException>()));
    expect(await ana.vault.recoveryCode, isNotNull);
    ana.online = true;
    await ana.vault.turnOff();
    expect(ana.vault.state.phase, VaultPhase.off);
    expect(ana.account.state.hasVault, isFalse);
    expect(await ana.savedAboutVault, isEmpty);

    // The other one doesn't save it again.
    await other.add('Regalos', 'Libro');
    await other.vault.sync();
    expect(other.vault.state.phase, VaultPhase.off);
    expect(other.vault.state.reason, 'erased');
    expect(await ana.private, before);
    expect((await other.private)['Regalos'], hasLength(2));
    ana.asked.clear();
    await ana.vault.sync();
    expect(ana.asked, isEmpty);

    // Without it, deleting a list leaves no trace, as always.
    await ana.lists.deleteList((await ana.list('Regalos')).id);
    expect(
      await ana.database.database.query('list', where: 'household_id IS NULL'),
      isEmpty,
    );
    await ana.addList('Otra');
    await ana.vault.turnOn();
    expect(ana.vault.state.phase, VaultPhase.saved);
  });

  test('signing out stops it, and the same person can go on', () async {
    await ana.vault.turnOn();
    await ana.account.signOut();
    await ana.vault.sync();
    expect(ana.vault.state.phase, VaultPhase.off);
    await ana.add('Regalos', 'Libro');
    ana.asked.clear();
    await ana.vault.sync();
    expect(ana.asked, isEmpty);

    // Someone else's account doesn't get them, and the screen can warn them.
    expect(await ana.vault.savedByAnother(), _ana);
    await signIn(ana, 'eva@example.com');
    expect(await ana.vault.savedByAnother(), _ana);
    expect(ana.vault.state.phase, VaultPhase.off);
    expect(ana.asked, isNot(contains('PUT /account/vault')));
    await ana.account.signOut();

    await signIn(ana);
    expect(ana.vault.state.phase, VaultPhase.saved);
    expect(await ana.vault.savedByAnother(), isNull);
    final fresh = await another('new');
    expect(await fresh.vault.savedByAnother(), isNull);
    await fresh.vault.unlock((await ana.vault.recoveryCode)!);
    expect((await fresh.private)['Regalos'], hasLength(2));
  });

  test('deleting the account forgets the key', () async {
    await ana.vault.turnOn();
    await ana.account.delete();
    await ana.vault.sync();
    expect(await ana.savedAboutVault, isEmpty);
    expect(await ana.private, hasLength(1));
    // The same email is another account.
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    expect(ana.vault.state.phase, VaultPhase.off);
    expect(ana.account.state.hasVault, isFalse);
  });

  test('turning it on works even if the answer gets lost', () async {
    ana.loses = (request) {
      if (request != 'PUT /account/vault') return false;
      ana.loses = null;
      return true;
    };
    // The first one only says which drawings are missing.
    await expectLater(ana.vault.turnOn(), throwsA(isA<SocketException>()));
    var puts = 0;
    ana.loses = (request) => request == 'PUT /account/vault' && ++puts == 2;
    await expectLater(ana.vault.turnOn(), throwsA(isA<SocketException>()));
    expect(
      (await (await ana.account.signedIn())!.account.readVault()).data,
      isNotNull,
    );
    expect(ana.vault.state.phase, VaultPhase.off);
    await ana.vault.turnOn();
    expect(ana.vault.state.phase, VaultPhase.saved);
    final fresh = await another('new');
    await fresh.vault.unlock((await ana.vault.recoveryCode)!);
    expect(await fresh.private, hasLength(1));
  });

  test('without a connection it waits, and goes on later', () async {
    await ana.vault.turnOn();
    ana.online = false;
    await ana.add('Regalos', 'Libro');
    await ana.vault.sync();
    expect(ana.vault.state.phase, VaultPhase.retrying);
    expect(ana.vault.state.lastSavedAt, isNotNull);
    ana.online = true;
    // Even after closing the app.
    await ana.vault.dispose();
    ana.vault = ana.openVault();
    await ana.vault.sync();
    expect(ana.vault.state.phase, VaultPhase.saved);
    ana.asked.clear();
    await ana.vault.sync();
    expect(ana.asked, ['GET /account/vault']);
  });

  test('a server that comes from a backup gets everything again', () async {
    await ana.vault.turnOn();
    final account = (await registry.accounts.withKey(
      (await ana.database.readLocalState('account_key'))!,
    ))!;
    final before = await registry.vaults.read(account);
    await ana.add('Regalos', 'Libro', drawing: 'libro');
    await ana.vault.sync();

    final central = registry;
    Future<void> restore(String? version, String? data) async {
      final database = await openCentralDatabase(
        databaseFactoryFfi,
        '${root.path}/central.sqlite',
      );
      await database.delete('vault');
      await database.delete('vault_drawing');
      if (version != null) {
        await database.insert('vault', {
          'account_id': account.id,
          'version': version,
          'data': data,
          'updated_at': 0,
        });
      }
    }

    for (final (version, data) in [
      (before.version, before.data),
      (null, null),
    ]) {
      await restore(version, data);
      await ana.vault.sync();
      expect(ana.vault.state.phase, VaultPhase.saved);
      expect(await ana.private, {
        'Regalos': ['Bufanda <svg>bufanda</svg>', 'Libro <svg>libro</svg>'],
      });
      expect((await central.vaults.read(account)).data, isNotNull);
    }
    final fresh = await another('new');
    await fresh.vault.unlock((await ana.vault.recoveryCode)!);
    expect(await fresh.private, await ana.private);
  });

  test('something damaged on the server harms nothing', () async {
    await ana.vault.turnOn();
    final account = (await ana.account.signedIn())!.account;
    final vault = await account.readVault();
    await account.writeVault(
      base: vault.version,
      data: Uint8List.fromList(vault.data!)..[50] ^= 1,
      drawings: [],
    );
    await ana.vault.sync();
    expect(ana.vault.state.phase, VaultPhase.locked);
    expect(await ana.vault.recoveryCode, isNotNull);
    expect(await ana.private, hasLength(1));

    // Something from a newer version is not to be touched.
    final newer = await account.readVault();
    await account.writeVault(
      base: newer.version,
      data: Uint8List.fromList(vault.data!)..[0] = 9,
      drawings: [],
    );
    await ana.vault.sync();
    expect(ana.vault.state.phase, VaultPhase.refused);
    expect(ana.vault.state.reason, 'protocol');
  });

  test('needs a home in the name of the account', () async {
    final eva = await phone('eva');
    await signIn(eva, 'eva@example.com');
    await eva.addList('Regalos');
    await expectLater(eva.vault.turnOn(), refuses('vault_not_covered'));
    expect(eva.vault.state.phase, VaultPhase.off);
    expect(await eva.savedAboutVault, isEmpty);
  });

  test(
    'changes go by themselves, and shared ones are not its business',
    () async {
      await ana.vault.turnOn();
      await ana.vault.dispose();
      ana.vault = ana.openVault(const Duration(milliseconds: 20));
      await ana.vault.sync();
      ana.asked.clear();
      final shared = firstListIdOf((await ana.households.current())!.id);
      await ana.groceries.addProduct(shared, 'Pan', 5);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(ana.asked, isEmpty);

      await ana.add('Regalos', 'Libro');
      final watch = Stopwatch()..start();
      while (!ana.asked.contains('PUT /account/vault')) {
        if (watch.elapsed > const Duration(seconds: 10)) fail('Never saved');
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await ana.vault.sync();
      expect(ana.vault.state.phase, VaultPhase.saved);
    },
  );

  for (var seed = 0; seed < 8; seed++) {
    test('whatever three phones do, they end up the same, $seed', () async {
      final random = Random(seed);
      await ana.vault.turnOn();
      final phones = [ana, await another('b'), await another('c')];
      for (final phone in phones.skip(1)) {
        await phone.vault.unlock((await ana.vault.recoveryCode)!);
      }
      T any<T>(List<T> options) => options[random.nextInt(options.length)];
      // Each list or product that was deleted, with its list.
      final deleted = <String, String>{};
      for (var step = 0; step < 60; step++) {
        // So that it is clear what was done first.
        await Future<void>.delayed(const Duration(milliseconds: 2));
        final phone = any(phones);
        final lists = [
          for (final list in await phone.lists.watchLists().first)
            if (list.isPrivate) list,
        ];
        final list = lists.isEmpty ? null : any(lists);
        final products = list == null
            ? const <Never>[]
            : await phone.groceries.watchProducts(list.id).first;
        switch (random.nextInt(10)) {
          case 0:
            await phone.addList('List $step');
          case 1 || 2 when list != null:
            await phone.groceries.addProduct(
              list.id,
              'Product $step',
              5,
              stickerSvg: random.nextBool()
                  ? null
                  : utf8.encode('<svg>${random.nextInt(5)}</svg>'),
            );
          case 3 when products.isNotEmpty:
            final product = any(products);
            await phone.groceries.deleteProduct(product.id);
            deleted[product.id] = list!.id;
          case 4 when products.isNotEmpty:
            await phone.groceries.updateSticker(
              any(products).id,
              utf8.encode('<svg>$step</svg>'),
            );
          case 5 when list != null && random.nextInt(3) == 0:
            await phone.lists.deleteList(list.id);
            deleted[list.id] = list.id;
          case 6 when list != null:
            await phone.lists.renameList(list.id, 'Renamed $step');
            // As in the home: if someone else deleted it before, the last one
            // to say something wins. It comes back as this phone has it, since
            // nothing about a deleted list is kept.
            deleted.removeWhere((_, itsList) => itsList == list.id);
          default:
            // Sometimes it loses the connection halfway.
            final failsAt = random.nextInt(8);
            var requests = 0;
            phone.loses = (_) => requests++ == failsAt;
            await phone.vault.sync();
            phone.loses = null;
        }
      }
      for (final phone in [...phones, ...phones]) {
        await phone.vault.sync();
        expect(phone.vault.state.phase, VaultPhase.saved);
      }
      final expected = await ana.private;
      for (final phone in phones) {
        expect(await phone.private, expected);
        expect('${await phone.private}', isNot(contains('?')));
        final here = [
          for (final table in ['list', 'product'])
            for (final row in await phone.database.database.query(
              table,
              where: 'deleted_at IS NULL',
            ))
              row['id'],
        ];
        expect(here.toSet().intersection(deleted.keys.toSet()), isEmpty);
      }
      phones.last.asked.clear();
      await phones.last.vault.sync();
      expect(phones.last.asked, ['GET /account/vault']);
    });
  }
}
