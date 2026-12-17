import 'dart:async';

import 'package:sqflite_common/sqlite_api.dart';
import 'package:uuid/uuid.dart';

import 'household_list.dart';

/// The tables of one phone, or of one household on the server.
///
/// Whoever opens it passes [version], [onConfigure], [onCreate] and
/// [onUpgrade], so both have the same tables.
class HouseholdDatabase {
  HouseholdDatabase(this.database);

  final Database database;
  final _changes = StreamController<void>.broadcast();
  final _localChanges = StreamController<void>.broadcast();

  static Future<HouseholdDatabase> open(
    DatabaseFactory factory,
    String path,
  ) async =>
      HouseholdDatabase(
        await factory.openDatabase(
          path,
          options: OpenDatabaseOptions(
            version: version,
            onConfigure: onConfigure,
            onCreate: onCreate,
            onUpgrade: onUpgrade,
          ),
        ),
      );

  static const version = 7;

  static Future<void> onConfigure(Database db) =>
      db.execute('PRAGMA foreign_keys = ON');

  static Future<void> onCreate(Database db, int version) async {
    await db.execute('''
          CREATE TABLE household (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL
          )
        ''');
    await db.execute('''
          CREATE TABLE member (
            id TEXT PRIMARY KEY,
            household_id TEXT NOT NULL REFERENCES household(id),
            name TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER,
            seq INTEGER NOT NULL,
            image_src TEXT,
            image_updated_at INTEGER
          )
        ''');
    await db.execute('''
          CREATE TABLE product (
            id TEXT PRIMARY KEY,
            household_id TEXT,
            name TEXT NOT NULL,
            lasts_days INTEGER NOT NULL,
            last_bought_at INTEGER,
            last_emptied_at INTEGER,
            updated_at INTEGER NOT NULL,
            deleted_at INTEGER,
            seq INTEGER NOT NULL,
            last_writer_member_id TEXT NOT NULL DEFAULT '',
            image_src TEXT,
            image_updated_at INTEGER,
            list_id TEXT
          )
        ''');
    await db.execute('''
          CREATE TABLE peer (
            member_id TEXT PRIMARY KEY,
            pull_cursor INTEGER NOT NULL DEFAULT 0,
            push_cursor INTEGER NOT NULL DEFAULT 0,
            address TEXT
          )
        ''');
    await db.execute('''
          CREATE TABLE local_state (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
          )
        ''');
    await db.execute('''
          CREATE TABLE reminder_schedule (
            id TEXT PRIMARY KEY,
            weekdays INTEGER NOT NULL,
            hour INTEGER NOT NULL,
            minute INTEGER NOT NULL
          )
        ''');
    await _createStickerPlacement(db);
    await _createList(db);
    await db.execute(
      "INSERT INTO local_state(key, value) VALUES('seq_counter', '0')",
    );
  }

