import 'dart:convert';
import 'dart:io';

import 'package:heladera_server/heladera_server.dart';
import 'package:heladera_server/testing.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

import 'pretend_phone.dart';

const _setupCode = 'a-long-setup-code';
const _ana = 'ana@example.com';

String _uuid(int number) =>
    '00000000-0000-4000-8000-${'$number'.padLeft(12, '0')}';

String _key(int number) => base64UrlEncode(List.filled(32, number));

typedef _Answer = ({int status, Map<String, Object?> data});

/// Keeps the emails instead of sending them.
class _Mailbox implements EmailSender {
  final List<(String, String)> sent = [];
  bool works = true;

  @override
  Future<void> sendCode(String email, String code) async {
    if (!works) throw HttpException('could not write to $email');
    sent.add((email, code));
  }

  String get lastCode => sent.last.$2;
}

void main() {
  late Directory directory;
  late Registry registry;
  late HomeStore homes;
  late News news;
  late _Mailbox mailbox;
  late HeladeraServer server;
  late Duration ahead;
  late String address;
  late List<String> log;

  DateTime now() => DateTime.now().add(ahead);

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('accounts-');
    ahead = Duration.zero;
    address = 'casa';
    log = [];
    mailbox = _Mailbox();
    registry = await Registry.open(
      databaseFactoryFfi,
      '${directory.path}/central.sqlite',
      now: now,
    );
    homes = HomeStore(Directory('${directory.path}/homes'), databaseFactoryFfi);
    news = News();
    server = HeladeraServer(
      registry,
      homes,
      news: news,
      emails: mailbox,
      setupCode: _setupCode,
      addressOf: (_) => address,
      log: log.add,
      now: now,
    );
  });
  tearDown(() async {
    await server.close();
    await homes.close();
    await registry.close();
    await directory.delete(recursive: true);
  });

  Future<_Answer> ask(
    String method,
    String path, {
    Map<String, Object?> data = const {},
    Map<String, String> headers = const {},
  }) async {
    final answer = await sendTo(() => server)(
      method,
      path,
      headers: headers,
      body: utf8.encode(jsonEncode(data)),
    );
    return (
      status: answer.status,
      data: jsonDecode(utf8.decode(answer.body)) as Map<String, Object?>,
    );
  }

  Future<_Answer> askCode([String email = _ana]) =>
      ask('POST', '/account/code', data: {'email': email});

  Future<_Answer> enter(String code, {String email = _ana, int key = 1}) => ask(
        'POST',
        '/account/sign-in',
        data: {'email': email, 'code': code, 'key': _key(key)},
      );

  Map<String, String> session(int key) => {'X-Session': _key(key)};

  /// Signs in with the email, on a phone with its own session key.
  Future<void> signIn({String email = _ana, int key = 1}) async {
    ahead += Accounts.betweenCodes;
    expect((await askCode(email)).status, 200);
    expect(
      (await enter(mailbox.lastCode, email: email, key: key)).status,
      200,
    );
  }

  Future<_Answer> createHome(int number, {int? session}) => ask(
        'POST',
        '/homes',
        data: {
          'home_id': _uuid(number),
          'member_id': _uuid(100 + number),
          'key': _key(100 + number),
          if (session != null) ...{
            'name': 'Casa $number',
            'wifi_secret': _key(200),
          },
        },
        headers: {
          'X-Setup-Code': _setupCode,
          if (session != null) 'X-Session': _key(session),
        },
      );

  Future<_Answer> linkHome(int number, {required int session}) => ask(
        'POST',
        '/homes/link',
        data: {'name': 'Casa $number', 'wifi_secret': _key(200)},
        headers: {
          'Authorization': 'Bearer ${_key(100 + number)}',
          'X-Session': _key(session),
        },
      );

  Future<List<Object?>> homeNames(int key) async => [
        for (final home in (await ask(
          'GET',
          '/account',
          headers: session(key),
        ))
            .data['homes']! as List)
          (home as Map)['name'],
      ];

  void expectRefusal(_Answer answer, int status, String reason) =>
      expect((answer.status, answer.data['error']), (status, reason));

  test('signing in with a code creates the account the first time', () async {
    expect((await askCode(' Ana@Example.com ')).status, 200);
    final (to, code) = mailbox.sent.single;
    expect(to, _ana);
    expect(code, matches(r'^\d{6}$'));
    // As some people paste it.
    final entered = await enter('${code.substring(0, 3)} ${code.substring(3)}');
    expect((entered.status, entered.data['email']), (200, _ana));

    final account = await ask('GET', '/account', headers: session(1));
    expect(account.data, {
      'email': _ana,
      'has_vault': false,
      'plan': null,
      'store_tag': null,
      'homes': <Object?>[],
    });

    // On another phone it is the same account.
    await createHome(1, session: 1);
    await signIn(key: 2);
    expect(await homeNames(2), ['Casa 1']);
  });

  test('losing the answer is fine, but a code is for one phone', () async {
    await askCode();
    final code = mailbox.lastCode;
    await enter(code);
    expect((await enter(code)).status, 200);
    expectRefusal(await enter(code, key: 2), 403, 'sign_in_code');
    // A session is not for someone else's account either.
    await askCode('beto@example.com');
    expectRefusal(
      await enter(mailbox.lastCode, email: 'beto@example.com'),
      409,
      'session_exists',
    );
  });

  test('a code lasts ten minutes, and only the last one works', () async {
    await askCode();
    final first = mailbox.lastCode;
    expectRefusal(await askCode(), 429, 'code_wait');
    ahead = const Duration(minutes: 1);
    await askCode();
    final second = mailbox.lastCode;
    if (first != second) {
      expectRefusal(await enter(first), 403, 'sign_in_code');
    }
    ahead = const Duration(minutes: 11);
    expectRefusal(await enter(second), 403, 'sign_in_code');
    await askCode();
    ahead += const Duration(minutes: 9);
    expect((await enter(mailbox.lastCode)).status, 200);
  });

  test('a code can be tried five times', () async {
    await askCode();
    final right = mailbox.lastCode;
    final wrong = right == '000000' ? '111111' : '000000';
    for (var i = 0; i < Accounts.maxTries; i++) {
      expectRefusal(await enter(wrong), 403, 'sign_in_code');
    }
    expectRefusal(await enter(right), 403, 'sign_in_code');
  });

  test('guessing from many emails blocks that address', () async {
    for (var i = 0; i < AttemptLimiter.maxFailures; i++) {
      await enter('000000', email: '$i@example.com');
    }
    await askCode();
    expectRefusal(await enter(mailbox.lastCode), 429, 'too_many_attempts');
    address = 'trabajo';
    expect((await enter(mailbox.lastCode)).status, 200);
  });

  test('nobody gets too many emails, nor can anyone send too many', () async {
    for (var i = 0; i < Accounts.maxCodesPerDay; i++) {
      expect((await askCode()).status, 200);
      ahead += const Duration(minutes: 20);
    }
    expectRefusal(await askCode(), 429, 'too_many_codes');
    ahead += const Duration(hours: 24);
    expect((await askCode()).status, 200);

    ahead += const Duration(hours: 1);
    final before = mailbox.sent.length;
    for (var i = 0; i < 50; i++) {
      await askCode('$i@example.com');
    }
    expect(mailbox.sent.length - before, AttemptLimiter.maxFailures);
  });

  test('never says whether an account exists', () async {
    await signIn();
    ahead += const Duration(hours: 1);
    final answers = [
      for (final email in [_ana, 'nobody@example.com'])
        [await askCode(email), await enter('x', email: email, key: 9)],
    ];
    expect('${answers.first}', '${answers.last}');
    // Not even without asking for a code first.
    expectRefusal(
      await enter('000000', email: 'other@example.com', key: 9),
      403,
      'sign_in_code',
    );
  });

  test('an email that could not be sent can be asked again at once', () async {
    mailbox.works = false;
    expectRefusal(await askCode(), 503, 'email_service');
    mailbox.works = true;
    expect((await askCode()).status, 200);
    expect((await enter(mailbox.lastCode)).status, 200);

    // Without a way to send them, the rest of the server still works.
    server =
        HeladeraServer(registry, homes, setupCode: _setupCode, log: log.add);
    expectRefusal(await askCode('beto@example.com'), 503, 'email_service');
    expect((await createHome(1)).status, 200);
  });

  test('strange emails are refused', () async {
    for (final email in [
      '',
      'ana',
      'ana@example',
      'ana@@example.com',
      'ana@example.com, beto@example.com',
      'ana@example.com\nBcc: beto@example.com',
      '${'a' * 250}@example.com',
    ]) {
      expectRefusal(await askCode(email), 400, 'email');
    }
    expect(mailbox.sent, isEmpty);
  });

  test('a home belongs to whoever connected it', () async {
    await signIn();
    await signIn(email: 'beto@example.com', key: 2);
    expect((await createHome(1, session: 1)).status, 200);
    // Again, as if the answer got lost.
    expect((await createHome(1, session: 1)).status, 200);
    expect(await homeNames(1), ['Casa 1']);
    expect(await homeNames(2), isEmpty);
    expectRefusal(await linkHome(1, session: 2), 409, 'home_owned');
    expectRefusal(await createHome(2, session: 9), 401, 'session');
  });

  test('an account can go back to its homes, and only to them', () async {
    Future<_Answer> goBack(int number, {required int session}) => ask(
          'POST',
          '/homes/return',
          data: {'home_id': _uuid(number)},
          headers: {'X-Session': _key(session)},
        );
    Future<_Answer> accept(Object? code, int phone) => ask(
          'POST',
          '/invites/accept',
          data: {
            'code': code,
            'member_id': _uuid(phone),
            'key': _key(phone),
          },
        );

    await signIn();
    await signIn(email: 'beto@example.com', key: 2);
    await createHome(1, session: 1);
    await createHome(3);
    final home = await goBack(1, session: 1);
    expect(
      (home.status, home.data['name'], home.data['wifi_secret']),
      (200, 'Casa 1', _key(200)),
    );
    expect((await accept(home.data['code'], 50)).data['home_id'], _uuid(1));
    // It is one more phone, and its code was only for it.
    expectRefusal(await accept(home.data['code'], 51), 410, 'invite_used');
    expect(
      (await ask('GET', '/account', headers: session(1))).data['homes'],
      [containsPair('phones', 2)],
    );

    expectRefusal(await goBack(1, session: 2), 404, 'home_unknown');
    expectRefusal(await goBack(2, session: 1), 404, 'home_unknown');
    expectRefusal(await goBack(3, session: 1), 404, 'home_unknown');
    expectRefusal(await goBack(1, session: 9), 401, 'session');
  });

  group('removing a phone', () {
    Future<_Answer> sync(int phone) => ask(
          'GET',
          '/sync',
          headers: {
            'Authorization': 'Bearer ${_key(phone)}',
            'X-Protocol': '$syncProtocolVersion',
            'X-Time': '${now().millisecondsSinceEpoch}',
          },
        );
    Future<_Answer> remove(int member, {required int session, int home = 1}) =>
        ask(
          'POST',
          '/homes/remove',
          data: {'home_id': _uuid(home), 'member_id': _uuid(member)},
          headers: {'X-Session': _key(session)},
        );
    Future<String> invite() async => (await ask(
          'POST',
          '/invites',
          headers: {'Authorization': 'Bearer ${_key(101)}'},
        ))
            .data['code']! as String;
    Future<_Answer> accept(String code, int phone, {int? key}) => ask(
          'POST',
          '/invites/accept',
          data: {
            'code': code,
            'member_id': _uuid(phone),
            'key': _key(key ?? phone),
          },
        );

    /// Ana's home, with the phones 101, 50 and 51.
    setUp(() async {
      await signIn();
      await createHome(1, session: 1);
      for (final phone in [50, 51]) {
        expect((await accept(await invite(), phone)).status, 200);
      }
    });

    test('leaves it out, and changes the wifi secret for the rest', () async {
      expect((await sync(51)).data['wifi_secret'], _key(200));
      final unused = await invite();
      expect((await remove(50, session: 1)).status, 200);

      expectRefusal(await sync(50), 401, 'key');
      final secret = (await sync(51)).data['wifi_secret']! as String;
      expect(secret, isNot(_key(200)));
      expect(base64Url.decode(secret), hasLength(32));
      expect((await sync(101)).data['wifi_secret'], secret);
      // Whoever was removed may have kept one.
      expectRefusal(await accept(unused, 50), 404, 'invite_unknown');
      // Going back to the home brings the new one, and linking it again with an
      // old one changes nothing.
      expect((await linkHome(1, session: 1)).status, 200);
      expect((await createHome(1, session: 1)).status, 200);
      final returned = await ask(
        'POST',
        '/homes/return',
        data: {'home_id': _uuid(1)},
        headers: {'X-Session': _key(1)},
      );
      expect(returned.data['wifi_secret'], secret);

      // With a new invite it can come back, but not with the key it had.
      final code = await invite();
      expectRefusal(await accept(code, 50), 409, 'phone_exists');
      expect((await accept(code, 50, key: 60)).status, 200);
    });

    test('only the owner can, in their own home', () async {
      await signIn(email: 'beto@example.com', key: 2);
      await createHome(2, session: 2);
      expectRefusal(await remove(50, session: 2), 404, 'home_unknown');
      expectRefusal(await remove(50, session: 9), 401, 'session');
      expectRefusal(await remove(50, session: 1, home: 2), 404, 'home_unknown');
      expect((await sync(50)).status, 200);
      expect((await sync(50)).data['wifi_secret'], _key(200));
    });

    test('ends the account of the owner on it, and only there', () async {
      await signIn(key: 3);
      await signIn(email: 'beto@example.com', key: 4);
      Future<int> open(int session, {int? phone}) async => (await ask(
            'GET',
            '/account',
            headers: {
              'X-Session': _key(session),
              if (phone != null) 'Authorization': 'Bearer ${_key(phone)}',
            },
          ))
              .status;
      expect(await open(1, phone: 101), 200);
      expect(await open(3, phone: 50), 200);
      // The account of someone else is not the owner's business.
      expect(await open(4, phone: 50), 200);
      // An old key doesn't matter.
      expect(await open(1, phone: 99), 200);

      await remove(50, session: 1);
      expect(await open(3), 401);
      expect(await open(1), 200);
      expect(await open(4), 200);
    });

    test('stops telling it the news, and tells the rest', () async {
      final heard = {50: <bool>[], 51: <bool>[]};
      final ended = <int>[];
      for (final phone in [50, 51]) {
        ServerSyncPeer(send: sendTo(() => server), key: _key(phone))
            .news(openTo(() => server))
            .listen(heard[phone]!.add, onDone: () => ended.add(phone));
      }
      await pumpEventQueue();
      expect(news.listenerCount, 2);
      await remove(50, session: 1);
      await pumpEventQueue();
      expect(ended, [50]);
      expect(heard[50], isNot(contains(true)));
      expect(heard[51], contains(true));
      expect(news.listenerCount, 1);
    });

    test('asking twice, or for someone who was only on wifi, is fine',
        () async {
      expect((await remove(50, session: 1)).status, 200);
      expect((await remove(50, session: 1)).status, 200);
      expect((await remove(77, session: 1)).status, 200);
      expect((await sync(51)).status, 200);
    });
  });

  test('the phones of a home know whether it has an owner', () async {
    await signIn();
    await createHome(1);
    Future<Object?> hasOwner() async => (await ask(
          'GET',
          '/sync',
          headers: {
            'Authorization': 'Bearer ${_key(101)}',
            'X-Protocol': '$syncProtocolVersion',
            'X-Time': '${now().millisecondsSinceEpoch}',
          },
        ))
            .data['has_owner'];
    expect(await hasOwner(), isFalse);
    await linkHome(1, session: 1);
    expect(await hasOwner(), isTrue);
  });

  test('a home from before accounts can be linked, once', () async {
    await signIn();
    await signIn(email: 'beto@example.com', key: 2);
    expect((await createHome(1)).status, 200);
    expect((await linkHome(1, session: 1)).status, 200);
    expect((await linkHome(1, session: 1)).status, 200);
    expect(await homeNames(1), ['Casa 1']);
    expectRefusal(await linkHome(1, session: 2), 409, 'home_owned');
    // Being signed in is not enough: it has to be a phone of the home.
    expectRefusal(await linkHome(3, session: 1), 401, 'key');
  });

  test('an account has up to five homes', () async {
    await signIn();
    for (var i = 1; i <= Accounts.maxHomes; i++) {
      expect((await createHome(i, session: 1)).status, 200);
    }
    expectRefusal(await createHome(6, session: 1), 403, 'too_many_homes');
    // Nothing was left halfway, so it still works without an account.
    expect((await createHome(6)).status, 200);
    expectRefusal(await linkHome(6, session: 1), 403, 'too_many_homes');
    expect((await linkHome(5, session: 1)).status, 200);
  });

  test('signing out is for one phone, and the home goes on', () async {
    await signIn();
    await signIn(key: 2);
    await createHome(1, session: 1);
    expect(
      (await ask('POST', '/account/sign-out', headers: session(1))).status,
      200,
    );
    expectRefusal(
      await ask('GET', '/account', headers: session(1)),
      401,
      'session',
    );
    expect(await homeNames(2), ['Casa 1']);
    final invite = await ask(
      'POST',
      '/invites',
      headers: {'Authorization': 'Bearer ${_key(101)}'},
    );
    expect(invite.status, 200);
  });

  test('only the latest sessions of an account are kept', () async {
    for (var i = 1; i <= 21; i++) {
      ahead += const Duration(hours: 3);
      await signIn(key: i);
    }
    expectRefusal(
      await ask('GET', '/account', headers: session(1)),
      401,
      'session',
    );
    for (final key in [2, 21]) {
      expect(
        (await ask('GET', '/account', headers: session(key))).status,
        200,
      );
    }
  });

  group('deleting the account', () {
    Future<PretendPhone> phone(int home, int member, String name) async {
      final phone = await PretendPhone.inHome(
        _uuid(home),
        Directory('${directory.path}/$name'),
        databaseFactoryFfi,
        sendTo(() => server),
        memberId: _uuid(member),
        name: name,
      );
      addTearDown(phone.database.database.close);
      return phone;
    }

    test('erases its homes from the server, and nothing else', () async {
      await signIn();
      final ana = await phone(1, 1, 'Ana');
      final beto = await phone(1, 2, 'Beto');
      final eva = await phone(2, 3, 'Eva');
      await ana.createHome(_setupCode);
      await beto.accept(await ana.invite());
      await eva.createHome(_setupCode);
      await ask(
        'POST',
        '/homes/link',
        data: {'name': 'Casa', 'wifi_secret': _key(200)},
        headers: {'Authorization': 'Bearer ${ana.key}', ...session(1)},
      );
      await ana.save('milk', 'Leche', at: 1);
      await eva.save('wine', 'Vino', at: 1);
      for (final phone in [ana, beto, eva]) {
        await phone.sync();
      }
      var ended = false;
      final listening = beto.peer
          .news(openTo(() => server))
          .listen(null, onDone: () => ended = true);
      addTearDown(listening.cancel);
      final folder = Directory('${directory.path}/homes');
      expect(folder.listSync(), hasLength(2));

      expect(
        (await ask('DELETE', '/account', headers: session(1))).status,
        200,
      );
      expect(folder.listSync(), hasLength(1));
      await pumpEventQueue();
      expect(ended, isTrue);
      for (final phone in [ana, beto]) {
        await expectLater(
          phone.sync(),
          throwsA(
            isA<ServerRefusal>()
                .having((refusal) => refusal.reason, 'reason', 'key'),
          ),
        );
        // What they have stays with them.
        expect((await phone.products).keys, ['Leche']);
      }
      await eva.sync();

      // It is as if it had never been there.
      expectRefusal(
        await ask('GET', '/account', headers: session(1)),
        401,
        'session',
      );
      final files = [
        for (final file in directory.listSync().whereType<File>())
          latin1.decode(file.readAsBytesSync()),
      ].join();
      expect(files, contains(_uuid(2)));
      await signIn(key: 5);
      expect(await homeNames(5), isEmpty);
      // And the home can be connected again.
      expect((await createHome(1, session: 5)).status, 200);
    });

    test('waits for a sync that is halfway', () async {
      await signIn();
      await createHome(1, session: 1);
      var finished = false;
      final syncing = homes.use(_uuid(1), (home) async {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await home.negotiate('x', {
          'since': 0,
          'changes': <Object?>[],
          'image_hashes': <Object?>[],
        });
        finished = true;
      });
      await pumpEventQueue();
      await ask('DELETE', '/account', headers: session(1));
      expect(finished, isTrue);
      await syncing;
      expect(Directory('${directory.path}/homes').listSync(), isEmpty);
    });
  });

  test('the homes from before accounts are still there after updating',
      () async {
    final path = '${directory.path}/old.sqlite';
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          for (final table in [
            'home (id TEXT PRIMARY KEY, created_at INTEGER NOT NULL)',
            'phone (home_id TEXT NOT NULL REFERENCES home(id), '
                'member_id TEXT NOT NULL, key_hash TEXT NOT NULL UNIQUE, '
                'added_at INTEGER NOT NULL, last_seen_at INTEGER NOT NULL, '
                'removed_at INTEGER, PRIMARY KEY (home_id, member_id))',
            'invite (code_hash TEXT PRIMARY KEY, '
                'home_id TEXT NOT NULL REFERENCES home(id), '
                'made_by TEXT NOT NULL, expires_at INTEGER NOT NULL, '
                'used_at INTEGER, used_by_key_hash TEXT)',
          ]) {
            await db.execute('CREATE TABLE $table');
          }
          await db.insert('home', {'id': _uuid(1), 'created_at': 1});
          await db.insert('phone', {
            'home_id': _uuid(1),
            'member_id': _uuid(101),
            'key_hash': fingerprint(_key(101)),
            'added_at': 1,
            'last_seen_at': 1,
          });
        },
      ),
    );
    await old.close();
    await registry.close();
    registry = await Registry.open(databaseFactoryFfi, path, now: now);
    server = HeladeraServer(
      registry,
      homes,
      emails: mailbox,
      log: log.add,
      now: now,
    );
    await signIn();
    expect((await linkHome(1, session: 1)).status, 200);
    expect(await homeNames(1), ['Casa 1']);
    // And everything that came later works with them.
    final account = await ask(
      'GET',
      '/account',
      headers: {...session(1), 'Authorization': 'Bearer ${_key(101)}'},
    );
    expect((account.status, account.data['has_vault']), (200, false));
  });

  test('no emails, codes or session keys in the log', () async {
    await signIn();
    await createHome(1, session: 1);
    await ask('GET', '/account', headers: session(1));
    mailbox.works = false;
    await askCode('beto@example.com');
    await askCode('not an email');
    final text = log.join('\n');
    expect(text, contains('POST /account/sign-in 200'));
    expect(text, contains('Email: HttpException'));
    for (final secret in [
      'example.com',
      mailbox.lastCode,
      _key(1),
      _key(200)
    ]) {
      expect(text, isNot(contains(secret)));
    }
  });

  test('sends the code with the email service', () async {
    final requests = <(Uri, Map<String, String>, Map<String, Object?>)>[];
    var status = 200;
    final emails = ResendEmails(
      key: 'secret',
      from: 'heladerApp <hola@example.com>',
      post: (address, headers, body) async {
        requests.add((address, headers, body));
        return status;
      },
    );
    await emails.sendCode(_ana, '012345');
    final (to, headers, body) = requests.single;
    expect(to.scheme, 'https');
    expect(headers['authorization'], 'Bearer secret');
    expect(body['to'], [_ana]);
    expect(body['from'], 'heladerApp <hola@example.com>');
    expect(body['subject'], contains('012345'));
    expect(body['text'], contains('012345'));

    status = 422;
    await expectLater(
      emails.sendCode(_ana, '012345'),
      throwsA(isA<HttpException>()),
    );
  });
}
