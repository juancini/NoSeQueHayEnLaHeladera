import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:heladera_server/heladera_server.dart';
import 'package:heladera_server/testing.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

const _setupCode = 'a-long-setup-code';

String _key(int number) => base64UrlEncode(List.filled(32, number));

String _uuid(int number) =>
    '00000000-0000-4000-8000-${'$number'.padLeft(12, '0')}';

class _Mailbox implements EmailSender {
  late String lastCode;

  @override
  Future<void> sendCode(String email, String code) async => lastCode = code;
}

void main() {
  late Directory directory;
  late Registry registry;
  late HomeStore homes;
  late HeladeraServer server;
  late _Mailbox mailbox;
  late Duration ahead;
  late List<String> log;
  late ServerAccount ana;

  final send = sendTo(() => server);
  final lists = Uint8List.fromList(utf8.encode('locked lists'));
  final drawing = Uint8List.fromList(utf8.encode('locked drawing'));
  final name = 'a' * 64;

  /// Signs in, with a home unless [covered] is false.
  Future<ServerAccount> signIn(int number, {bool covered = true}) async {
    final email = 'person$number@example.com';
    await ServerAccount.requestCode(send, email);
    final account = ServerAccount(send: send, key: _key(number));
    await account.signIn(email: email, code: mailbox.lastCode);
    if (covered) {
      await ServerSyncPeer(send: send, key: _key(100 + number)).createHome(
        homeId: _uuid(number),
        memberId: _uuid(100 + number),
        setupCode: _setupCode,
        owner: HomeOwner(
          session: _key(number),
          name: 'Casa',
          wifiSecret: _key(200),
        ),
      );
    }
    return account;
  }

  Future<String> save(
    ServerAccount account,
    String? base, {
    List<String> drawings = const [],
  }) async =>
      (await account.writeVault(base: base, data: lists, drawings: drawings))
          .version!;

  Matcher refuses(int status, String reason) => throwsA(
        isA<ServerRefusal>()
            .having((refusal) => refusal.status, 'status', status)
            .having((refusal) => refusal.reason, 'reason', reason),
      );

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('vaults-');
    ahead = Duration.zero;
    log = [];
    mailbox = _Mailbox();
    DateTime now() => DateTime.now().add(ahead);
    registry = await Registry.open(
      databaseFactoryFfi,
      '${directory.path}/central.sqlite',
      now: now,
    );
    homes = HomeStore(Directory('${directory.path}/homes'), databaseFactoryFfi);
    server = HeladeraServer(
      registry,
      homes,
      emails: mailbox,
      setupCode: _setupCode,
      log: log.add,
      now: now,
    );
    ana = await signIn(1);
  });
  tearDown(() async {
    await server.close();
    await homes.close();
    await registry.close();
    await directory.delete(recursive: true);
  });

  test('gives back what was saved, only to whoever saved it', () async {
    var vault = await ana.readVault();
    expect((vault.version, vault.data, vault.isErased), (null, null, false));
    expect((await ana.read()).hasVault, isFalse);

    final version = await save(ana, null);
    vault = await ana.readVault();
    expect(vault.version, version);
    expect(vault.data, lists);
    expect((await ana.read()).hasVault, isTrue);
    // Without sending it again to who already has it.
    vault = await ana.readVault(known: version);
    expect((vault.version, vault.data, vault.isErased), (version, null, false));

    final beto = await signIn(2);
    expect((await beto.readVault()).version, isNull);
    expect((await beto.read()).hasVault, isFalse);
    await expectLater(
      ServerAccount(send: send, key: _key(9)).readVault(),
      refuses(401, 'session'),
    );
  });

  test('nothing is written over a version that was not seen', () async {
    final first = await save(ana, null);
    await expectLater(save(ana, null), refuses(409, 'vault_changed'));
    final second = await save(ana, first);
    expect(second, isNot(first));
    await expectLater(save(ana, first), refuses(409, 'vault_changed'));
    expect((await ana.readVault()).version, second);
  });

  test('drawings go first, and the ones that nobody uses are deleted',
      () async {
    final other = 'b' * 64;
    var answer = await ana
        .writeVault(base: null, data: lists, drawings: [other, name]);
    expect(answer.version, isNull);
    expect(answer.missing, [name, other]);
    expect((await ana.readVault()).version, isNull);

    await ana.writeVaultDrawing(name, drawing);
    await ana.writeVaultDrawing(name, drawing);
    answer = await ana
        .writeVault(base: null, data: lists, drawings: [other, name]);
    expect(answer.missing, [other]);
    await ana.writeVaultDrawing(other, drawing);
    final version = await save(ana, null, drawings: [other, name]);
    expect(await ana.readVaultDrawing(name), drawing);

    final beto = await signIn(2);
    await expectLater(
      beto.readVaultDrawing(name),
      refuses(404, 'not_found'),
    );

    // Another phone may be about to use one that just arrived.
    final next = await save(ana, version, drawings: [other]);
    expect(await ana.readVaultDrawing(name), drawing);
    ahead = const Duration(days: 1, minutes: 1);
    // The clock of the phone goes with the one of the server.
    await registry.vaults.write(
      (await registry.accounts.withKey(_key(1)))!,
      base: next,
      data: base64.encode(lists),
      drawings: {other},
    );
    await expectLater(ana.readVaultDrawing(name), refuses(404, 'not_found'));
    expect(await ana.readVaultDrawing(other), drawing);
  });

  test('erasing leaves nothing but that it was erased', () async {
    await ana.eraseVault();
    expect((await ana.readVault()).isErased, isFalse);

    await ana.writeVaultDrawing(name, drawing);
    final version = await save(ana, null, drawings: [name]);
    await ana.eraseVault();
    final vault = await ana.readVault(known: version);
    expect((vault.data, vault.isErased), (null, true));
    expect(vault.version, isNot(version));
    expect((await ana.read()).hasVault, isFalse);
    await expectLater(ana.readVaultDrawing(name), refuses(404, 'not_found'));

    // It can start again from there.
    await save(ana, vault.version);
    expect((await ana.readVault()).isErased, isFalse);
  });

  test('it is for who has a home here, but getting it back is for everyone',
      () async {
    final beto = await signIn(2, covered: false);
    await expectLater(save(beto, null), refuses(403, 'vault_not_covered'));
    await expectLater(
      beto.writeVaultDrawing(name, drawing),
      refuses(403, 'vault_not_covered'),
    );
    expect((await beto.readVault()).version, isNull);
    await beto.eraseVault();
  });

  test('has a limit', () async {
    final big = Uint8List(10 * 1024 * 1024 - 100);
    var used = 0;
    Object? problem;
    for (var i = 0; problem == null; i++) {
      try {
        await ana.writeVaultDrawing('$i'.padLeft(64, '0'), big);
        used += big.length * 4 ~/ 3;
      } on ServerRefusal catch (refusal) {
        problem = refusal.reason;
      }
    }
    expect(problem, 'vault_full');
    expect(used, lessThanOrEqualTo(Vaults.maxBytes));
    expect(used, greaterThan(Vaults.maxBytes ~/ 2));
    await expectLater(
      ana.writeVault(
        base: null,
        data: Uint8List(Vaults.maxDataLength),
        drawings: [],
      ),
      refuses(403, 'vault_full'),
    );
  });

  test('a request that makes no sense is refused', () async {
    Future<int> put(String path, Object body) async => (await send(
          'PUT',
          path,
          headers: {
            'X-Session': _key(1),
            'X-Time': '${DateTime.now().millisecondsSinceEpoch}',
          },
          body: utf8.encode(jsonEncode(body)),
        ))
            .status;
    const path = '/account/vault';
    expect(await put(path, {'base': null, 'data': 'x', 'drawings': []}), 200);
    expect(await put(path, {'base': 1, 'data': 'x', 'drawings': []}), 400);
    expect(await put(path, {'base': null, 'drawings': []}), 400);
    expect(
      await put(path, {'base': null, 'data': 'x', 'drawings': ['../x']}),
      400,
    );
    expect(await put('$path/drawings/../x', {}), 404);
    ahead = const Duration(minutes: 6);
    expect(await put(path, {'base': null, 'data': 'x', 'drawings': []}), 400);
  });

  test('deleting the account takes them with it', () async {
    await ana.writeVaultDrawing(name, drawing);
    await save(ana, null, drawings: [name]);
    final account = (await registry.accounts.withKey(_key(1)))!;
    await ana.delete();
    expect((await registry.vaults.read(account)).version, isNull);
    expect(await registry.vaults.drawing(account, name), isNull);
    ahead = Accounts.betweenCodes;
    ana = await signIn(1);
    expect((await ana.readVault()).version, isNull);
    await expectLater(ana.readVaultDrawing(name), refuses(404, 'not_found'));
  });

  test('the log does not say which drawings', () async {
    await ana.writeVaultDrawing(name, drawing);
    final version = await save(ana, null, drawings: [name]);
    await ana.readVault(known: version);
    await ana.readVaultDrawing(name);
    expect(log, contains('PUT /account/vault/drawings 200'));
    expect(log.join('\n'), isNot(contains(name)));
    expect(log.join('\n'), isNot(contains(version)));
  });
}
