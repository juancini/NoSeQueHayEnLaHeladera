import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_server/heladera_server.dart';
import 'package:heladera_server/testing.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/core/database/app_database.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/repositories/sqlite_grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/data/repositories/sqlite_household_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/household/domain/entities/household_invite.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/account_sync.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/server_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _setupCode = 'a-long-setup-code';
const _ana = 'ana@example.com';
const _never = Duration(hours: 1);

/// Keeps the codes instead of sending them.
class _Mailbox implements EmailSender {
  final Map<String, String> codes = {};

  @override
  Future<void> sendCode(String email, String code) async {
    // The last one goes at the end.
    codes
      ..remove(email)
      ..[email] = code;
  }
}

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
  late AccountSync account = newAccount();

  /// As after opening the app again.
  AccountSync newAccount() =>
      AccountSync(database, send: send, server: sync);

  bool online = true;

  /// The last thing sent to each path.
  final Map<String, List<int>> sent = {};

  /// The path whose next answer gets lost.
  String? losing;

  /// The path that the server refuses.
  String? refuses;

  /// Runs when the server answered, before the app knows.
  Future<void> Function(String path)? onAnswer;

  Future<({int status, Uint8List body})> send(
    String method,
    String path, {
    required Map<String, String> headers,
    required List<int> body,
  }) async {
    sent[path] = body;
    if (!online) throw const SocketException('offline');
    if (path == refuses) {
      return (status: 403, body: utf8.encode('{"error":"no_space"}'));
    }
    final answer = await _server(method, path, headers: headers, body: body);
    await onAnswer?.call(path);
    if (path == losing) {
      losing = null;
      throw const SocketException('lost');
    }
    return answer;
  }

  Future<String> get homeId async => (await households.current())!.id;

  Future<void> add(String name) async => SqliteGroceryRepository(
        database,
        imageStorage: drawings,
      ).addProduct(firstListIdOf(await homeId), name, 5);

  Future<List<String>> get products async => [
        for (final product in await SqliteGroceryRepository(database)
            .watchHouseholdProducts()
            .first)
          product.name,
      ];

  Future<Map<String, Object?>> get savedAboutAccount async => {
        for (final row in await database.database
            .query('local_state', where: "key LIKE 'account_%'"))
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
  late _Phone beto;

  Matcher refuses(String reason) => throwsA(
        isA<ServerRefusal>()
            .having((refusal) => refusal.reason, 'reason', reason),
      );

  Future<_Phone> phone(String name) async {
    final directory = await Directory('${root.path}/$name').create();
    final database =
        await AppDatabase.open(databasePath: '${directory.path}/db');
    final phone = _Phone(database, directory, sendTo(() => server));
    addTearDown(() async {
      await phone.account.dispose();
      await phone.sync.dispose();
      await database.close();
    });
    return phone;
  }

  Future<void> signIn(_Phone phone, [String email = _ana]) async {
    // Between one code and the next there has to be a while.
    now = now.add(const Duration(minutes: 2));
    await phone.account.requestCode(email);
    await phone.account.signIn(email: email, code: mailbox.codes.values.last);
  }

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  setUp(() async {
    root = await Directory.systemTemp.createTemp('account-sync-');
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

  test('who connects a home owns it, and the others need no account',
      () async {
    await signIn(ana, ' Ana@Example.com');
    expect(ana.account.state.email, _ana);
    expect(ana.account.state.homes, isEmpty);

    await ana.account.connectHome(_setupCode);
    expect(ana.sync.state.phase, ServerPhase.synced);
    expect(ana.account.state.homes, [(id: await ana.homeId, name: 'Casa')]);
    expect(ana.account.state.owns(await ana.homeId), isTrue);

    await beto.sync.join((await ana.sync.createInvite())!);
    expect(beto.sync.state.phase, ServerPhase.synced);
    await beto.account.refresh();
    expect(beto.account.state.isSignedIn, isFalse);

    // With the secret that can bring it back whole.
    final sent = jsonDecode(utf8.decode(ana.sent['/homes']!)) as Map;
    expect(
      sent['wifi_secret'],
      await ana.database.readLocalState('household_secret'),
    );
  });

  test('it is still signed in after opening the app again, or moving home',
      () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    ana.account = ana.newAccount();
    await ana.account.refresh();
    expect(ana.account.state.email, _ana);
    expect(ana.account.state.homes, hasLength(1));

    await ana.households.createHousehold('Playa', 'Ana');
    await ana.sync.refresh();
    await ana.account.refresh();
    expect(ana.account.state.owns(await ana.homeId), isFalse);
    await ana.account.connectHome(_setupCode);
    expect(
      ana.account.state.homes!.map((home) => home.name),
      unorderedEquals(['Casa', 'Playa']),
    );
  });

  test('a wrong code can be typed again, and so can the setup code', () async {
    await ana.account.requestCode(_ana);
    final code = mailbox.codes[_ana]!;
    final wrong = code == '000000' ? '000001' : '000000';
    await expectLater(
      ana.account.signIn(email: _ana, code: wrong),
      refuses('sign_in_code'),
    );
    expect(ana.account.state.isSignedIn, isFalse);
    expect(await ana.savedAboutAccount, isEmpty);
    await ana.account.signIn(email: _ana, code: code);

    await expectLater(ana.account.connectHome('wrong'), refuses('setup_code'));
    expect(ana.account.state.email, _ana);
    await ana.account.connectHome(_setupCode);
    expect(ana.sync.state.phase, ServerPhase.synced);
  });

  test('signing in works even if the answer gets lost', () async {
    await ana.account.requestCode(_ana);
    ana.losing = '/account/sign-in';
    final code = mailbox.codes[_ana]!;
    await expectLater(
      ana.account.signIn(email: _ana, code: code),
      throwsA(isA<SocketException>()),
    );
    expect(ana.account.state.isSignedIn, isFalse);
    await ana.account.signIn(email: _ana, code: code);
    expect(ana.account.state.email, _ana);

    // With another email it is someone else, whatever happened before.
    await ana.account.signOut();
    now = now.add(const Duration(minutes: 2));
    await ana.account.requestCode(_ana);
    ana.losing = '/account/sign-in';
    await expectLater(
      ana.account.signIn(email: _ana, code: mailbox.codes[_ana]!),
      throwsA(isA<SocketException>()),
    );
    await signIn(ana, 'eva@example.com');
    expect(ana.account.state.email, 'eva@example.com');
  });

  test('a home from before accounts can be put in the name of one', () async {
    await expectLater(ana.sync.linkHome('key'), throwsStateError);
    await ana.sync.createHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    await signIn(ana);
    expect(ana.account.state.owns(await ana.homeId), isFalse);
    await ana.account.linkHome();
    expect(ana.account.state.owns(await ana.homeId), isTrue);

    await signIn(beto, 'beto@example.com');
    await expectLater(beto.account.linkHome(), refuses('home_owned'));
    expect(beto.account.state.homes, isEmpty);
    expect(beto.account.state.email, 'beto@example.com');
  });

  test('a new phone brings the home back with the account', () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    await ana.add('Leche');
    await ana.sync.sync();

    // Ana's phone is lost, and this one has nothing.
    final fresh = await phone('new');
    await signIn(fresh);
    final homeId = fresh.account.state.homes!.single.id;
    expect(homeId, await ana.homeId);
    final invite = await fresh.account.returnTo(homeId);
    await fresh.households.joinFromQr(invite.toPayload(), 'Ana');
    await fresh.sync.join(invite.serverCode!);
    expect(fresh.sync.state.phase, ServerPhase.synced);
    expect(fresh.sync.state.hasOwner, isTrue);
    expect(await fresh.products, ['Leche']);
    expect(fresh.account.state.owns(await fresh.homeId), isTrue);
    // Over the wifi it also understands the others.
    expect(
      await fresh.database.readLocalState('household_secret'),
      await beto.database.readLocalState('household_secret'),
    );

    await fresh.add('Pan');
    await fresh.sync.sync();
    await beto.sync.sync();
    expect(await beto.products, ['Leche', 'Pan']);
    // As someone new, whatever the name.
    final people = await beto.households.watchMembers().first;
    expect(people.map((member) => member.name), ['Beto', 'Ana', 'Ana']);

    await expectLater(
      fresh.account.returnTo('00000000-0000-4000-8000-000000000000'),
      refuses('home_unknown'),
    );
    expect(fresh.account.state.isSignedIn, isTrue);
  });

  test('removing someone disconnects their phone, also from the wifi',
      () async {
    Future<String?> secretOf(_Phone phone) =>
        phone.database.readLocalState('household_secret');
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    final caro = await phone('caro');
    await caro.households
        .joinFromQr(await ana.households.inviteQrPayload(), 'Caro');
    await caro.sync.join((await ana.sync.createInvite())!);
    await ana.add('Leche');
    for (final phone in [ana, beto, caro]) {
      await phone.sync.sync();
    }
    final before = await secretOf(ana);
    expect(await secretOf(beto), before);

    final betoId = (await beto.database.readLocalState('member_id'))!;
    await ana.account.removeFromHome(await ana.homeId, betoId);
    await ana.households.removeMember(betoId);
    await ana.sync.sync();
    await beto.sync.sync();
    expect(beto.sync.state.phase, ServerPhase.disconnected);
    expect(beto.sync.state.reason, 'key');
    expect(await beto.products, ['Leche']);

    // Even one that can't save its lists now needs the new secret.
    caro.refuses = '/sync/manifest';
    await caro.sync.sync();
    expect(caro.sync.state.phase, ServerPhase.refused);
    expect(await secretOf(caro), isNot(before));
    caro.refuses = null;
    await caro.sync.sync();
    expect(await secretOf(caro), await secretOf(ana));
    expect(await secretOf(beto), before);
    final people = await caro.households.watchMembers().first;
    expect(people.map((member) => member.name), ['Caro', 'Ana']);

    // With a new invite everything goes back to normal.
    final invite = HouseholdInvite.fromPayload(
      await caro.households.inviteQrPayload(),
    );
    expect(invite.secret, await secretOf(ana));
    await beto.sync.join((await caro.sync.createInvite())!);
    expect(beto.sync.state.phase, ServerPhase.synced);
    expect(await secretOf(beto), await secretOf(ana));
  });

  test('a lost phone can be left out of everything from the new one',
      () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    final lostId = (await ana.database.readLocalState('member_id'))!;

    final fresh = await phone('new');
    await signIn(fresh);
    final invite = await fresh.account.returnTo(await ana.homeId);
    await fresh.households.joinFromQr(invite.toPayload(), 'Ana');
    await fresh.sync.join(invite.serverCode!);
    await fresh.account.refresh();
    await fresh.account.removeFromHome(await fresh.homeId, lostId);

    // Whoever found it can't come back with the account either.
    await ana.account.refresh();
    expect(ana.account.state.isSignedIn, isFalse);
    await expectLater(
      ana.account.returnTo(await fresh.homeId),
      refuses('session'),
    );
    await ana.sync.sync();
    expect(ana.sync.state.reason, 'key');
    await fresh.account.refresh();
    expect(fresh.account.state.isSignedIn, isTrue);
    await fresh.sync.sync();
    expect(fresh.sync.state.phase, ServerPhase.synced);
  });

  test('a new secret is only for the home it came from', () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    await ana.account.removeFromHome(
      await ana.homeId,
      '00000000-0000-4000-8000-000000000000',
    );
    // It moves to another home while the answer is on its way.
    beto.onAnswer = (path) async {
      if (path != '/sync') return;
      beto.onAnswer = null;
      await beto.households.createHousehold('Otra', 'Beto');
    };
    await beto.sync.sync();
    await ana.sync.sync();
    expect(
      await beto.database.readLocalState('household_secret'),
      isNot(await ana.database.readLocalState('household_secret')),
    );
  });

  test('everyone finds out that the home has an owner', () async {
    await ana.sync.createHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    expect(beto.sync.state.hasOwner, isFalse);
    await signIn(ana);
    await ana.account.linkHome();
    await ana.sync.sync();
    await beto.sync.sync();
    expect(ana.sync.state.hasOwner, isTrue);
    expect(beto.sync.state.hasOwner, isTrue);

    // Of another one it knows nothing until the server says.
    await beto.households.createHousehold('Otra', 'Beto');
    await beto.sync.refresh();
    beto.online = false;
    await beto.sync.join('a-code-to-use-later');
    expect(beto.sync.state.phase, ServerPhase.retrying);
    expect(beto.sync.state.hasOwner, isNull);
  });

  test('the plan of the owner is for the whole home', () async {
    await signIn(ana);
    expect(ana.account.state.isCovered, isFalse);
    await expectLater(ana.account.connectHome(), refuses('plan_needed'));
    await ana.account.connectHome(_setupCode);
    expect(ana.account.state.plan!.kind, 'gift');
    await beto.sync.join((await ana.sync.createInvite())!);

    final id = (await registry.accounts.withEmail(_ana))!.id;
    await registry.plans.save(
      id,
      PlanKind.month,
      until: now.subtract(Plans.grace),
    );
    for (final phone in [ana, beto]) {
      await phone.add('Pan');
      await phone.sync.sync();
      expect(phone.sync.state.phase, ServerPhase.refused);
      expect(phone.sync.state.reason, 'plan_ended');
      expect(await phone.products, ['Pan']);
    }

    // The app didn't know that it ended, and finds out.
    expect(ana.account.state.isCovered, isTrue);
    await ana.households.createHousehold('Playa', 'Ana');
    await expectLater(ana.account.connectHome(), refuses('plan_needed'));
    expect(ana.account.state.isCovered, isFalse);
    expect(ana.account.state.plan!.state, ServerPlanState.ended);

    await registry.plans.save(id, PlanKind.year, until: DateTime(2999));
    await beto.sync.sync();
    expect(beto.sync.state.phase, ServerPhase.synced);
    await ana.account.connectHome();
    expect(ana.account.state.homes, hasLength(2));
  });

  test('what is bought in the store gives the plan, and the home goes on',
      () async {
    await registry.close();
    registry = await Registry.open(
      databaseFactoryFfi,
      '${root.path}/central.sqlite',
      now: () => now,
      store: PretendStore(now: () => now),
    );
    server = HeladeraServer(
      registry,
      homes,
      emails: mailbox,
      setupCode: _setupCode,
      log: (_) {},
    );
    await signIn(ana);
    final tag = ana.account.state.storeTag!;
    final start = now.millisecondsSinceEpoch;
    await expectLater(
      ana.account.buy('pretend:month:$start:other'),
      refuses('purchase_taken'),
    );
    await ana.account.buy('pretend:month:$start:$tag');
    expect(ana.account.state.plan!.kind, 'trial');
    expect(ana.account.state.plan!.renews, isTrue);
    await ana.account.connectHome();
    expect(ana.sync.state.phase, ServerPhase.synced);

    // It ended, and paying again is enough for the home to go on.
    final id = (await registry.accounts.withEmail(_ana))!.id;
    await registry.plans
        .save(id, PlanKind.month, until: now.subtract(Plans.grace));
    await ana.sync.sync();
    expect(ana.sync.state.reason, 'plan_ended');
    await ana.account.buy('pretend:year:$start:$tag');
    expect(ana.sync.state.phase, ServerPhase.synced);
  });

  test('signing out stops nothing, and works without a connection', () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    ana.online = false;
    await ana.account.signOut();
    expect(ana.account.state.isSignedIn, isFalse);
    expect(await ana.savedAboutAccount, isEmpty);

    ana.online = true;
    await ana.add('Leche');
    await ana.sync.sync();
    expect(ana.sync.state.phase, ServerPhase.synced);
    await beto.sync.join((await ana.sync.createInvite())!);
    expect(await beto.products, ['Leche']);
  });

  test('signing out also tells the server', () async {
    await signIn(ana);
    final key = (await ana.savedAboutAccount)['account_key']! as String;
    final told = Stream.fromFuture(
      Future(() async {
        while (await registry.accounts.withKey(key) != null) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        return true;
      }),
    );
    await ana.account.signOut();
    expect(await told.first.timeout(const Duration(seconds: 10)), isTrue);
  });

  test('what was being asked when signing out changes nothing', () async {
    await signIn(ana);
    ana.onAnswer = (path) async {
      if (path != '/account') return;
      ana.onAnswer = null;
      await ana.account.signOut();
    };
    await ana.account.refresh();
    expect(ana.account.state.isSignedIn, isFalse);
  });

  test('without a connection it keeps what it knew', () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    ana.online = false;
    expect(await ana.account.refresh(), isFalse);
    expect(ana.account.state.homes, hasLength(1));

    ana.account = ana.newAccount();
    expect(await ana.account.refresh(), isFalse);
    expect(ana.account.state.email, _ana);
    expect(ana.account.state.homes, isNull);
  });

  test('a session that the server ended is forgotten, and says so', () async {
    for (final ask in <Future<void> Function()>[
      ana.newAccount().refresh,
      () => expectLater(
            ana.account.connectHome(_setupCode),
            refuses('session'),
          ),
      () => expectLater(ana.account.delete(), refuses('session')),
    ]) {
      await signIn(ana);
      final key = (await ana.savedAboutAccount)['account_key']! as String;
      await registry.accounts.signOut(key);
      await ask();
      expect(await ana.savedAboutAccount, isEmpty);
    }
    expect(ana.account.state.reason, 'session');
    expect(ana.sync.state.phase, ServerPhase.disconnected);
    await signIn(ana);
    expect(ana.account.state.reason, isNull);
  });

  test('deleting the account disconnects its home, and nobody loses a list',
      () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    await ana.add('Leche');
    await ana.sync.sync();
    await beto.sync.sync();

    ana.sent.clear();
    await ana.account.delete();
    // It lets go of its key by itself, without trying it once more.
    expect(ana.sent.keys, ['/account']);
    expect(ana.account.state.isSignedIn, isFalse);
    expect(ana.account.state.reason, isNull);
    // Ana knows why, so there is nothing to explain.
    expect(ana.sync.state.phase, ServerPhase.disconnected);
    expect(ana.sync.state.reason, isNull);
    await beto.sync.sync();
    expect(beto.sync.state.reason, 'key');
    expect(await ana.products, ['Leche']);
    expect(await beto.products, ['Leche']);
    expect(await Directory('${root.path}/homes').list().length, 0);

    // And it can start again.
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    await beto.add('Pan');
    await beto.sync.sync();
    await ana.sync.sync();
    expect(await ana.products, ['Leche', 'Pan']);
  });

  test('deleting the account leaves alone a home of someone else', () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    await beto.sync.join((await ana.sync.createInvite())!);
    await signIn(beto, 'beto@example.com');
    await beto.account.delete();
    expect(beto.account.state.isSignedIn, isFalse);
    await beto.sync.sync();
    expect(beto.sync.state.phase, ServerPhase.synced);
  });

  test('deleting the account works even if the answer gets lost', () async {
    await signIn(ana);
    await ana.account.connectHome(_setupCode);
    ana.losing = '/account';
    await expectLater(
      ana.account.delete(),
      throwsA(isA<SocketException>()),
    );
    expect(ana.account.state.email, _ana);
    await ana.account.delete();
    expect(ana.account.state.isSignedIn, isFalse);
    expect(ana.account.state.reason, isNull);
    expect(ana.sync.state.phase, ServerPhase.disconnected);
    expect(ana.sync.state.reason, isNull);
  });
}