  static Future<void> onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute('ALTER TABLE product ADD COLUMN image_src TEXT');
    }
    if (oldVersion < 3) {
      await db.execute('''
            CREATE TABLE reminder_schedule (
              id TEXT PRIMARY KEY,
              weekdays INTEGER NOT NULL,
              hour INTEGER NOT NULL,
              minute INTEGER NOT NULL
            )
          ''');
    }
    if (oldVersion < 4) {
      await db.execute(
        'ALTER TABLE product ADD COLUMN image_updated_at INTEGER',
      );
    }
    if (oldVersion < 5) await _createStickerPlacement(db);
    if (oldVersion < 6) {
      await db.execute('ALTER TABLE product ADD COLUMN list_id TEXT');
      await _createList(db);
      await _moveProductsToLists(db);
    }
    if (oldVersion < 7) {
      await db.execute('ALTER TABLE member ADD COLUMN image_src TEXT');
      await db.execute(
        'ALTER TABLE member ADD COLUMN image_updated_at INTEGER',
      );
      // The previous version ignored the drawings of people it received. Syncing
      // from zero, once, brings them.
      await db.delete('peer');
    }
  }

  /// Whether a product or a person is still using the drawing [imageSrc].
  ///
  /// The same drawing is a single file, however many use it.
  Future<bool> isDrawingUsed(String imageSrc) async {
    for (final table in const ['product', 'member']) {
      final rows = await database.query(
        table,
        columns: ['id'],
        where: 'image_src = ? AND deleted_at IS NULL',
        whereArgs: [imageSrc],
        limit: 1,
      );
      if (rows.isNotEmpty) return true;
    }
    return false;
  }

  /// There is no foreign key to `product` because sync replaces product rows,
  /// which would count as deleting them.
  static Future<void> _createStickerPlacement(Database db) => db.execute('''
        CREATE TABLE sticker_placement (
          product_id TEXT PRIMARY KEY,
          x REAL NOT NULL,
          y REAL NOT NULL,
          scale REAL NOT NULL,
          rotation REAL NOT NULL
        )
      ''');

  /// Without a `household_id` a list is private to this phone.
  static Future<void> _createList(Database db) => db.execute('''
        CREATE TABLE list (
          id TEXT PRIMARY KEY,
          household_id TEXT,
          name TEXT NOT NULL,
          color TEXT NOT NULL,
          restocks INTEGER NOT NULL,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          deleted_at INTEGER,
          seq INTEGER NOT NULL,
          last_writer_member_id TEXT NOT NULL DEFAULT ''
        )
      ''');

  /// Products used to belong to a household directly. From now on only their
  /// list says who sees them, and their `household_id` is no longer used.
  static Future<void> _moveProductsToLists(Database db) async {
    final states = await db.query(
      'local_state',
      where: 'key = ?',
      whereArgs: ['seq_counter'],
    );
    var sequence = states.isEmpty
        ? 0
        : int.tryParse(states.first['value']! as String) ?? 0;

    final households = await db.query('household', limit: 1);
    if (households.isNotEmpty) {
      final householdId = households.first['id']! as String;
      await db.insert('list', firstListOf(householdId, sequence: ++sequence));
      await db.update(
        'product',
        {'list_id': firstListIdOf(householdId)},
        where: 'household_id = ?',
        whereArgs: [householdId],
      );
    }

    // The others were only visible on this phone, and that doesn't change.
    final others = await db.query(
      'product',
      columns: ['id'],
      where: 'list_id IS NULL AND deleted_at IS NULL',
    );
    if (others.isNotEmpty) {
      const uuid = Uuid();
      final listId = uuid.v4();
      await db.insert('list', {
        ...firstListOf('', sequence: ++sequence),
        'id': listId,
        'household_id': null,
        'created_at': 1,
      });
      for (final product in others) {
        // A household they came from may still know them by their old id.
        final id = uuid.v4();
        await db.update(
          'product',
          {'id': id, 'list_id': listId},
          where: 'id = ?',
          whereArgs: [product['id']],
        );
        await db.update(
          'sticker_placement',
          {'product_id': id},
          where: 'product_id = ?',
          whereArgs: [product['id']],
        );
      }
    }
    await db.delete('product', where: 'list_id IS NULL');
    await db.update('product', {'household_id': null});
    await db.insert(
      'local_state',
      {'key': 'seq_counter', 'value': '$sequence'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Stream<void> get changes => _changes.stream;

  Stream<void> get localChanges => _localChanges.stream;

  void notifyChanged({bool local = true}) {
    _changes.add(null);
    if (local) _localChanges.add(null);
  }

  Future<int> nextSequence(Transaction transaction) async {
    final rows = await transaction.query(
      'local_state',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['seq_counter'],
      limit: 1,
    );
    final current = rows.isEmpty ? null : rows.first['value'] as String?;
    final next = (int.tryParse(current ?? '') ?? 0) + 1;
    await transaction.insert(
      'local_state',
      {'key': 'seq_counter', 'value': '$next'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return next;
  }

  Future<String?> readLocalState(String key) async {
    final rows = await database.query(
      'local_state',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> writeLocalState(String key, String value) async {
    await database.insert(
      'local_state',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> close() async {
    await _changes.close();
    await _localChanges.close();
    await database.close();
  }
}
