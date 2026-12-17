import 'dart:async';
import 'dart:io';

import 'package:heladera_server/heladera_server.dart';
import 'package:path/path.dart' as path;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// The shortest setup code worth having.
const _minSetupCode = 16;

Future<void> main() async {
  final environment = Platform.environment;
  final data = Directory(environment['HELADERA_DATA'] ?? 'data');
  final port = int.parse(environment['PORT'] ?? '8080');
  final setupCode = environment['HELADERA_SETUP_CODE'];
  if (setupCode != null && setupCode.length < _minSetupCode) {
    stderr.writeln(
      'HELADERA_SETUP_CODE tiene que tener al menos $_minSetupCode caracteres.',
    );
    exit(64);
  }

  await data.create(recursive: true);
  sqfliteFfiInit();
  final registry = await Registry.open(
    databaseFactoryFfi,
    path.join(data.absolute.path, 'central.sqlite'),
  );
  final homes = HomeStore(
    Directory(path.join(data.absolute.path, 'homes')),
    databaseFactoryFfi,
  );
  final closeIdle = Timer.periodic(
    const Duration(minutes: 1),
    (_) => unawaited(homes.closeIdle()),
  );
  final heladera = HeladeraServer(registry, homes, setupCode: setupCode);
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
