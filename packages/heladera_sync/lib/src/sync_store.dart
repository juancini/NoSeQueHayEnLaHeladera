import 'package:sqflite_common/sqlite_api.dart';

import 'drawing_store.dart';
import 'household_database.dart';
import 'sync_merge_engine.dart';

/// Reads what another device doesn't know yet and merges what it sends.
class SyncStore {
  SyncStore(this._appDatabase, {required DrawingStore imageStorage})
      : _imageStorage = imageStorage;

  final HouseholdDatabase _appDatabase;
  final DrawingStore _imageStorage;

  /// Condition for the products of a household, given its id.
  static const _isShared =
      'list_id IN (SELECT id FROM list WHERE household_id = ?)';

  /// Drawings of shared products that are on this phone. Not even the names of
  /// the private ones are sent.
  Future<Set<String>> availableImageHashes() async {
    final householdId = await this.householdId;
    if (householdId == null) return const {};
    final rows = await _appDatabase.database.query(
      'product',
      columns: ['image_src'],
      where: 'image_src IS NOT NULL AND $_isShared',
      whereArgs: [householdId],
    );
    return _imageStorage.availableHashes([
      for (final row in rows) row['image_src']! as String,
    ]);
  }

  Future<String?> get householdId async {
    final rows = await _appDatabase.database.query('household', limit: 1);
    return rows.isEmpty ? null : rows.first['id'] as String?;
  }

  Future<Map<String, Object?>> requestFor(
    String peerAddress, {
    String? peerId,
  }) async {
    return _appDatabase.database.transaction((transaction) async {
      final peerRows = await transaction.query(
        'peer',
        where: peerId == null ? 'address = ?' : 'member_id = ?',
        whereArgs: [peerId ?? peerAddress],
        limit: 1,
      );
      final peer =
          peerRows.isEmpty ? const <String, Object?>{} : peerRows.first;
      final pullCursor = peer['pull_cursor'] as int? ?? 0;
      final pushCursor = peer['push_cursor'] as int? ?? 0;
      final cursor = await _currentSequence(transaction);
      final changes = await _changesAfter(
        pushCursor,
        throughSequence: cursor,
        executor: transaction,
      );
      return {
        'since': pullCursor,
        'cursor': cursor,
        'changes': changes,
      };
    });
  }

  Future<({int cursor, List<Map<String, Object?>> changes})> snapshotAfter(
    int since,
  ) async {
    return _appDatabase.database.transaction((transaction) async {
      final cursor = await _currentSequence(transaction);
      if (since > cursor) {
        throw const FormatException('since cursor is ahead of this device');
      }
      return (
        cursor: cursor,
        changes: await _changesAfter(
          since,
          throughSequence: cursor,
          executor: transaction,
        ),
      );
    });
  }

