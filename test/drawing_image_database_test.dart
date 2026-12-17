import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/core/database/app_database.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/repositories/sqlite_grocery_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/repositories/sqlite_sticker_placement_repository.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/sticker_placement.dart';
import 'package:no_se_que_hay_en_la_heladera/features/sync/data/sync_data_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory temporaryDirectory;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    temporaryDirectory =
        await Directory.systemTemp.createTemp('heladera-database-');
  });

  tearDown(() async {
    if (await temporaryDirectory.exists()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  test('migrates schema version 1 product table to include image_src',
      () async {
    final databasePath = '${temporaryDirectory.path}/legacy.sqlite';
    final oldDatabase = await databaseFactory.openDatabase(
      databasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute(
            'CREATE TABLE household (id TEXT PRIMARY KEY, name TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE local_state (key TEXT PRIMARY KEY, value TEXT NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE member (id TEXT PRIMARY KEY, '
            'household_id TEXT NOT NULL, name TEXT NOT NULL, '
            'updated_at INTEGER NOT NULL, deleted_at INTEGER, '
            'seq INTEGER NOT NULL)',
          );
          await db.execute(
            'CREATE TABLE peer (member_id TEXT PRIMARY KEY, '
            'pull_cursor INTEGER NOT NULL DEFAULT 0, '
            'push_cursor INTEGER NOT NULL DEFAULT 0, address TEXT)',
          );
          await db.execute(
            'CREATE TABLE product ('
            'id TEXT PRIMARY KEY, household_id TEXT, name TEXT NOT NULL, '
            'lasts_days INTEGER NOT NULL, last_bought_at INTEGER, '
            'last_emptied_at INTEGER, updated_at INTEGER NOT NULL, '
            'deleted_at INTEGER, seq INTEGER NOT NULL, '
            "last_writer_member_id TEXT NOT NULL DEFAULT '')",
          );
          await db.insert('product', {
            'id': 'legacy',
            'name': 'Leche',
            'lasts_days': 5,
            'updated_at': 100,
            'seq': 1,
          });
        },
      ),
    );
    await oldDatabase.close();

    final appDatabase = await AppDatabase.open(databasePath: databasePath);
    addTearDown(appDatabase.close);
    final columns =
        await appDatabase.database.rawQuery('PRAGMA table_info(product)');
    expect(
      columns.map((column) => column['name']),
      containsAll(['image_src', 'image_updated_at']),
    );
    final reminderColumns = await appDatabase.database
        .rawQuery('PRAGMA table_info(reminder_schedule)');
    expect(
        reminderColumns.map((column) => column['name']), contains('weekdays'));
    expect(await SqliteStickerPlacementRepository(appDatabase).load(), isEmpty);
    final row = (await appDatabase.database.query('product')).single;
    expect(row['name'], 'Leche');
    expect(row['image_src'], isNull);
  });

  test('placements are saved on this phone without starting a sync', () async {
    final database = await AppDatabase.open(
      databasePath: '${temporaryDirectory.path}/placements.sqlite',
    );
    addTearDown(database.close);
    // Without anything to share, sync would send nothing anyway.
    await _insertHousehold(database);
    await _insertProduct(database, 'milk', null);
    await database.writeLocalState('seq_counter', '1');
    var notified = false;
    final subscription = database.changes.listen((_) => notified = true);
    addTearDown(subscription.cancel);
    final repository = SqliteStickerPlacementRepository(database);
    const milk = StickerPlacement(
      position: Offset(12.5, 300),
      scale: 1.75,
      rotation: -0.5,
    );
    const bread = StickerPlacement(position: Offset(80, 40));

    await repository.save({'milk': bread, 'bread': bread});
    await repository.save({'milk': milk});

    expect(await repository.load(), {'milk': milk, 'bread': bread});
    expect(notified, isFalse);
    final sent = (await SyncDataStore(database).snapshotAfter(0)).changes;
    expect(sent.map((change) => change['table']), ['product']);
    expect(jsonEncode(sent), isNot(contains('12.5')));
  });

  test('local soft-deletion keeps shared image until last active reference',
      () async {
    final storage = _storage(temporaryDirectory);
    final imageSrc = await storage.save(Uint8List.fromList([1, 2, 3]));
    final database = await AppDatabase.open(
      databasePath: '${temporaryDirectory.path}/shared.sqlite',
    );
    addTearDown(database.close);
    await _insertHousehold(database);
    await _insertProduct(database, 'one', imageSrc);
    await _insertProduct(database, 'two', imageSrc);
    final repository = SqliteGroceryRepository(database, imageStorage: storage);

    await repository.deleteProduct('one');
    expect(await storage.read(imageSrc), isNotNull);
    expect(
      (await database.database.query(
        'product',
        where: 'id = ?',
        whereArgs: ['one'],
      ))
          .single['deleted_at'],
      isNotNull,
    );

    await repository.deleteProduct('two');
    expect(await storage.read(imageSrc), isNull);
    expect(await database.database.query('product'), hasLength(2));
  });

  test('sync tombstone preserves the row and cleans its unshared drawing',
      () async {
    final storage = _storage(temporaryDirectory);
    final imageSrc = await storage.save(Uint8List.fromList([8, 7, 6]));
    final database = await AppDatabase.open(
      databasePath: '${temporaryDirectory.path}/sync.sqlite',
    );
    addTearDown(database.close);
    await _insertHousehold(database);
    await database.writeLocalState('seq_counter', '1');
    await _insertProduct(database, 'milk', imageSrc);
    final store = SyncDataStore(database, imageStorage: storage);

    await store.applyResponse(
      peerId: 'remote-device',
      peerAddress: '192.168.1.3',
      sentThrough: 0,
      response: {
        'cursor': 2,
        'changes': [
          {
            'table': 'product',
            'row': {
              'id': 'milk',
              'list_id': 'list',
              'name': 'Leche',
              'lasts_days': 5,
              'last_bought_at': null,
              'last_emptied_at': null,
              'updated_at': 2,
              'deleted_at': 2,
              'last_writer_member_id': 'remote',
              'image_src': imageSrc,
            },
          },
        ],
      },
    );

    expect(await storage.read(imageSrc), isNull);
    final tombstone = (await database.database.query('product')).single;
    expect(tombstone['deleted_at'], 2);
    expect(tombstone['image_src'], imageSrc);
  });

  test('changing a sticker replaces its file and beats a clock that is ahead',
      () async {
    final storage = _storage(temporaryDirectory);
    final oldSrc = await storage.save(Uint8List.fromList([1, 2, 3]));
    final database = await AppDatabase.open(
      databasePath: '${temporaryDirectory.path}/change.sqlite',
    );
    addTearDown(database.close);
    await _insertHousehold(database);
    await _insertProduct(database, 'milk', oldSrc);
    final future = DateTime.now()
        .add(const Duration(hours: 1))
        .toUtc()
        .millisecondsSinceEpoch;
    await database.database.update('product', {'image_updated_at': future});
    final repository = SqliteGroceryRepository(database, imageStorage: storage);

    await repository.updateSticker('milk', _svg);

    final row = (await database.database.query('product')).single;
    expect(await storage.read(row['image_src'] as String?), _svg);
    expect(row['image_updated_at'], future + 1);
    expect(row['updated_at'], 1);
    expect(await storage.read(oldSrc), isNull);

    final sequence = row['seq'];
    await repository.updateSticker('milk', _svg);
    expect((await database.database.query('product')).single['seq'], sequence);
  });

  test('a newer sticker from another phone replaces the local one', () async {
    final storage = _storage(temporaryDirectory);
    final oldSrc = await storage.save(Uint8List.fromList([1, 2, 3]));
    final newSrc = await storage.save(_svg);
    final database = await AppDatabase.open(
      databasePath: '${temporaryDirectory.path}/incoming.sqlite',
    );
    addTearDown(database.close);
    await _insertHousehold(database);
    await _insertProduct(database, 'milk', oldSrc);
    final local = (await database.database.query('product')).single;

    await SyncDataStore(database, imageStorage: storage).applyResponse(
      peerId: 'remote-device',
      peerAddress: '192.168.1.3',
      sentThrough: 0,
      response: {
        'cursor': 2,
        'changes': [
          {
            'table': 'product',
            'row': {...local, 'image_src': newSrc, 'image_updated_at': 5},
          },
        ],
      },
    );

    final row = (await database.database.query('product')).single;
    expect(row['image_src'], newSrc);
    expect(row['image_updated_at'], 5);
    expect(await storage.read(newSrc), _svg);
    expect(await storage.read(oldSrc), isNull);
  });

  test('manifest snapshot is read-only and does not advance peer cursors',
      () async {
    final database = await AppDatabase.open(
      databasePath: '${temporaryDirectory.path}/snapshot.sqlite',
    );
    addTearDown(database.close);
    await _insertHousehold(database);
    await _insertProduct(database, 'milk', null);
    await database.writeLocalState('seq_counter', '1');

    final snapshot = await SyncDataStore(database).snapshotAfter(0);

    expect(snapshot.cursor, 1);
    expect(snapshot.changes, hasLength(1));
    expect(await database.database.query('peer'), isEmpty);
    expect(await database.readLocalState('seq_counter'), '1');
    expect((await database.database.query('product')).single['seq'], 1);
  });
}

final _svg = utf8.encode('<svg></svg>');

DrawingImageStorage _storage(Directory directory) =>
    DrawingImageStorage(documentsDirectory: () async => directory);

Future<void> _insertHousehold(AppDatabase database) async {
  await database.database.insert('household', {'id': 'home', 'name': 'Casa'});
  await database.database.insert('list', {
    'id': 'list',
    'household_id': 'home',
    'name': 'Súper',
    'color': 'pink',
    'restocks': 1,
    'created_at': 0,
    'updated_at': 0,
    'seq': 0,
  });
}

Future<void> _insertProduct(
  AppDatabase database,
  String id,
  String? imageSrc,
) async {
  await database.database.insert('product', {
    'id': id,
    'list_id': 'list',
    'name': 'Leche',
    'lasts_days': 5,
    'last_bought_at': null,
    'last_emptied_at': null,
    'updated_at': 1,
    'deleted_at': null,
    'seq': 1,
    'last_writer_member_id': 'local',
    'image_src': imageSrc,
  });
}
