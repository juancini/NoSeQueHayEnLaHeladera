import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'drawing_store.dart';
import 'sync_client.dart';
import 'sync_image_negotiation.dart';
import 'sync_store.dart';

/// The half of a sync that answers. `SyncClient` is the one that asks.
///
/// Whoever uses it has already checked who is asking.
class SyncHost {
  SyncHost(
    this._store,
    this._images, {
    DateTime Function() now = DateTime.now,
    int maxSnapshots = 8,
  })  : _now = now,
        _maxSnapshots = maxSnapshots;

  final SyncStore _store;
  final DrawingStore _images;
  final DateTime Function() _now;

  /// How many syncs can be halfway at once.
  final int _maxSnapshots;
  final Map<String, _Snapshot> _snapshots = {};
  int _generation = 0;

  /// Drawings that arrived for an exchange that didn't happen yet. If it gets
  /// cut off, they don't have to travel again.
  final Set<String> _received = {};

  /// The last exchange that started. They go one at a time.
  Future<void> _lastExchange = Future.value();

  static const _snapshotLife = Duration(minutes: 5);

  /// Forgets what was being negotiated and interrupts what was being exchanged.
  void reset() {
    _generation++;
    _snapshots.clear();
    _received.clear();
  }

  /// Says what [memberId] is missing and which drawings have to travel first.
  /// Nothing changes on this device yet.
  Future<Map<String, Object?>> negotiate(
    String memberId,
    Map<String, Object?> request,
  ) async {
    final since = request['since'];
    if (since is! int || since < 0) {
      throw const FormatException('Invalid manifest cursor');
    }
    // Older versions don't ask for parts, as they wouldn't ask for the next.
    final maxRows = request['max_rows'];
    if (maxRows != null && (maxRows is! int || maxRows < 1)) {
      throw const FormatException('Invalid number of rows');
    }
    final clientHashes =
        SyncImageNegotiation.readHashes(request['image_hashes']).toSet();
    final clientChanges = SyncImageNegotiation.withoutMissingImages(
      request['changes'],
      clientHashes,
      _images,
    );
    final snapshot =
        await _store.snapshotAfter(since, maxRows: maxRows as int?);
    final hostHashes = await _store.availableImageHashes();
    final hostChanges = SyncImageNegotiation.withoutMissingImages(
      snapshot.changes,
      hostHashes,
      _images,
    );
    final uploadToServer = SyncImageNegotiation.missingHashes(
      referenced: SyncImageNegotiation.referenced(clientChanges, _images),
      available: {...hostHashes, ..._received},
    );
    final uploadToClient = SyncImageNegotiation.missingHashes(
      referenced: SyncImageNegotiation.referenced(
        hostChanges,
        _images,
        // An older version takes one it doesn't expect for a mistake.
        ofPeople: request['member_images'] == true,
      ),
      available: clientHashes,
    );
    final snapshotId = base64UrlEncode(
      List<int>.generate(24, (_) => Random.secure().nextInt(256)),
    );
    _snapshots[snapshotId] = _Snapshot(
      usedAt: _now(),
      memberId: memberId,
      request: {...request, 'changes': clientChanges},
      changes: hostChanges,
      cursor: snapshot.cursor,
      uploadToServer: uploadToServer,
      uploadToClient: uploadToClient,
    );
    _prune();
    return {
      'snapshot_id': snapshotId,
      'changes': hostChanges,
      'cursor': snapshot.cursor,
      'more': snapshot.more,
      'upload_to_server': uploadToServer,
      'upload_to_client': uploadToClient,
    };
  }

  Future<void> receiveImage(
    String memberId,
    String hash,
    Uint8List bytes,
  ) async {
    if (!_isNegotiated(memberId, hash, (snapshot) => snapshot.uploadToServer)) {
      throw const FormatException('Image was not requested by a manifest');
    }
    await _images.storeDownloaded(hash, bytes);
    _received.add(hash);
  }

  /// Null when [memberId] has no reason to ask for it.
  Future<Uint8List?> imageFor(String memberId, String hash) async {
    if (!_isNegotiated(memberId, hash, (snapshot) => snapshot.uploadToClient)) {
      return null;
    }
    // Another device may have deleted its product since the negotiation.
    return await _images.readHash(hash) ??
        (throw const SyncInterruptedException());
  }

  /// Saves what was negotiated.
  ///
  /// One at a time, so that an exchange that deletes a drawing can't do it when
  /// another one has just checked that it is here.
  Future<Map<String, Object?>> exchange(
    String memberId,
    Map<String, Object?> request,
  ) {
    final generation = _generation;
    final exchange =
        _lastExchange.then((_) => _exchange(memberId, request, generation));
    _lastExchange = exchange.then((_) {}, onError: (_) {});
    return exchange;
  }

  Future<Map<String, Object?>> _exchange(
    String memberId,
    Map<String, Object?> request,
    int generation,
  ) async {
    if (generation != _generation) throw const SyncInterruptedException();
    final snapshotId = request['snapshot_id'];
    if (snapshotId is! String) {
      throw const FormatException('An image manifest is required before sync');
    }
    final snapshot = _snapshots[snapshotId];
    if (snapshot == null ||
        snapshot.memberId != memberId ||
        _isExpired(snapshot)) {
      throw const FormatException('The image manifest expired');
    }
    final rows = {...request}..remove('snapshot_id');
    if (jsonEncode(rows) != jsonEncode(snapshot.request)) {
      throw const FormatException('Sync rows differ from image manifest');
    }
    // Also the ones that were here and didn't have to travel.
    final sources = {
      for (final change in snapshot.request['changes']! as List)
        if (((change as Map)['row'] as Map)['image_src']
            case final String source)
          source,
    };
    final needed = {
      for (final source in sources) _images.hashFromSource(source)
    };
    final missing = needed.difference(await _images.availableHashes(sources));
    if (missing.isNotEmpty) {
      _received.removeAll(missing);
      throw const SyncInterruptedException();
    }
    if (generation != _generation) throw const SyncInterruptedException();
    final response = await _store.exchange(
      memberId,
      rows,
      responseChanges: snapshot.changes,
      responseCursor: snapshot.cursor,
    );
    _snapshots.remove(snapshotId);
    _received.removeAll(needed);
    return response;
  }

  bool _isNegotiated(
    String memberId,
    String hash,
    List<String> Function(_Snapshot snapshot) hashes,
  ) {
    for (final snapshot in _snapshots.values) {
      if (snapshot.memberId == memberId &&
          !_isExpired(snapshot) &&
          hashes(snapshot).contains(hash)) {
        // Many drawings can take longer than a negotiation lasts.
        snapshot.usedAt = _now();
        return true;
      }
    }
    return false;
  }

  bool _isExpired(_Snapshot snapshot) =>
      _now().difference(snapshot.usedAt) > _snapshotLife;

  void _prune() {
    _snapshots.removeWhere((_, snapshot) => _isExpired(snapshot));
    while (_snapshots.length > _maxSnapshots) {
      // They are in the order in which they were made.
      _snapshots.remove(_snapshots.keys.first);
    }
  }
}

/// What was offered to a device, so it gets exactly that.
class _Snapshot {
  _Snapshot({
    required this.usedAt,
    required this.memberId,
    required this.request,
    required this.changes,
    required this.cursor,
    required this.uploadToServer,
    required this.uploadToClient,
  });

  DateTime usedAt;
  final String memberId;
  final Map<String, Object?> request;
  final List<Map<String, Object?>> changes;
  final int cursor;
  final List<String> uploadToServer;
  final List<String> uploadToClient;
}
