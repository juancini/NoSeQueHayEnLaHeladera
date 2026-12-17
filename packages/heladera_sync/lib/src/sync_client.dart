import 'dart:convert';
import 'dart:typed_data';

import 'drawing_store.dart';
import 'sync_image_negotiation.dart';
import 'sync_store.dart';

/// Which messages a device understands. Both ends need the same one.
const syncProtocolVersion = 4;

/// The device at the other end of a sync, however it is reached.
abstract interface class SyncPeer {
  /// Checks that the other end is who it should be, and returns its id.
  Future<String> identify();

  /// Says what this device has and asks what the other one has.
  Future<Map<String, Object?>> negotiate(Map<String, Object?> request);

  Future<void> sendImage(String hash, Uint8List bytes);

  Future<Uint8List> getImage(String hash);

  /// Exchanges what was negotiated.
  Future<Map<String, Object?>> exchange(Map<String, Object?> request);
}

/// Something changed in the middle of a sync, on either side. Nothing was left
/// halfway, and starting the sync again works.
class SyncInterruptedException implements Exception {
  const SyncInterruptedException();

  @override
  String toString() => 'Algo cambió mientras se sincronizaba';
}

/// The half of a sync that asks. `SyncHost` is the one that answers.
class SyncClient {
  const SyncClient(this._store, this._images, {this.partRows = 500});

  /// A household with many products travels in parts of about this many rows.
  /// If the connection drops, the parts that arrived don't travel again.
  final int partRows;

  final SyncStore _store;
  final DrawingStore _images;

  /// Syncs [householdId], or the household of this device.
  ///
  /// Stops without saving anything else when [isCurrent] stops being true.
  Future<void> syncWith(
    SyncPeer peer, {
    String address = '',
    String? householdId,
    required bool Function() isCurrent,
  }) async {
    final household = householdId ?? await _store.householdId;
    final peerId = await peer.identify();
    var more = true;
    while (more && isCurrent()) {
      more = await _syncPart(peer, peerId, address, household, isCurrent);
    }
  }

  /// Returns whether something was left for another part, on either side.
  Future<bool> _syncPart(
    SyncPeer peer,
    String peerId,
    String address,
    String? householdId,
    bool Function() isCurrent,
  ) async {
    final request = await _store.requestFor(
      address,
      peerId: peerId,
      maxRows: partRows,
      householdId: householdId,
    );
    final available = await _store.availableImageHashes();
    final outgoing = SyncImageNegotiation.withoutMissingImages(
      request['changes'],
      available,
      _images,
    );
    request['changes'] = outgoing;
    request['max_rows'] = partRows;
    request['member_images'] = true;
    // Only the drawings these changes need: listing all of them took much more
    // than the changes. The other end may then offer some that are here.
    request['image_hashes'] =
        SyncImageNegotiation.referenced(outgoing, _images).toList()..sort();

    final manifest = await peer.negotiate(request);
    final snapshotId = manifest['snapshot_id'];
    final toSend =
        SyncImageNegotiation.readHashes(manifest['upload_to_server']);
    final toGet = SyncImageNegotiation.readHashes(manifest['upload_to_client']);
    final incoming = SyncImageNegotiation.withoutMissingImages(
      manifest['changes'],
      {...available, ...toGet},
      _images,
    );
    if (snapshotId is! String || snapshotId.isEmpty) {
      throw const FormatException('La negociación de imágenes no es válida');
    }
    if (!SyncImageNegotiation.referenced(outgoing, _images)
            .containsAll(toSend) ||
        !SyncImageNegotiation.referenced(incoming, _images)
            .containsAll(toGet)) {
      throw const FormatException(
        'La negociación solicita imágenes fuera de los cambios sincronizados',
      );
    }
    for (final hash in toSend) {
      final bytes = await _images.readHash(hash);
      if (bytes == null) {
        // Syncing with another device deleted its product in the meantime.
        throw const SyncInterruptedException();
      }
      await peer.sendImage(hash, bytes);
    }
    // Also the ones from a sync that was cut off before saving its changes.
    final here = await _images.availableHashes([
      for (final change in incoming)
        if ((change['row']! as Map)['image_src'] case final String source)
          source,
    ]);
    for (final hash in toGet) {
      if (here.contains(hash)) continue;
      await _images.storeDownloaded(hash, await peer.getImage(hash));
    }

    final response =
        await peer.exchange({...request, 'snapshot_id': snapshotId});
    if (response['cursor'] != manifest['cursor'] ||
        jsonEncode(response['changes']) != jsonEncode(manifest['changes'])) {
      throw const FormatException(
        'Las filas sincronizadas no coinciden con la negociación de imágenes',
      );
    }
    if (!isCurrent()) return false;
    await _store.applyResponse(
      peerId: peerId,
      peerAddress: address,
      response: response,
      sentThrough: request['cursor']! as int,
      householdId: householdId,
    );
    return request['more'] == true || manifest['more'] == true;
  }
}
