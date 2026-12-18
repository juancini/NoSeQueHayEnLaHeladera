import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:heladera_sync/heladera_sync.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// What a phone keeps and how it syncs, without the app around it.
class PretendPhone {
  PretendPhone._(
    this.memberId,
    this.homeId,
    this.database,
    this.drawings,
    this._send, {
    String? key,
  }) : key = key ??
            base64Url.encode(
              List.generate(32, (_) => Random.secure().nextInt(256)),
            );

  /// What Android does on a new phone: the same app, key included, with what it
  /// had when the copy was made.
  Future<PretendPhone> copyTo(Directory folder, DatabaseFactory factory) async {
    await folder.create(recursive: true);
    await database.database.execute(
      'VACUUM INTO ?',
      ['${folder.path}/phone.sqlite'],
    );
    final copy = DrawingStore(documentsDirectory: () async => folder);
    for (final row in await database.database.query('product')) {
      final drawing = await drawings.read(row['image_src'] as String?);
      if (drawing != null) await copy.save(drawing);
    }
    return PretendPhone._(
      memberId,
      homeId,
      await HouseholdDatabase.open(factory, '${folder.path}/phone.sqlite'),
      copy,
      _send,
      key: key,
    );
  }

  /// A phone that already has the home, but isn't connected to the server.
  static Future<PretendPhone> inHome(
    String homeId,
    Directory folder,
    DatabaseFactory factory,
    ServerSend send, {
    required String memberId,
    required String name,
  }) async {
    await folder.create(recursive: true);
    final database =
        await HouseholdDatabase.open(factory, '${folder.path}/phone.sqlite');
    await database.database.transaction((transaction) async {
      await transaction.insert('household', {'id': homeId, 'name': 'Casa'});
      await transaction.insert(
        'list',
        firstListOf(homeId, sequence: await database.nextSequence(transaction)),
      );
      await transaction.insert('member', {
        'id': memberId,
        'household_id': homeId,
        'name': name,
        'updated_at': 1,
        'seq': await database.nextSequence(transaction),
      });
    });
    return PretendPhone._(
      memberId,
      homeId,
      database,
      DrawingStore(documentsDirectory: () async => folder),
      send,
    );
  }

  final String memberId;
  final String homeId;
  final HouseholdDatabase database;
  final DrawingStore drawings;
  final ServerSend _send;
  final String key;

  late final peer = ServerSyncPeer(send: _send, key: key);
  late final _store = SyncStore(database, imageStorage: drawings);

  Future<void> sync({SyncPeer? through}) => SyncClient(_store, drawings)
      .syncWith(through ?? peer, isCurrent: () => true);

  Future<void> createHome(String setupCode) => peer.createHome(
        homeId: homeId,
        memberId: memberId,
        setupCode: setupCode,
      );

  Future<String> invite() => peer.createInvite();

  Future<void> accept(String code) =>
      peer.acceptInvite(code: code, memberId: memberId);

  /// Adds or changes a product, like someone using the app at [at].
  Future<void> save(
    String id,
    String name, {
    required int at,
    int? boughtAt,
    int? deletedAt,
    String? listId,
    Uint8List? drawing,
  }) async {
    final image = drawing == null ? null : await drawings.save(drawing);
    await database.database.transaction((transaction) async {
      final rows = await transaction.query('product',
          where: 'id = ?', whereArgs: [id], limit: 1);
      final known = rows.isEmpty ? const <String, Object?>{} : rows.first;
      await transaction.insert(
        'product',
        {
          'id': id,
          'list_id': listId ?? firstListIdOf(homeId),
          'name': name,
          'lasts_days': 5,
          'last_bought_at': boughtAt,
          'updated_at': at,
          'deleted_at': deletedAt,
          'seq': await database.nextSequence(transaction),
          'last_writer_member_id': memberId,
          'image_src': image ?? known['image_src'],
          'image_updated_at': image == null ? known['image_updated_at'] : at,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  /// A list that only this phone has.
  Future<void> addPrivateList(String id, String name) =>
      database.database.transaction((transaction) async {
        await transaction.insert('list', {
          ...firstListOf(
            homeId,
            sequence: await database.nextSequence(transaction),
          ),
          'id': id,
          'household_id': null,
          'name': name,
        });
      });

  /// What each product says: its name, when it was bought and its drawing.
  Future<Map<String, (int?, String?)>> get products async => {
        for (final row in await database.database.query(
          'product',
          where: 'deleted_at IS NULL',
          orderBy: 'name',
        ))
          row['name']! as String: (
            row['last_bought_at'] as int?,
            switch (await drawings.read(row['image_src'] as String?)) {
              null => null,
              final bytes => utf8.decode(bytes),
            },
          ),
      };

  Future<List<String>> get people async => [
        for (final row
            in await database.database.query('member', orderBy: 'name'))
          row['name']! as String,
      ];
}
