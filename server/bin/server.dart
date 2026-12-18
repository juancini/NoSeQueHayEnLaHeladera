import 'dart:async';
import 'dart:io';

import 'package:heladera_server/heladera_server.dart';
import 'package:path/path.dart' as path;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _usage = '''
Uso:
  server.dart             enciende el servidor
  server.dart check       prueba que SQLite ande
  server.dart restored    después de recuperar una copia del disco
  server.dart plan EMAIL  muestra el plan de una cuenta
  server.dart plan EMAIL gift|trial|month|year|none [HASTA]
                          lo cambia. HASTA es una fecha, como 2027-01-31''';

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
    case ['plan', final email, ...final plan] when plan.length <= 2:
      await _plan(data, email, plan);
    default:
      stderr.writeln(_usage);
      exit(64);
  }
}

/// Shows or changes what an account has. It is for giving it to someone, and for
/// trying what happens when it ends. Google says it for the ones who pay.
Future<void> _plan(Directory data, String email, List<String> change) async {
  final kind = PlanKind.values.asNameMap()[change.firstOrNull];
  final until = change.length < 2 ? null : DateTime.tryParse(change[1]);
  if (change.isNotEmpty &&
      ((kind == null && change.first != 'none') ||
          (change.length == 2 && (until == null || kind == null)))) {
    stderr.writeln(_usage);
    exit(64);
  }
  final file = File(path.join(data.path, 'central.sqlite'));
  if (!await file.exists()) {
    stderr.writeln('No hay ningún servidor en ${data.path}.');
    exit(66);
  }
  final registry = await Registry.open(databaseFactoryFfi, file.path);
  var exitCode = 0;
  try {
    final account = await registry.accounts.withEmail(email);
    if (account == null) {
      stderr.writeln('Nadie entró todavía con $email.');
      exitCode = 66;
    } else {
      if (change.isNotEmpty) {
        await registry.plans.save(
          account.id,
          kind,
          until: until ?? _usualEnd(kind, DateTime.now()),
        );
      }
      stdout.writeln(_describe(await registry.plans.of(account)));
    }
  } on Refusal {
    stderr.writeln('$email no es un email.');
    exitCode = 64;
  }
  await registry.close();
  exit(exitCode);
}

DateTime? _usualEnd(PlanKind? kind, DateTime now) => switch (kind) {
      PlanKind.trial => now.add(const Duration(days: 7)),
      PlanKind.month => DateTime(now.year, now.month + 1, now.day),
      PlanKind.year => DateTime(now.year + 1, now.month, now.day),
      PlanKind.gift || null => null,
    };

String _describe(Plan? plan) {
  if (plan == null) return 'Sin plan.';
  final until = plan.until?.toIso8601String().split('T').first;
  return '${plan.kind.name}, ${plan.state.name}, '
      '${until == null ? 'sin vencimiento' : 'hasta $until'}.';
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
  final store = _storeFrom(environment);

  await data.create(recursive: true);
  final registry = await Registry.open(
    databaseFactoryFfi,
    path.join(data.path, 'central.sqlite'),
    store: store,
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

/// Null when nothing says who charges, and then nothing can be bought.
Store? _storeFrom(Map<String, String> environment) {
  final key = environment['HELADERA_GOOGLE_KEY'];
  switch (environment['HELADERA_STORE']) {
    case null:
      return null;
    case 'pretend':
      stdout.writeln(
        'La tienda es de mentira. Es solo para probar: cualquiera puede tener un '
        'plan sin pagar.',
      );
      return const PretendStore();
    case 'google' when key != null:
      try {
        return GooglePlay.withKey(key);
      } on Object {
        stderr.writeln('HELADERA_GOOGLE_KEY no es la clave en JSON de Google.');
        exit(64);
      }
    default:
      stderr.writeln(
        'HELADERA_STORE puede ser pretend, o google con HELADERA_GOOGLE_KEY.',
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
