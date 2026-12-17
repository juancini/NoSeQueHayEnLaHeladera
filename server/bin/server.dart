import 'dart:async';
import 'dart:io';

import 'package:heladera_server/heladera_server.dart';
import 'package:path/path.dart' as path;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The shortest setup code worth having.
const _minSetupCode = 16;

Future<void> main(List<String> arguments) async {
  sqfliteFfiInit();
  final data =
      Directory(Platform.environment['HELADERA_DATA'] ?? 'data').absolute;
  switch (arguments) {
    case []:
      await _serve(data);
    case ['check']:
      await _check();
    case ['restored']:
      final count = await HomeStore.renameCopies(_homesIn(data));
      stdout.writeln(
        'Listo: $count hogares. Los teléfonos van a volver a mandar todo.',
      );
      exit(0);
    default:
      stderr.writeln('Uso: server.dart [check | restored]');
      exit(64);
  }
}

Directory _homesIn(Directory data) => Directory(path.join(data.path, 'homes'));

Future<void> _serve(Directory data) async {
  final environment = Platform.environment;
  final port = int.parse(environment['PORT'] ?? '8080');
  final setupCode = environment['HELADERA_SETUP_CODE'];
  final addressHeader = environment['HELADERA_ADDRESS_HEADER'];
  if (setupCode != null && setupCode.length < _minSetupCode) {
    stderr.writeln(
      'HELADERA_SETUP_CODE tiene que tener al menos $_minSetupCode caracteres.',
    );
    exit(64);
  }

  final emails = _emailsFrom(environment);

  await data.create(recursive: true);
  final registry = await Registry.open(
    databaseFactoryFfi,
    path.join(data.path, 'central.sqlite'),
  );
  final homes = HomeStore(_homesIn(data), databaseFactoryFfi);
  final closeIdle = Timer.periodic(
    const Duration(minutes: 1),
    (_) => unawaited(homes.closeIdle()),
  );
  final heladera = HeladeraServer(
    registry,
    homes,
    emails: emails,
    setupCode: setupCode,
    addressOf: addressHeader == null
        ? HeladeraServer.connectionAddress
        : HeladeraServer.addressFrom(addressHeader),
  );
  final server = await shelf_io.serve(
    heladera.call,
    InternetAddress.anyIPv4,
    port,
  );
  stdout.writeln('Escuchando en el puerto ${server.port}');
  if (setupCode == null) {
    stdout.writeln('Sin HELADERA_SETUP_CODE nadie puede crear hogares.');
  }

  // Ctrl+C here, and what a container gets when it has to stop.
  await Future.any([
    ProcessSignal.sigint.watch().first,
    ProcessSignal.sigterm.watch().first,
  ]);
  closeIdle.cancel();
  await heladera.close();
  // Lets the requests that are halfway end, but not for ever.
  try {
    await server.close().timeout(const Duration(seconds: 5));
  } on TimeoutException {
    await server.close(force: true);
  }
  await homes.close();
  await registry.close();
  exit(0);
}

/// Null when nothing says how to send them, and then nobody can sign in.
EmailSender? _emailsFrom(Map<String, String> environment) {
  final key = environment['HELADERA_EMAIL_KEY'];
  final from = environment['HELADERA_EMAIL_FROM'];
  switch (environment['HELADERA_EMAIL']) {
    case null:
      stdout.writeln('Sin HELADERA_EMAIL nadie puede entrar con su cuenta.');
      return null;
    case 'console':
      stdout.writeln(
        'Los códigos para entrar se muestran acá. Es solo para probar: quien los '
        've puede entrar como cualquiera.',
      );
      return ConsoleEmails(stdout.writeln);
    case 'resend' when key != null && from != null:
      return ResendEmails(key: key, from: from);
    default:
      stderr.writeln(
        'HELADERA_EMAIL puede ser console, o resend con HELADERA_EMAIL_KEY y '
        'HELADERA_EMAIL_FROM.',
      );
      exit(64);
  }
}

/// Whether this program can work where it is, above all with SQLite. Building the
/// container runs it, so one that can't work is never put online.
Future<void> _check() async {
  final folder = await Directory.systemTemp.createTemp('heladera-check-');
  final registry = await Registry.open(
    databaseFactoryFfi,
    path.join(folder.path, 'central.sqlite'),
  );
  await registry.check();
  await registry.close();
  await folder.delete(recursive: true);
  stdout.writeln('Todo bien.');
  exit(0);
}
