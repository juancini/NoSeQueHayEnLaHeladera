import 'package:sqflite_common/sqlite_api.dart';

import 'drawing_store.dart';
import 'household_database.dart';
import 'sync_client.dart';
import 'sync_merge_engine.dart';

/// Changes up to [cursor]. With [more], there are others after it.
typedef ChangesPart = ({
  int cursor,
  List<Map<String, Object?>> changes,
  bool more,
});

/// Reads what another device doesn't know yet and merges what it sends.
class SyncStore {
  SyncStore(
    this._appDatabase, {
    required DrawingStore imageStorage,
    this.lastSyncName = 'last_sync_at',
  }) : _imageStorage = imageStorage;

  /// Where in `local_state` to note when it last worked. Each way of syncing has
  /// its own.
  final String lastSyncName;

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
    final database = _appDatabase.database;
    final products = await database.query(
      'product',
      columns: ['image_src'],
      where: 'image_src IS NOT NULL AND $_isShared',
      whereArgs: [householdId],
    );
    final members = await database.query(
      'member',
      columns: ['image_src'],
      where: 'image_src IS NOT NULL AND household_id = ?',
      whereArgs: [householdId],
    );
    return _imageStorage.availableHashes([
      for (final row in [...products, ...members]) row['image_src']! as String,
    ]);
  }

  Future<String?> get householdId async {
    final rows = await _appDatabase.database.query('household', limit: 1);
    return rows.isEmpty ? null : rows.first['id'] as String?;
  }

  /// What to ask a device, with at most about [maxRows] changes for it. When
  /// some were left for later, `more` is true.
  ///
  /// With [householdId], only if it is still the one of this device.
  Future<Map<String, Object?>> requestFor(
    String peerAddress, {
    String? peerId,
    int? maxRows,
    String? householdId,
  }) async {
    return _appDatabase.database.transaction((transaction) async {
      await _checkHousehold(transaction, householdId);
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
      final part = await _changesAfter(transaction, pushCursor, maxRows);
      return {
        'since': pullCursor,
        'cursor': part.cursor,
        'changes': part.changes,
        'more': part.more,
      };
    });
  }

  /// What changed here after [since], or the first [maxRows] or so.
  Future<ChangesPart> snapshotAfter(int since, {int? maxRows}) async {
    return _appDatabase.database.transaction((transaction) async {
      if (since > await _currentSequence(transaction)) {
        throw const FormatException('since cursor is ahead of this device');
      }
      return _changesAfter(transaction, since, maxRows);
    });
  }

  Future<Map<String, Object?>> exchange(
    String senderId,
    Map<String, Object?> request, {
    required List<Map<String, Object?>> responseChanges,
    required int responseCursor,
  }) async {
    final since = _nonNegativeInt(request['since'], 'since');
    final senderCursor = _nonNegativeInt(request['cursor'], 'cursor');
    final changes = _readChangeList(request['changes']);
    final cleanupImages = <String>{};
    var senderKnows = responseCursor;
    await _appDatabase.database.transaction((transaction) async {
      final currentSequence = await _currentSequence(transaction);
      if (since > currentSequence) {
        throw const FormatException('since cursor is ahead of this device');
      }
      if (responseCursor > currentSequence) {
        throw const FormatException('Snapshot cursor is ahead of this device');
      }
      final knownThrough =
          await _applyChanges(transaction, changes, cleanupImages);
      // If nothing else changed here since the answer was prepared, what was
      // just saved came from the sender, who doesn't need it back.
      if (currentSequence == responseCursor) senderKnows = knownThrough;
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
          // The answer can get lost, so what is in it doesn't count yet. The
          // next question says how far the sender really got.
          'push_cursor': _maxInt(
            oldPeer['push_cursor'] as int? ?? 0,
            since == responseCursor ? senderKnows : since,
          ),
          'address': oldPeer['address'],
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await _recordSuccessfulSync(transaction);
    });
    _appDatabase.notifyChanged(local: false);
    await _cleanupAfterTransaction(cleanupImages);
    return {
      'changes': responseChanges,
      'cursor': responseCursor,
      // Older versions don't look at it, and get their own changes back once.
      'known_through': senderKnows,
    };
  }

  Future<void> applyResponse({
    required String peerId,
    required String peerAddress,
    required Map<String, Object?> response,
    required int sentThrough,
    String? householdId,
  }) async {
    final cursor = _nonNegativeInt(response['cursor'], 'cursor');
    final knownThrough =
        _nonNegativeInt(response['known_through'] ?? cursor, 'known_through');
    final changes = _readChangeList(response['changes']);
    final cleanupImages = <String>{};
    await _appDatabase.database.transaction((transaction) async {
      await _checkHousehold(transaction, householdId);
      final currentSequence = await _currentSequence(transaction);
      final peerKnows =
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
            _maxInt(cursor, knownThrough),
          ),
          'push_cursor': _maxInt(
            oldPeer['push_cursor'] as int? ?? 0,
            // The same as in [exchange]: what just arrived doesn't go back.
            currentSequence == sentThrough ? peerKnows : sentThrough,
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
      whereArgs: [lastSyncName],
      limit: 1,
    );
    final previous = rows.isEmpty
        ? 0
        : int.tryParse(rows.first['value'] as String? ?? '') ?? 0;
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await transaction.insert(
      'local_state',
      {
        'key': lastSyncName,
        'value': '${now > previous ? now : previous}',
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// What another device doesn't know yet: the shared rows written here after
  /// [sequence], oldest first.
  ///
  /// Every row saved here gets the next number of a counter, its `seq`. So "what
  /// is new since 40?" means "the rows with a `seq` over 40".
  ///
  /// With [maxRows] it returns only the first part, and says if there is more.
  Future<ChangesPart> _changesAfter(
    Transaction transaction,
    int sequence,
    int? maxRows,
  ) async {
    // The last number given so far. Whoever gets everything is up to here.
    final current = await _currentSequence(transaction);

    // Without a household nothing is shared, so there is nothing to tell.
    final householdId = await _householdId(transaction);
    if (householdId == null) {
      return (
        cursor: current,
        changes: const <Map<String, Object?>>[],
        more: false,
      );
    }

    // Everything starts from the lists of the household, so private lists and
    // their products can't get here. There are few lists, so no limit.
    final lists = await transaction.query(
      'list',
      where: 'household_id = ? AND seq > ?',
      whereArgs: [householdId, sequence],
    );
    // Only products of those lists. Deleted ones are included: their row says
    // when they were deleted, and the others have to hear about it.
    //
    // Asking for one row more than needed tells if something is left.
    final products = await transaction.query(
      'product',
      where: '$_isShared AND seq > ?',
      whereArgs: [householdId, sequence],
      orderBy: 'seq ASC',
      limit: maxRows == null ? null : maxRows + 1,
    );
    // The people of the household, in the same way.
    final members = await transaction.query(
      'member',
      where: 'household_id = ? AND seq > ?',
      whereArgs: [householdId, sequence],
      orderBy: 'seq ASC',
      limit: maxRows == null ? null : maxRows + 1,
    );

    // All together, each with the name of its table, in the order they were
    // written.
    final rows = [
      for (final row in lists) ('list', row),
      for (final row in products) ('product', row),
      for (final row in members) ('member', row),
    ]..sort((a, b) => (a.$2['seq']! as int).compareTo(b.$2['seq']! as int));

    // If they don't fit in this part, cut after the last one that does. The next
    // part starts from its number. If they all fit, this reaches the end.
    final more = maxRows != null && rows.length > maxRows;
    final cursor = more ? rows[maxRows - 1].$2['seq']! as int : current;

    return (
      cursor: cursor,
      changes: [
        for (final (table, row) in rows)
          // Rows after the cut wait for the next part, except lists. A product
          // is refused when its list hasn't arrived, and a list can have changed
          // after its products. A list sent twice does no harm.
          if (table == 'list' || (row['seq']! as int) <= cursor)
            {
              'table': table,
              'row': {...row}
                // The number only means something on this device.
                ..remove('seq')
                // Products don't use this column any more: their list says it.
                ..removeWhere(
                  (column, _) => table == 'product' && column == 'household_id',
                ),
            },
      ],
      more: more,
    );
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

  /// Returns up to which sequence number the sender knows everything written
  /// here: all of it, or up to the first row that didn't end up as it was sent.
  Future<int> _applyChanges(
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
    var knownThrough = await _currentSequence(transaction);
    var asSent = true;
    for (final change in [...lists, ...others]) {
      final incoming = change['row']! as Map<String, Object?>;
      switch (change['table']) {
        case 'list':
          await _applyList(transaction, currentHouseholdId, incoming);
        case 'product':
          asSent &= await _applyProduct(
            transaction,
            currentHouseholdId,
            incoming,
            cleanupImages,
          );
        case 'member':
          asSent &= await _applyMember(
            transaction,
            currentHouseholdId,
            incoming,
            cleanupImages,
          );
        default:
          throw const FormatException('Unsupported sync table');
      }
      if (asSent) knownThrough = await _currentSequence(transaction);
    }
    return knownThrough;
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

  /// Returns whether the sender knows what this device has now.
  Future<bool> _applyProduct(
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
    // It has its own sequence number already, so it isn't forgotten.
    if (existing != null && _sameProduct(existing, merged)) return true;
    final sequence = await _appDatabase.nextSequence(transaction);
    await transaction.insert(
      'product',
      {...merged, 'seq': sequence},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return _sameProduct(incoming, merged);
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
            _imageStorage.hashFromSource(row['image_src'] as String?) ==
                null)) {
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

  /// Returns whether the sender knows what this device has now.
  Future<bool> _applyMember(
    Transaction transaction,
    String householdId,
    Map<String, Object?> row,
    Set<String> cleanupImages,
  ) async {
    final imageSrc = row['image_src'];
    if (row['id'] is! String ||
        row['household_id'] != householdId ||
        row['name'] is! String ||
        (row['name'] as String).trim().isEmpty ||
        row['updated_at'] is! int ||
        !_isNullableInt(row['deleted_at']) ||
        !_isNullableInt(row['image_updated_at']) ||
        (imageSrc != null &&
            (imageSrc is! String ||
                _imageStorage.hashFromSource(imageSrc) == null))) {
      throw const FormatException('Invalid member row');
    }
    final incoming = <String, Object?>{
      for (final field in _memberFields) field: row[field],
      'name': (row['name'] as String).trim(),
    };
    final rows = await transaction.query(
      'member',
      where: 'id = ?',
      whereArgs: [incoming['id']],
      limit: 1,
    );
    final existing = rows.isEmpty ? null : rows.first;
    if (existing != null && existing['household_id'] != householdId) {
      throw const FormatException('Member belongs to another household');
    }
    final merged = existing == null
        ? {...incoming}
        : {
            ..._memberWins(existing, incoming) ? existing : incoming,
            ...SyncMergeEngine.newestDrawing(existing, incoming),
          };
    // Someone took this person off the list, but this is their phone and it is
    // still in the household. Saying so, later than that, brings them back.
    if (merged['deleted_at'] != null &&
        merged['id'] == await _localMemberId(transaction)) {
      merged['deleted_at'] = null;
      merged['updated_at'] = (merged['updated_at']! as int) + 1;
    }
    for (final image in [existing?['image_src'], incoming['image_src']]) {
      if (image is String && image != merged['image_src']) {
        cleanupImages.add(image);
      }
    }
    final drawing = merged['image_src'];
    if (merged['deleted_at'] != null && drawing is String) {
      cleanupImages.add(drawing);
    }
    bool isMerged(Map<String, Object?>? row) =>
        row != null &&
        _memberFields.every((field) => row[field] == merged[field]);
    if (isMerged(existing)) return true;
    await transaction.insert(
      'member',
      {
        for (final field in _memberFields) field: merged[field],
        'seq': await _appDatabase.nextSequence(transaction),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return isMerged(incoming);
  }

  static const _memberFields = [
    'id',
    'household_id',
    'name',
    'updated_at',
    'deleted_at',
    'image_src',
    'image_updated_at',
  ];

  /// Whether what [local] says, apart from the drawing, stays.
  bool _memberWins(Map<String, Object?> local, Map<String, Object?> incoming) {
    final byTime =
        (local['updated_at']! as int).compareTo(incoming['updated_at']! as int);
    if (byTime != 0) return byTime > 0;
    final byName =
        (local['name']! as String).compareTo(incoming['name']! as String);
    if (byName != 0) return byName > 0;
    return _deletedAtOrder(local['deleted_at'] as int?) >=
        _deletedAtOrder(incoming['deleted_at'] as int?);
  }

  /// Null on the server, which is nobody.
  Future<String?> _localMemberId(Transaction transaction) async {
    final rows = await transaction.query(
      'local_state',
      where: 'key = ?',
      whereArgs: ['member_id'],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  /// Someone can change household in the middle of a sync. Nothing of the new one
  /// may go to the old one, or the other way around.
  Future<void> _checkHousehold(
    Transaction transaction,
    String? expected,
  ) async {
    if (expected != null && await _householdId(transaction) != expected) {
      throw const SyncInterruptedException();
    }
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
      if (!await _appDatabase.isDrawingUsed(imageSrc)) {
        await _imageStorage.delete(imageSrc);
      }
    }
  }
}
