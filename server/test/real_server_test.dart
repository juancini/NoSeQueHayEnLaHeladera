/// Starts the real program, as in `dart run bin/server.dart`, and talks to it over
/// the network of this computer. The other tests call the server's code directly,
/// so they can't notice if the program itself doesn't start, answer or stop.
@Tags(['real'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:heladera_sync/heladera_sync.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

import 'pretend_phone.dart';

const _setupCode = 'a-long-setup-code';
const _home = '00000000-0000-4000-8000-000000000001';

/// The program, running apart from the tests.
class _Server {
  _Server._(this._process, this.address, this._output);

  /// On a free port, so it doesn't matter if another one is open.
  static Future<_Server> start(
    Directory data, {
    String setupCode = _setupCode,
    String? emails,
    Map<String, String> environment = const {},
  }) async {
    final process = await Process.start(
      _dart,
      ['run', 'bin/server.dart'],
      environment: {
        'HELADERA_DATA': data.path,
        'HELADERA_SETUP_CODE': setupCode,
        'PORT': '0',
        if (emails != null) 'HELADERA_EMAIL': emails,
        ...environment,
      },
    );
    // Whatever happens in the test, it doesn't stay open.
    addTearDown(() => process.kill(ProcessSignal.sigkill));
    final output = StringBuffer();
    final port = Completer<int>();
    void read(String line) {
      output.writeln(line);
      final match = RegExp(r'Escuchando en el puerto (\d+)').firstMatch(line);
      if (match != null) port.complete(int.parse(match.group(1)!));
    }

    for (final stream in [process.stdout, process.stderr]) {
      stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(read);
    }
    unawaited(
      process.exitCode.then((code) {
        if (port.isCompleted) return;
        port.completeError('The server ended with $code:\n$output');
      }),
    );
    return _Server._(
      process,
      Uri.parse('http://127.0.0.1:${await port.future}'),
      output,
    );
  }

  /// The `dart` command. What runs the tests may be something else next to it.
  static String get _dart {
    final command = File(
      path.join(
        path.dirname(Platform.resolvedExecutable),
        Platform.isWindows ? 'dart.exe' : 'dart',
      ),
    );
    return command.existsSync() ? command.path : 'dart';
  }

  final Process _process;
  final Uri address;
  final StringBuffer _output;

  String get output => '$_output';

  /// Asks it to stop, like Ctrl+C, and returns how it ended.
  Future<int> stop() {
    _process.kill();
    return _process.exitCode.timeout(
      const Duration(seconds: 15),
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        fail('The server did not stop:\n$output');
      },
    );
  }
}

void main() {
  late Directory folder;
  late Directory data;
  late HttpClient client;

  setUpAll(sqfliteFfiInit);
  setUp(() async {
    folder = await Directory.systemTemp.createTemp('real-server-');
    data = Directory('${folder.path}/data');
    client = HttpClient();
  });
  tearDown(() async {
    client.close(force: true);
    await folder.delete(recursive: true);
  });

  Future<(int, String)> get(Uri address) async {
    final response = await (await client.getUrl(address)).close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  Future<PretendPhone> phone(Uri address, int number, String name) async {
    final phone = await PretendPhone.inHome(
      _home,
      Directory('${folder.path}/$name$number'),
      databaseFactoryFfi,
      ServerSyncPeer.over(client, address),
      memberId: '00000000-0000-4000-8000-00000000001$number',
      name: name,
    );
    addTearDown(phone.database.database.close);
    return phone;
  }

  test('starts, says that it is fine, and stops when asked', () async {
    final server = await _Server.start(data);
    expect(
      await get(server.address.resolve('/health')),
      (200, '{"ok":true}'),
    );
    expect((await get(server.address.resolve('/other'))).$1, 404);
    expect(await server.stop(), 0, reason: server.output);
  });

  test('does not start with a setup code that is easy to guess', () async {
    await expectLater(
      _Server.start(data, setupCode: 'short'),
      throwsA(contains('al menos 16 caracteres')),
    );
  });

  test('signs in with the code that it shows', () async {
    final server = await _Server.start(data, emails: 'console');
    Future<int> post(String path, Map<String, Object?> data) async {
      final request = await client.postUrl(server.address.resolve(path));
      request.write(jsonEncode(data));
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    const email = 'ana@example.com';
    expect(await post('/account/code', {'email': email}), 200);
    String? code;
    for (var i = 0; i < 200 && code == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      code = RegExp(r'Código para entrar: (\d{6})')
          .firstMatch(server.output)
          ?.group(1);
    }
    final key = base64UrlEncode(List.filled(32, 1));
    expect(
      await post(
        '/account/sign-in',
        {'email': email, 'code': code, 'key': key},
      ),
      200,
    );
    expect(server.output, isNot(contains(email)));
    expect(await server.stop(), 0, reason: server.output);
  });

  test('a plan can be given by hand while it is on', () async {
    final server = await _Server.start(data, emails: 'console');
    final send = ServerSyncPeer.over(client, server.address);
    await ServerAccount.requestCode(send, 'ana@example.com');
    final code = RegExp(r'Código para entrar: (\d{6})');
    while (!code.hasMatch(server.output)) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final account =
        ServerAccount(send: send, key: base64UrlEncode(List.filled(32, 1)));
    await account.signIn(
      email: 'ana@example.com',
      code: code.firstMatch(server.output)!.group(1)!,
    );

    Future<(int, String)> plan(List<String> arguments) async {
      final result = await Process.run(
        _Server._dart,
        ['run', 'bin/server.dart', 'plan', ...arguments],
        environment: {'HELADERA_DATA': data.path},
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
      return (result.exitCode, '${result.stdout}${result.stderr}');
    }

    expect(await plan(['ana@example.com']), (0, 'Sin plan.\n'));
    expect(
      await plan(['Ana@example.com', 'month', '2999-01-31']),
      (0, 'month, active, hasta 2999-01-31.\n'),
    );
    // It takes effect at once.
    expect((await account.read()).plan!.kind, 'month');
    expect(
      await plan(['ana@example.com', 'gift']),
      (0, 'gift, active, sin vencimiento.\n'),
    );
    await plan(['ana@example.com', 'none']);
    expect((await account.read()).plan, isNull);

    final (unknown, message) = await plan(['eva@example.com', 'gift']);
    expect(unknown, 66);
    expect(message, contains('Nadie entró'));
    for (final wrong in [
      ['ana@example.com', 'free'],
      ['ana@example.com', 'month', 'tomorrow'],
      ['ana@example.com', 'none', '2999-01-31'],
    ]) {
      expect((await plan(wrong)).$1, 64, reason: '$wrong');
    }
    expect(await server.stop(), 0, reason: server.output);
  });

  test('does not start if it is not clear who charges', () async {
    for (final (store, says) in [
      ({'HELADERA_STORE': 'google'}, 'HELADERA_GOOGLE_KEY'),
      (
        {'HELADERA_STORE': 'google', 'HELADERA_GOOGLE_KEY': '{"type": "x"}'},
        'no es la clave',
      ),
      ({'HELADERA_STORE': 'free'}, 'puede ser pretend'),
    ]) {
      await expectLater(
        _Server.start(data, environment: store),
        throwsA(contains(says)),
      );
    }
    final server =
        await _Server.start(data, environment: {'HELADERA_STORE': 'pretend'});
    expect((await get(server.address.resolve('/health'))).$1, 200);
    expect(server.output, contains('La tienda es de mentira'));
    expect(await server.stop(), 0, reason: server.output);
  });

  test('does not start if it is not clear how to send emails', () async {
    await expectLater(
      _Server.start(data, emails: 'resend'),
      throwsA(contains('HELADERA_EMAIL_KEY')),
    );
  });

  test('two phones share a list, and it is still there after restarting',
      () async {
    final server = await _Server.start(data);
    final ana = await phone(server.address, 1, 'Ana');
    final beto = await phone(server.address, 2, 'Beto');
    await ana.createHome(_setupCode);
    await beto.accept(await ana.invite());
    await beto.sync();
    await ana.sync();

    // Beto hears at once that Ana did something.
    final heard = Completer<void>();
    final listening =
        beto.peer.news(ServerSyncPeer.openOver(client, server.address)).listen(
      (changed) {
        if (changed && !heard.isCompleted) heard.complete();
      },
      onError: (_) {},
    );
    await ana.save(
      'milk',
      'Leche',
      at: 1,
      drawing: utf8.encode('<svg>leche</svg>'),
    );
    await ana.sync();
    await heard.future.timeout(const Duration(seconds: 10));
    await beto.sync();
    expect(await beto.products, {'Leche': (null, '<svg>leche</svg>')});

    // It stops well even with a phone listening.
    expect(await server.stop(), 0, reason: server.output);
    await listening.cancel();

    final again = await _Server.start(data);
    final caro = await phone(again.address, 3, 'Caro');
    // Ana's key still opens the door.
    final code = await ServerSyncPeer(
      send: ServerSyncPeer.over(client, again.address),
      key: ana.key,
    ).createInvite();
    await caro.accept(code);
    await caro.sync();
    expect(await caro.products, {'Leche': (null, '<svg>leche</svg>')});
    expect(await again.stop(), 0, reason: again.output);
    expect(again.output, isNot(contains('Leche')));
  });
}
