import 'dart:convert';
import 'dart:io';

import 'package:heladera_server/heladera_server.dart';
import 'package:shelf/shelf.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

const _setupCode = 'a-long-setup-code';

String _uuid(int number) =>
    '00000000-0000-4000-8000-${'$number'.padLeft(12, '0')}';

String _key(int number) => base64UrlEncode(List.filled(32, number));

/// Fails like the real database, which quotes what it was given.
class _BrokenRegistry implements Registry {
  @override
  Future<void> check() async => throw StateError('no disk');

  @override
  Future<ConnectedPhone?> phoneWithKey(String key) async =>
      throw StateError('could not look for $key');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _Answer = ({int status, Map<String, Object?> data});

void main() {
  late Directory directory;
  late String databasePath;
  late Registry registry;
  late HomeStore homes;
  late HeladeraServer server;
  late DateTime time;
  late String address;
  late List<String> log;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('server-');
    databasePath = '${directory.path}/central.sqlite';
    time = DateTime(2026);
    address = 'casa';
    log = [];
    registry = await Registry.open(
      databaseFactoryFfi,
      databasePath,
      now: () => time,
    );
    homes = HomeStore(Directory('${directory.path}/homes'), databaseFactoryFfi);
    server = HeladeraServer(
      registry,
      homes,
      setupCode: _setupCode,
      addressOf: (_) => address,
      log: log.add,
      now: () => time,
    );
  });
  tearDown(() async {
    await server.close();
    await registry.close();
    await directory.delete(recursive: true);
  });

  Future<_Answer> post(
    String path, {
    Object body = const <String, Object?>{},
    Map<String, String> headers = const {},
  }) async {
    final response = await server(
      Request(
        'POST',
        Uri.parse('http://server$path'),
        body: body is String ? body : jsonEncode(body),
        headers: headers,
      ),
    );
    return (
      status: response.statusCode,
      data: jsonDecode(await response.readAsString()) as Map<String, Object?>,
    );
  }

  Future<_Answer> createHome({
    int home = 1,
    int member = 1,
    int key = 1,
    String setupCode = _setupCode,
  }) =>
      post(
        '/homes',
        body: {
          'home_id': _uuid(home),
          'member_id': _uuid(member),
          'key': _key(key),
        },
        headers: {'X-Setup-Code': setupCode},
      );

  Future<_Answer> invite({int key = 1}) =>
      post('/invites', headers: {'Authorization': 'Bearer ${_key(key)}'});

  Future<String> inviteCode({int key = 1}) async =>
      (await invite(key: key)).data['code']! as String;

  Future<_Answer> accept(String code, {int member = 2, int key = 2}) => post(
        '/invites/accept',
        body: {'code': code, 'member_id': _uuid(member), 'key': _key(key)},
      );

  void expectRefusal(_Answer answer, int status, String reason) =>
      expect((answer.status, answer.data['error']), (status, reason));

  test('a home grows phone by phone, each with its own key', () async {
    expect((await createHome()).status, 200);
    final accepted = await accept(await inviteCode());
    expect((accepted.status, accepted.data['home_id']), (200, _uuid(1)));

    // The one who came in can invite too.
    expect(
      (await accept(await inviteCode(key: 2), member: 3, key: 3)).status,
      200,
    );
    final phone = await registry.phoneWithKey(_key(3));
    expect((phone!.homeId, phone.memberId), (_uuid(1), _uuid(3)));
  });

  test('only the setup code creates homes', () async {
    expectRefusal(await createHome(setupCode: 'guess'), 403, 'setup_code');
    expectRefusal(await createHome(setupCode: ''), 403, 'setup_code');
    expectRefusal(await invite(), 401, 'key');

    server = HeladeraServer(registry, homes, log: log.add);
    expectRefusal(await createHome(setupCode: ''), 403, 'setup_code');
  });

  test('asking again after losing an answer is fine', () async {
    await createHome();
    expect((await createHome()).status, 200);
    final code = await inviteCode();
    await accept(code);
    expect((await accept(code)).data['home_id'], _uuid(1));
    expect((await invite(key: 2)).status, 200);
  });

  test('nobody can take a home or a place that is taken', () async {
    await createHome();
    expectRefusal(await createHome(member: 9, key: 9), 409, 'home_exists');
    expectRefusal(await createHome(key: 9), 409, 'home_exists');
    expectRefusal(await createHome(member: 9), 409, 'home_exists');

    final code = await inviteCode();
    expectRefusal(await accept(code, member: 1, key: 9), 409, 'phone_exists');
    expectRefusal(await accept(code, member: 9, key: 1), 409, 'phone_exists');
    expect((await invite()).status, 200);
    expectRefusal(await invite(key: 9), 401, 'key');
  });

  test('an invite works once and for a day', () async {
    await createHome();
    final code = await inviteCode();
    time = time.add(const Duration(hours: 23));
    expect((await accept(code)).status, 200);
    expectRefusal(await accept(code, member: 3, key: 3), 410, 'invite_used');

    final late = await inviteCode();
    time = time.add(const Duration(hours: 24));
    expectRefusal(await accept(late, member: 3, key: 3), 410, 'invite_expired');
    expectRefusal(
      await accept('other', member: 3, key: 3),
      404,
      'invite_unknown',
    );
  });

  test('someone who was already in does not use up the invite', () async {
    await createHome();
    final code = await inviteCode();
    expect((await accept(code, member: 1, key: 1)).status, 200);
    expect((await accept(code)).status, 200);
  });

  test('a removed phone needs a new invite', () async {
    await createHome();
    final code = await inviteCode();
    await accept(code);
    await registry.removePhone(
      ConnectedPhone(homeId: _uuid(1), memberId: _uuid(2)),
    );

    expectRefusal(await invite(key: 2), 401, 'key');
    expectRefusal(await accept(code), 410, 'invite_used');
    expect((await invite()).status, 200);

    expect((await accept(await inviteCode(), key: 3)).status, 200);
    expect((await invite(key: 3)).status, 200);
    expectRefusal(await invite(key: 2), 401, 'key');
  });

  test('homes have a limit of phones, and removing one makes room', () async {
    await createHome();
    for (var i = 2; i <= Registry.maxPhones; i++) {
      expect((await accept(await inviteCode(), member: i, key: i)).status, 200);
    }
    final code = await inviteCode();
    expectRefusal(await accept(code, member: 99, key: 99), 403, 'home_full');
    await registry.removePhone(
      ConnectedPhone(homeId: _uuid(1), memberId: _uuid(2)),
    );
    expect((await accept(code, member: 99, key: 99)).status, 200);
  });

  test('only the latest invites of each home are kept', () async {
    await createHome();
    await createHome(home: 2, member: 5, key: 5);
    final other = await inviteCode(key: 5);
    final oldest = await inviteCode();
    final second = await inviteCode();
    for (var i = 0; i < 19; i++) {
      await inviteCode();
    }
    expectRefusal(await accept(oldest), 404, 'invite_unknown');
    expect((await accept(second)).status, 200);
    expect((await accept(other, member: 6, key: 6)).data['home_id'], _uuid(2));
  });

  test('guessing codes blocks that address for a while', () async {
    await createHome();
    final code = await inviteCode();
    for (var i = 0; i < AttemptLimiter.maxFailures; i++) {
      expect((await accept('guess $i')).status, 404);
    }
    expectRefusal(await accept(code), 429, 'too_many_attempts');
    expectRefusal(await createHome(home: 2), 429, 'too_many_attempts');
    // Those already in go on as usual, and so does everyone else.
    expect((await invite()).status, 200);
    address = 'trabajo';
    expect((await accept(code)).status, 200);

    address = 'casa';
    time = time.add(const Duration(minutes: 11));
    expect((await accept(await inviteCode(), member: 3, key: 3)).status, 200);
  });

  test('a removed phone that keeps trying does not block its home', () async {
    await createHome();
    final code = await inviteCode();
    for (var i = 0; i < AttemptLimiter.maxFailures * 2; i++) {
      expectRefusal(await invite(key: 9), 401, 'key');
    }
    expect((await accept(code)).status, 200);
  });

  test('behind a proxy, each one is who the proxy says', () async {
    server = HeladeraServer(
      registry,
      homes,
      addressOf: HeladeraServer.addressFrom('fly-client-ip'),
      log: log.add,
    );
    Future<int> guess(String from) async => (await post(
          '/invites/accept',
          body: {
            'code': 'guess',
            'member_id': _uuid(2),
            'key': _key(2),
          },
          headers: {'Fly-Client-IP': from},
        ))
            .status;
    for (var i = 0; i < AttemptLimiter.maxFailures; i++) {
      expect(await guess('1.1.1.1'), 404);
    }
    expect(await guess('1.1.1.1'), 429);
    expect(await guess('2.2.2.2'), 404);
  });

  test('says that it is fine only if it can read its disk', () async {
    Future<int> health(HeladeraServer server) async =>
        (await server(Request('GET', Uri.parse('http://server/health'))))
            .statusCode;
    expect(await health(server), 200);
    expect(await health(HeladeraServer(_BrokenRegistry(), homes, log: log.add)),
        500);
  });

  test('requests that make no sense are refused', () async {
    const headers = {'X-Setup-Code': _setupCode};
    final good = {'home_id': _uuid(1), 'member_id': _uuid(1), 'key': _key(1)};
    for (final (change, reason) in [
      ({'home_id': '../central'}, 'home_id'),
      ({'home_id': null}, 'home_id'),
      ({'member_id': 7}, 'member_id'),
      ({'key': 'short'}, 'key'),
      (
        {
          'key': base64UrlEncode([1, 2, 3]),
        },
        'key',
      ),
      ({'key': null}, 'key'),
    ]) {
      expectRefusal(
        await post('/homes', body: {...good, ...change}, headers: headers),
        400,
        reason,
      );
    }
    for (final body in ['', '[]', '{']) {
      expectRefusal(
        await post('/homes', body: body, headers: headers),
        400,
        'body',
      );
    }
    expectRefusal(
      await post('/homes', body: '"${'x' * 5000}"', headers: headers),
      413,
      'too_large',
    );
    expectRefusal(await post('/invites/accept'), 400, 'code');
    expectRefusal(await post('/other'), 404, 'not_found');
    expect((await post('/homes', body: good, headers: headers)).status, 200);
  });

  test('keys and codes are nowhere in the files or the log', () async {
    await createHome();
    final code = await inviteCode();
    await accept(code);
    await createHome(setupCode: 'guess');
    server = HeladeraServer(_BrokenRegistry(), homes, log: log.add);
    expectRefusal(await invite(), 500, 'internal');

    final files = [
      for (final file in directory.listSync().whereType<File>())
        latin1.decode(file.readAsBytesSync()),
    ].join();
    // It is the right file and the right log.
    expect(files, contains(_uuid(1)));
    expect(log, contains('POST /invites/accept 200'));
    expect(log.join('\n'), contains('StateError'));
    for (final secret in [_key(1), _key(2), code, _setupCode]) {
      expect(files, isNot(contains(secret)));
      expect(log.join('\n'), isNot(contains(secret)));
    }
  });

  test('when a phone was last seen is known to the hour', () async {
    await createHome();
    final start = time;
    Future<Duration> seenAfter(Duration wait) async {
      time = start.add(wait);
      await invite();
      await registry.close();
      final database = await databaseFactoryFfi.openDatabase(
        databasePath,
        options: OpenDatabaseOptions(version: 1),
      );
      final phone = (await database.query('phone')).single;
      await database.close();
      registry = await Registry.open(
        databaseFactoryFfi,
        databasePath,
        now: () => time,
      );
      server = HeladeraServer(registry, homes, log: log.add, now: () => time);
      return DateTime.fromMillisecondsSinceEpoch(phone['last_seen_at']! as int)
          .difference(start);
    }

    expect(await seenAfter(const Duration(minutes: 59)), Duration.zero);
    expect(
      await seenAfter(const Duration(minutes: 61)),
      const Duration(minutes: 61),
    );
  });

  test('everything is still there after restarting', () async {
    await createHome();
    final code = await inviteCode();
    await registry.close();
    registry = await Registry.open(
      databaseFactoryFfi,
      databasePath,
      now: () => time,
    );
    server = HeladeraServer(registry, homes, log: log.add);
    expect((await invite()).status, 200);
    expect((await accept(code)).status, 200);
  });
}
