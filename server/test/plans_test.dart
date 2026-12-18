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
  late DateTime now;
  late ServerAccount ana;

  final send = sendTo(() => server);
  String path() => '${directory.path}/central.sqlite';

  Future<void> open() async {
    registry = await Registry.open(databaseFactoryFfi, path(), now: () => now);
    server = HeladeraServer(
      registry,
      homes,
      emails: mailbox,
      setupCode: _setupCode,
      log: (_) {},
      now: () => now,
    );
  }

  Future<ServerAccount> signIn(int number) async {
    final email = 'person$number@example.com';
    await ServerAccount.requestCode(send, email);
    final account = ServerAccount(send: send, key: _key(number));
    await account.signIn(email: email, code: mailbox.lastCode);
    return account;
  }

  ServerSyncPeer phone(int number) =>
      ServerSyncPeer(send: send, key: _key(100 + number));

  /// The home and its first phone have the same number.
  Future<void> createHome(int number, {String? code, int? owner = 1}) =>
      phone(number).createHome(
        homeId: _uuid(number),
        memberId: _uuid(100 + number),
        setupCode: code,
        owner: owner == null
            ? null
            : HomeOwner(
                session: _key(owner),
                name: 'Casa $number',
                wifiSecret: _key(200),
              ),
      );

  Future<String> accountId(int number) async =>
      (await registry.accounts.withKey(_key(number)))!.id;

  /// What the phone says is the time has to go with the one of the server.
  Future<int> sync(int number) async => (await send(
        'GET',
        '/sync',
        headers: {
          'Authorization': 'Bearer ${_key(100 + number)}',
          'X-Protocol': '$syncProtocolVersion',
          'X-Time': '${now.millisecondsSinceEpoch}',
        },
        body: const [],
      ))
          .status;

  Matcher refuses(int status, String reason) => throwsA(
        isA<ServerRefusal>()
            .having((refusal) => refusal.status, 'status', status)
            .having((refusal) => refusal.reason, 'reason', reason),
      );

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('plans-');
    // To the millisecond, as it is saved.
    now = DateTime.fromMillisecondsSinceEpoch(
      DateTime.now().millisecondsSinceEpoch,
    );
    mailbox = _Mailbox();
    homes = HomeStore(Directory('${directory.path}/homes'), databaseFactoryFfi);
    await open();
    ana = await signIn(1);
  });
  tearDown(() async {
    await server.close();
    await homes.close();
    await registry.close();
    await directory.delete(recursive: true);
  });

  test('the setup code gives a plan without an end, and is asked once',
      () async {
    expect((await ana.read()).plan, isNull);
    await expectLater(createHome(1), refuses(402, 'plan_needed'));
    await expectLater(
      createHome(1, code: 'wrong'),
      refuses(403, 'setup_code'),
    );
    expect((await ana.read()).plan, isNull);

    await createHome(1, code: _setupCode);
    final plan = (await ana.read()).plan!;
    expect((plan.kind, plan.state), ('gift', ServerPlanState.active));
    expect((plan.until, plan.graceUntil), (null, null));
    await createHome(2);
    expect((await ana.read()).homes, hasLength(2));

    now = now.add(const Duration(days: 3650));
    expect(await sync(1), 200);
  });

  test('who pays needs no code', () async {
    final end = DateTime(now.year + 1);
    await registry.plans.save(await accountId(1), PlanKind.year, until: end);
    await createHome(1);
    final plan = (await ana.read()).plan!;
    expect((plan.kind, plan.until), ('year', end));
    expect(plan.graceUntil, end.add(Plans.grace));
    // Nor does the code change what is paid.
    await createHome(2, code: _setupCode);
    expect((await ana.read()).plan!.kind, 'year');
  });

  test('when it ends there are some days, and then the home stops', () async {
    final end = now.add(const Duration(days: 30));
    await registry.plans.save(await accountId(1), PlanKind.month, until: end);
    await createHome(1);
    // Someone else in the home, who has no account.
    final code = await phone(1).createInvite();
    await phone(2).acceptInvite(code: code, memberId: _uuid(102));
    // And another home, that is of nobody.
    await createHome(3, code: _setupCode, owner: null);

    Future<void> expectAt(
      DateTime time,
      ServerPlanState state,
      int status,
    ) async {
      now = time;
      expect((await ana.read()).plan!.state, state);
      expect([await sync(1), await sync(2)], [status, status]);
      expect(await sync(3), 200);
    }

    const instant = Duration(milliseconds: 1);
    await expectAt(end.subtract(instant), ServerPlanState.active, 200);
    await expectAt(end, ServerPlanState.grace, 200);
    final last = end.add(Plans.grace);
    await expectAt(last.subtract(instant), ServerPlanState.grace, 200);
    await expectAt(last, ServerPlanState.ended, 402);

    // It can't make more, but it can still manage what it has.
    await expectLater(createHome(4), refuses(402, 'plan_needed'));
    expect((await ana.returnTo(_uuid(1))).name, 'Casa 1');
    await ana.removeFromHome(_uuid(1), _uuid(102));

    // Paying again is enough.
    await registry.plans.save(
      await accountId(1),
      PlanKind.month,
      until: now.add(const Duration(days: 30)),
    );
    expect(await sync(1), 200);
  });

  test('private lists stop being saved, and can always be brought back',
      () async {
    final lists = Uint8List.fromList(utf8.encode('locked'));
    final end = now.add(const Duration(days: 7));
    await registry.plans.save(await accountId(1), PlanKind.trial, until: end);
    // Without any home.
    final saved =
        await ana.writeVault(base: null, data: lists, drawings: const []);
    await registry.plans.save(
      await accountId(1),
      PlanKind.trial,
      until: now.subtract(Plans.grace),
    );
    await expectLater(
      ana.writeVault(base: saved.version, data: lists, drawings: const []),
      refuses(402, 'vault_not_covered'),
    );
    expect((await ana.readVault()).data, lists);
    await ana.eraseVault();
  });

  test('a home of nobody brings a plan to who puts it in their name',
      () async {
    await createHome(1, code: _setupCode, owner: null);
    final owner = HomeOwner(
      session: _key(1),
      name: 'Casa',
      wifiSecret: _key(200),
    );
    await phone(1).linkHome(owner);
    expect((await ana.read()).plan!.kind, 'gift');

    // But only once: a plan that ended isn't renewed like that.
    await registry.plans.save(await accountId(1), PlanKind.month, until: now);
    now = now.add(Plans.grace);
    await phone(1).linkHome(owner);
    expect((await ana.read()).plan!.state, ServerPlanState.ended);
    // With the code, it is.
    await createHome(1, code: _setupCode);
    expect((await ana.read()).plan!.kind, 'gift');
  });

  test('the accounts from before plans keep what they had', () async {
    await signIn(2);
    await createHome(1, code: _setupCode);
    await server.close();
    await registry.close();
    // As the version before left it.
    final old = await databaseFactoryFfi.openDatabase(
      path(),
      options: OpenDatabaseOptions(version: 5),
    );
    await old.execute('ALTER TABLE account DROP COLUMN plan');
    await old.execute('ALTER TABLE account DROP COLUMN plan_until');
    await old.execute('PRAGMA user_version = 4');
    await old.close();

    await open();
    expect((await ana.read()).plan!.kind, 'gift');
    expect(await sync(1), 200);
    // Without a home, it never had the code.
    final other = ServerAccount(send: send, key: _key(2));
    expect((await other.read()).plan, isNull);
  });
}