  Future<Map<String, Object?>> exchange(
    String senderId,
    Map<String, Object?> request,
    {
    required List<Map<String, Object?>> responseChanges,
    required int responseCursor,
  }) async {
    final since = _nonNegativeInt(request['since'], 'since');
    final senderCursor = _nonNegativeInt(request['cursor'], 'cursor');
    final changes = _readChangeList(request['changes']);
    final cleanupImages = <String>{};
    await _appDatabase.database.transaction((transaction) async {
      final currentSequence = await _currentSequence(transaction);
      if (since > currentSequence) {
        throw const FormatException('since cursor is ahead of this device');
      }
      if (responseCursor > currentSequence) {
        throw const FormatException('Snapshot cursor is ahead of this device');
      }
      await _applyChanges(transaction, changes, cleanupImages);
      final peerRows = await transaction.query(
        'peer',
        where: 'member_id = ?',
        whereArgs: [senderId],
        limit: 1,
      );
      final oldPeer =
          peerRows.isEmpty ? const <String, Object?>{} : peerRows.first;
      await transaction.insert(
        'peer',
        {
          'member_id': senderId,
          'pull_cursor':
              _maxInt(oldPeer['pull_cursor'] as int? ?? 0, senderCursor),
          'push_cursor':
              _maxInt(oldPeer['push_cursor'] as int? ?? 0, responseCursor),
          'address': oldPeer['address'],
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await _recordSuccessfulSync(transaction);
    });
    _appDatabase.notifyChanged(local: false);
    await _cleanupAfterTransaction(cleanupImages);
    return {'changes': responseChanges, 'cursor': responseCursor};
  }

  Future<void> applyResponse({
    required String peerId,
    required String peerAddress,
    required Map<String, Object?> response,
    required int sentThrough,
  }) async {
    final cursor = _nonNegativeInt(response['cursor'], 'cursor');
    final changes = _readChangeList(response['changes']);
    final cleanupImages = <String>{};
    await _appDatabase.database.transaction((transaction) async {
      await _applyChanges(transaction, changes, cleanupImages);
      final rows = await transaction.query(
        'peer',
        where: 'member_id = ?',
        whereArgs: [peerId],
        limit: 1,
      );
      final oldPeer = rows.isEmpty ? const <String, Object?>{} : rows.first;
      await transaction.insert(
        'peer',
        {
          'member_id': peerId,
          'pull_cursor': _maxInt(
            oldPeer['pull_cursor'] as int? ?? 0,
            cursor,
          ),
          'push_cursor': _maxInt(
            oldPeer['push_cursor'] as int? ?? 0,
            sentThrough,
          ),
          'address': peerAddress,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await _recordSuccessfulSync(transaction);
    });
    _appDatabase.notifyChanged(local: false);
    await _cleanupAfterTransaction(cleanupImages);
  }

  Future<void> _recordSuccessfulSync(Transaction transaction) async {
    final rows = await transaction.query(
      'local_state',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['last_sync_at'],
      limit: 1,
    );
    final previous = rows.isEmpty
        ? 0
        : int.tryParse(rows.first['value'] as String? ?? '') ?? 0;
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction.insert(
      'local_state',
      {
        'key': 'last_sync_at',
        'value': '${now > previous ? now : previous}',
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, Object?>>> _changesAfter(
    int sequence, {
    int? throughSequence,
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? _appDatabase.database;
    final households = await db.query('household', limit: 1);
    if (households.isEmpty) return [];
    final householdId = households.first['id'] as String;
    final range = throughSequence == null ? 'seq > ?' : 'seq > ? AND seq <= ?';
    final rangeArgs = [
      sequence,
      if (throughSequence != null) throughSequence,
    ];
    // Everything starts from the lists of the household, so private lists and
    // their products can't get here.
    final lists = await db.query(
      'list',
      where: 'household_id = ? AND $range',
      whereArgs: [householdId, ...rangeArgs],
      orderBy: 'seq ASC',
    );
    final products = await db.query(
      'product',
      where: '$_isShared AND $range',
      whereArgs: [householdId, ...rangeArgs],
      orderBy: 'seq ASC',
    );
    final members = await db.query(
      'member',
      where: throughSequence == null
          ? 'household_id = ? AND seq > ?'
          : 'household_id = ? AND seq > ? AND seq <= ?',
      whereArgs: throughSequence == null
          ? [householdId, sequence]
          : [householdId, sequence, throughSequence],
      orderBy: 'seq ASC',
    );
    final changes = <(int, Map<String, Object?>)>[
      for (final row in lists)
        (row['seq'] as int, {'table': 'list', 'row': _withoutSequence(row)}),
      for (final row in products)
        (
          row['seq'] as int,
          {
            'table': 'product',
            'row': _withoutSequence(row)..remove('household_id'),
          },
        ),
      for (final row in members)
        (row['seq'] as int, {'table': 'member', 'row': _withoutSequence(row)}),
    ];
    changes.sort((a, b) => a.$1.compareTo(b.$1));
    return changes.map((entry) => entry.$2).toList();
  }

  Map<String, Object?> _withoutSequence(Map<String, Object?> row) {
    final copy = Map<String, Object?>.from(row)..remove('seq');
    return copy;
  }

  List<Map<String, Object?>> _readChangeList(Object? value) {
    if (value is! List) throw const FormatException('changes must be a list');
    return value.map((change) {
      if (change is! Map ||
          change['table'] is! String ||
          change['row'] is! Map) {
        throw const FormatException('Invalid change record');
      }
      return {
        'table': change['table'] as String,
        'row': Map<String, Object?>.from(change['row'] as Map),
      };
    }).toList();
  }

  Future<void> _applyChanges(
    Transaction transaction,
    List<Map<String, Object?>> changes,
    Set<String> cleanupImages,
  ) async {
    final currentHouseholdId = await _householdId(transaction);
    if (currentHouseholdId == null) {
      throw StateError('No hay un hogar configurado para sincronizar');
    }
    // Products need their list to be here already.
    final lists = changes.where((change) => change['table'] == 'list');
    final others = changes.where((change) => change['table'] != 'list');
    for (final change in [...lists, ...others]) {
      final incoming = change['row']! as Map<String, Object?>;
      switch (change['table']) {
        case 'list':
          await _applyList(transaction, currentHouseholdId, incoming);
        case 'product':
          await _applyProduct(
            transaction,
            currentHouseholdId,
            incoming,
            cleanupImages,
          );
        case 'member':
          await _applyMember(transaction, currentHouseholdId, incoming);
        default:
          throw const FormatException('Unsupported sync table');
      }
    }
  }

  Future<void> _applyList(
    Transaction transaction,
    String householdId,
    Map<String, Object?> row,
  ) async {
    final name = row['name'];
    if (row['id'] is! String ||
        row['household_id'] != householdId ||
        name is! String ||
        name.trim().isEmpty ||
        row['color'] is! String ||
        row['restocks'] is! int ||
        row['created_at'] is! int ||
        row['updated_at'] is! int ||
        !_isNullableInt(row['deleted_at']) ||
        row['last_writer_member_id'] is! String) {
      throw const FormatException('Invalid list row');
    }
    final rows = await transaction.query(
      'list',
      where: 'id = ?',
      whereArgs: [row['id']],
      limit: 1,
    );
    final existing = rows.isEmpty ? null : rows.first;
    if (existing != null) {
      // Nobody else can make a private list shared.
      if (existing['household_id'] != householdId) {
        throw const FormatException('List belongs to someone else');
      }
      if (!SyncMergeEngine.isNewer(row, than: existing)) return;
    }
    await transaction.insert(
      'list',
      {
        for (final field in const [
          'id',
          'household_id',
          'color',
          'restocks',
          'created_at',
          'updated_at',
          'deleted_at',
          'last_writer_member_id',
        ])
          field: row[field],
        'name': name.trim(),
        'seq': await _appDatabase.nextSequence(transaction),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<bool> _isSharedList(
    Transaction transaction,
    Object? listId,
    String householdId,
  ) async {
    final rows = await transaction.query(
      'list',
      columns: ['id'],
      where: 'id = ? AND household_id = ?',
      whereArgs: [listId, householdId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> _applyProduct(
    Transaction transaction,
    String householdId,
    Map<String, Object?> source,
    Set<String> cleanupImages,
  ) async {
    final incoming = _validatedProduct(source);
    if (!await _isSharedList(transaction, incoming['list_id'], householdId)) {
      throw const FormatException('Product belongs to an unknown list');
    }
    final rows = await transaction.query(
      'product',
      where: 'id = ?',
      whereArgs: [incoming['id']],
      limit: 1,
    );
    final existing = rows.isEmpty ? null : rows.first;
    // Nobody else can touch a product of a private list.
    if (existing != null &&
        !await _isSharedList(transaction, existing['list_id'], householdId)) {
      throw const FormatException('Product belongs to someone else');
    }
    final merged = existing == null
        ? incoming
        : SyncMergeEngine.mergeProduct(local: existing, incoming: incoming);
    final mergedImage = merged['image_src'] as String?;
    if (merged['deleted_at'] != null && mergedImage != null) {
      cleanupImages.add(mergedImage);
    }
    // Whichever sticker lost the merge may no longer be used by any product.
    for (final image in [existing?['image_src'], incoming['image_src']]) {
      if (image is String && image != mergedImage) cleanupImages.add(image);
    }
    if (existing != null && _sameProduct(existing, merged)) return;
    final sequence = await _appDatabase.nextSequence(transaction);
    await transaction.insert(
      'product',
      {...merged, 'seq': sequence},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Map<String, Object?> _validatedProduct(Map<String, Object?> row) {
    if (row['id'] is! String ||
        row['list_id'] is! String ||
        row['name'] is! String ||
        (row['name'] as String).trim().isEmpty ||
        row['lasts_days'] is! int ||
        (row['lasts_days'] as int) < 1 ||
        row['updated_at'] is! int ||
        row['last_writer_member_id'] is! String ||
        !_isNullableInt(row['last_bought_at']) ||
        !_isNullableInt(row['last_emptied_at']) ||
        !_isNullableInt(row['deleted_at']) ||
        !_isNullableInt(row['image_updated_at']) ||
        (row['image_src'] != null &&
            _imageStorage.hashFromSource(row['image_src'] as String?) == null)) {
      throw const FormatException('Invalid product row');
    }
    return {
      'id': row['id'],
      'list_id': row['list_id'],
      'name': (row['name'] as String).trim(),
      'lasts_days': row['lasts_days'],
      'last_bought_at': row['last_bought_at'],
      'last_emptied_at': row['last_emptied_at'],
      'updated_at': row['updated_at'],
      'deleted_at': row['deleted_at'],
      'last_writer_member_id': row['last_writer_member_id'],
      'image_src': row['image_src'],
      'image_updated_at': row['image_updated_at'],
    };
  }

  bool _sameProduct(Map<String, Object?> local, Map<String, Object?> merged) {
    const fields = [
      'id',
      'list_id',
      'name',
      'lasts_days',
      'last_bought_at',
      'last_emptied_at',
      'updated_at',
      'deleted_at',
      'last_writer_member_id',
      'image_src',
      'image_updated_at',
    ];
    return fields.every((field) => local[field] == merged[field]);
  }

  Future<void> _applyMember(
    Transaction transaction,
    String householdId,
    Map<String, Object?> row,
  ) async {
    if (row['id'] is! String ||
        row['household_id'] != householdId ||
        row['name'] is! String ||
        row['updated_at'] is! int ||
        !_isNullableInt(row['deleted_at'])) {
      throw const FormatException('Invalid member row');
    }
    final memberId = row['id'] as String;
    final incomingName = (row['name'] as String).trim();
    if (incomingName.isEmpty) {
      throw const FormatException('Invalid member name');
    }
    final rows = await transaction.query(
      'member',
      where: 'id = ?',
      whereArgs: [memberId],
      limit: 1,
    );
    final existing = rows.isEmpty ? null : rows.first;
    if (existing != null && existing['household_id'] != householdId) {
      throw const FormatException('Member belongs to another household');
    }
    final wins = existing == null ||
        (row['updated_at'] as int) > (existing['updated_at'] as int) ||
        ((row['updated_at'] as int) == (existing['updated_at'] as int) &&
            (incomingName.compareTo(existing['name'] as String) > 0 ||
                (incomingName == existing['name'] &&
                    _deletedAtOrder(row['deleted_at'] as int?) >
                        _deletedAtOrder(existing['deleted_at'] as int?))));
    if (!wins) return;
    if (existing != null &&
        existing['name'] == incomingName &&
        existing['updated_at'] == row['updated_at'] &&
        existing['deleted_at'] == row['deleted_at']) {
      return;
    }
    final sequence = await _appDatabase.nextSequence(transaction);
    await transaction.insert(
      'member',
      {
        'id': memberId,
        'household_id': householdId,
        'name': incomingName,
        'updated_at': row['updated_at'],
        'deleted_at': row['deleted_at'],
        'seq': sequence,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> _householdId(Transaction transaction) async {
    final rows = await transaction.query('household', limit: 1);
    return rows.isEmpty ? null : rows.first['id'] as String?;
  }

  Future<int> _currentSequence(Transaction transaction) async {
    final rows = await transaction.query(
      'local_state',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: ['seq_counter'],
      limit: 1,
    );
    return rows.isEmpty ? 0 : int.tryParse(rows.first['value'] as String) ?? 0;
  }

  int _nonNegativeInt(Object? value, String field) {
    if (value is! int || value < 0) {
      throw FormatException('$field must be a non-negative integer');
    }
    return value;
  }

  bool _isNullableInt(Object? value) => value == null || value is int;

  int _deletedAtOrder(int? timestamp) => timestamp ?? -1;

  int _maxInt(int first, int second) => first >= second ? first : second;

  Future<void> _cleanupAfterTransaction(Set<String> imageSources) async {
    for (final imageSrc in imageSources) {
      final references = await _appDatabase.database.query(
        'product',
        columns: ['id'],
        where: 'image_src = ? AND deleted_at IS NULL',
        whereArgs: [imageSrc],
        limit: 1,
      );
      if (references.isEmpty) await _imageStorage.delete(imageSrc);
    }
  }
}
