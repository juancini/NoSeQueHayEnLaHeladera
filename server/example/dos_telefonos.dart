import 'dart:convert';
import 'dart:io';

import 'package:heladera_server/heladera_server.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:path/path.dart' as path;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../test/pretend_phone.dart';

/// Dos teléfonos de mentira que nunca se ven y comparten una lista.
///
/// Enciende un servidor solo para esto, en un puerto libre, y al terminar borra
/// todo lo que guardó.
Future<void> main() async {
  const setupCode = 'solo-para-esta-prueba';
  const homeId = '00000000-0000-4000-8000-000000000001';
  final folder = await Directory.systemTemp.createTemp('dos-telefonos-');
  sqfliteFfiInit();
  final registry = await Registry.open(
    databaseFactoryFfi,
    path.join(folder.path, 'central.sqlite'),
  );
  final homes = HomeStore(
    Directory(path.join(folder.path, 'homes')),
    databaseFactoryFfi,
  );
  final server = await shelf_io.serve(
    HeladeraServer(
      registry,
      homes,
      setupCode: setupCode,
      log: (line) => stdout.writeln('    servidor: $line'),
    ).call,
    InternetAddress.loopbackIPv4,
    0,
  );
  final client = HttpClient();
  Future<PretendPhone> phone(String name, int number) => PretendPhone.inHome(
        homeId,
        Directory(path.join(folder.path, name)),
        databaseFactoryFfi,
        ServerSyncPeer.over(
          client,
          Uri.parse('http://127.0.0.1:${server.port}'),
        ),
        memberId: '00000000-0000-4000-8000-00000000001$number',
        name: name,
      );
  final ana = await phone('Ana', 1);
  final beto = await phone('Beto', 2);

  Future<void> show(String title) async {
    stdout.writeln(title);
    for (final (name, phone) in [('Ana', ana), ('Beto', beto)]) {
      final products = [
        for (final MapEntry(key: product, value: (boughtAt, drawing))
            in (await phone.products).entries)
          '$product'
              '${boughtAt == null ? '' : ' (comprado)'}'
              '${drawing == null ? '' : ' con dibujo'}',
      ];
      stdout.writeln(
        '  $name tiene: ${products.isEmpty ? 'nada' : products.join(', ')}',
      );
    }
  }

  try {
    stdout.writeln('Ana crea el hogar e invita a Beto.');
    await ana.createHome(setupCode);
    await beto.accept(await ana.invite());

    await ana.save(
      'milk',
      'Leche',
      at: 1,
      drawing: utf8.encode('<svg>leche</svg>'),
    );
    await beto.save('bread', 'Pan', at: 1);
    await show('\nCada uno anota algo sin conexión.');

    stdout.writeln('\nAna, Beto y otra vez Ana se sincronizan.');
    await ana.sync();
    await beto.sync();
    await ana.sync();
    await show('');

    await ana.save('milk', 'Leche descremada', at: 3);
    await beto.save('milk', 'Leche', at: 2, boughtAt: 2);
    stdout
        .writeln('\nLos dos cambian la leche a la vez: Ana el nombre, y Beto, '
            'un poco antes, la compra.');
    await beto.sync();
    await ana.sync();
    await beto.sync();
    await show('');

    final same =
        (await ana.products).toString() == (await beto.products).toString();
    stdout.writeln(same ? '\n✓ Quedaron iguales.' : '\n✗ Quedaron distintos.');
    if (!same) exitCode = 1;
  } finally {
    client.close(force: true);
    await server.close(force: true);
    for (final phone in [ana, beto]) {
      await phone.database.database.close();
    }
    await homes.close();
    await registry.close();
    await folder.delete(recursive: true);
  }
}
