import 'dart:convert';
import 'dart:io';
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

/// The half of a sync that asks. `SyncHost` is the one that answers.
class SyncClient {
  const SyncClient(this._store, this._images);

  final SyncStore _store;
  final DrawingStore _images;

  /// Leaves everything as it was when [isCurrent] stops being true halfway.
  Future<void> syncWith(
    SyncPeer peer, {
    String address = '',
    required bool Function() isCurrent,
  }) async {
    final peerId = await peer.identify();
    if (!isCurrent()) return;
    final request = await _store.requestFor(address, peerId: peerId);
    final available = await _store.availableImageHashes();
    final outgoing = SyncImageNegotiation.withoutMissingImages(
      request['changes'],
      available,
      _images,
    );
    request['changes'] = outgoing;
    request['image_hashes'] = available.toList()..sort();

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
        throw HttpException('Falta el dibujo $hash en este dispositivo');
      }
      await peer.sendImage(hash, bytes);
    }
    for (final hash in toGet) {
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
    if (!isCurrent()) return;
    await _store.applyResponse(
      peerId: peerId,
      peerAddress: address,
      response: response,
      sentThrough: request['cursor']! as int,
    );
  }
}
