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

/// Says what a test tells it to.
class _Store implements Store {
  final Map<String, StorePurchase Function()> purchases = {};
  final List<String> checked = [];
  final List<String> accepted = [];
  bool works = true;
  bool accepts = true;

  void sell(
    String token,
    String? tag, {
    PlanKind kind = PlanKind.month,
    DateTime? until,
    bool renews = true,
  }) =>
      purchases[token] = () => StorePurchase(
            tag: tag,
            kind: kind,
            until: until,
            renews: renews,
            isAccepted: accepted.contains(token),
          );

  @override
  Future<StorePurchase?> check(String token) async {
    checked.add(token);
    if (!works) throw const HttpException('closed');
    return purchases[token]?.call();
  }

  @override
  Future<void> accept(String token) async {
    if (!accepts) throw const HttpException('closed');
    accepted.add(token);
  }
}

void main() {
  late _Store store;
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
    registry = await Registry.open(
      databaseFactoryFfi,
      path(),
      now: () => now,
      store: store,
    );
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
    store = _Store();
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

  group('buying', () {
    late String tag;
    late DateTime end;
    const month = Duration(days: 30);

    setUp(() async {
      tag = (await ana.read()).storeTag!;
      end = now.add(month);
    });

    test('gives a plan, and only then accepts it', () async {
      store.sell('one', tag, until: end);
      await ana.buy('one');
      var plan = (await ana.read()).plan!;
      expect((plan.kind, plan.until, plan.renews), ('month', end, true));
      expect(store.accepted, ['one']);
      await createHome(1);
      // Saying it again does no harm, as when the answer gets lost.
      await ana.buy('one');
      plan = (await ana.read()).plan!;
      expect(plan.until, end);
      expect(store.accepted, ['one']);
      // The store doesn't know who it is.
      expect(tag, isNot(contains('person1')));
      expect(tag, hasLength(64));
      expect(tag, isNot(await accountId(1)));
    });

    test('what is refused is not accepted, so the money goes back', () async {
      await signIn(2);
      store
        ..sell('of someone else', Plans.tagOf(await accountId(2)), until: end)
        ..sell('of nobody', null, until: end)
        ..sell('on its way', tag)
        ..sell('old', tag, until: now.subtract(Plans.grace));
      for (final (token, status, reason) in [
        ('made up', 403, 'purchase_unknown'),
        ('of someone else', 403, 'purchase_taken'),
        ('of nobody', 403, 'purchase_taken'),
        ('on its way', 409, 'purchase_pending'),
        ('old', 403, 'purchase_ended'),
      ]) {
        await expectLater(ana.buy(token), refuses(status, reason));
      }
      store.works = false;
      await expectLater(ana.buy('x'), refuses(503, 'store_unavailable'));
      store.works = true;
      expect((await ana.read()).plan, isNull);
      expect(store.accepted, isEmpty);

      // Nobody pays for what they have for ever.
      await createHome(1, code: _setupCode);
      store.sell('one', tag, until: end);
      await expectLater(ana.buy('one'), refuses(409, 'plan_is_gift'));
      expect((await ana.read()).plan!.kind, 'gift');
      expect(store.accepted, isEmpty);
    });

    test('a renewal is found out by itself, without asking all the time',
        () async {
      store.sell('one', tag, until: end);
      await ana.buy('one');
      await createHome(1);
      store.checked.clear();
      for (var i = 0; i < 3; i++) {
        expect(await sync(1), 200);
      }
      expect(store.checked, isEmpty);

      final next = end.add(month);
      store.sell('one', tag, until: next);
      // Any phone of the home is enough, even if the owner never opens the app.
      now = end.add(Plans.grace);
      expect(await sync(1), 200);
      expect(store.checked, ['one']);
      expect((await ana.read()).plan!.until, next);
      expect(store.checked, ['one']);
    });

    test('a cancellation and a refund too', () async {
      store.sell('one', tag, until: end);
      await ana.buy('one');
      await createHome(1);
      store.sell('one', tag, until: end, renews: false);
      now = now.add(const Duration(days: 1));
      expect((await ana.read()).plan!.renews, isFalse);
      expect((await ana.read()).plan!.state, ServerPlanState.active);

      // Given back: the store says that it ended now.
      store.sell('one', tag, until: now, renews: false);
      now = now.add(const Duration(days: 1));
      expect((await ana.read()).plan!.state, ServerPlanState.grace);
      now = now.add(Plans.grace);
      expect(await sync(1), 402);
      // Since it ended, it asks more often.
      store
        ..checked.clear()
        ..sell('one', tag, until: now.add(month));
      now = now.add(const Duration(minutes: 59));
      expect(await sync(1), 402);
      expect(store.checked, isEmpty);
      now = now.add(const Duration(minutes: 1));
      expect(await sync(1), 200);
    });

    test('a store that fails, or forgets, takes nothing away', () async {
      store.sell('one', tag, until: end);
      await ana.buy('one');
      await createHome(1);
      store.works = false;
      now = now.add(const Duration(days: 2));
      expect(await sync(1), 200);
      store
        ..works = true
        ..purchases.clear();
      now = now.add(const Duration(days: 2));
      expect(await sync(1), 200);
      expect((await ana.read()).plan!.until, end);
      // Until it really ends.
      now = end.add(Plans.grace);
      expect(await sync(1), 402);
    });

    test('if it could not be accepted, it is tried again', () async {
      store
        ..accepts = false
        ..sell('one', tag, until: end);
      await ana.buy('one');
      expect((await ana.read()).plan!.kind, 'month');
      store.accepts = true;
      await ana.read();
      expect(store.accepted, ['one']);
      store.sell('one', tag, until: end);
      store.checked.clear();
      await ana.read();
      expect(store.checked, isEmpty);
    });

    test('changing from a month to a year keeps the one that lasts', () async {
      store
        ..sell('month', tag, until: end)
        ..sell('year', tag, kind: PlanKind.year, until: now.add(month * 12));
      await ana.buy('month');
      await ana.buy('year');
      expect((await ana.read()).plan!.kind, 'year');
      // The phone may say the old one again.
      await ana.buy('month');
      expect((await ana.read()).plan!.kind, 'year');
    });

    test('what is changed by hand no longer asks the store', () async {
      store.sell('one', tag, until: end);
      await ana.buy('one');
      await registry.plans.save(await accountId(1), PlanKind.gift);
      store.checked.clear();
      now = now.add(const Duration(days: 60));
      final plan = (await ana.read()).plan!;
      expect((plan.kind, plan.renews), ('gift', null));
      expect(store.checked, isEmpty);
    });
  });

  test('the accounts from before plans keep what they had', () async {
    await signIn(2);
    await createHome(1, code: _setupCode);
    await server.close();
    await registry.close();
    // As the version before left it.
    final old = await databaseFactoryFfi.openDatabase(
      path(),
      options: OpenDatabaseOptions(version: 6),
    );
    await old.execute('ALTER TABLE account DROP COLUMN plan');
    for (final column in [
      'plan_until',
      'plan_renews',
      'plan_checked_at',
      'purchase_token',
    ]) {
      await old.execute('ALTER TABLE account DROP COLUMN $column');
    }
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
