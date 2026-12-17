class SyncMergeEngine {
  const SyncMergeEngine._();

  static Map<String, Object?> mergeProduct({
    required Map<String, Object?> local,
    required Map<String, Object?> incoming,
  }) {
    final winner = _metadataWins(local, incoming) ? local : incoming;
    final sticker = _stickerWins(local, incoming) ? local : incoming;
    return {
      'id': local['id'],
      // Products don't move between lists.
      'list_id': local['list_id'],
      'name': winner['name'],
      'lasts_days': winner['lasts_days'],
      'last_bought_at': _maxTimestamp(
        local['last_bought_at'] as int?,
        incoming['last_bought_at'] as int?,
      ),
      'last_emptied_at': _maxTimestamp(
        local['last_emptied_at'] as int?,
        incoming['last_emptied_at'] as int?,
      ),
      'updated_at': winner['updated_at'],
      'deleted_at': winner['deleted_at'],
      'last_writer_member_id': winner['last_writer_member_id'],
      'image_src': sticker['image_src'],
      'image_updated_at': sticker['image_updated_at'],
    };
  }

  /// The drawing of a person, apart from their name: the newest one wins, and a
  /// row without one never erases it. It is the same rule as for products.
  static Map<String, Object?> newestDrawing(
    Map<String, Object?> local,
    Map<String, Object?> incoming,
  ) {
    final winner = _stickerWins(local, incoming) ? local : incoming;
    return {
      'image_src': winner['image_src'],
      'image_updated_at': winner['image_updated_at'],
    };
  }

  /// Whether [incoming] was written after the row it would replace.
  static bool isNewer(
    Map<String, Object?> incoming, {
    required Map<String, Object?> than,
  }) =>
      !_metadataWins(than, incoming);

  static bool _metadataWins(
    Map<String, Object?> local,
    Map<String, Object?> incoming,
  ) {
    final localUpdatedAt = local['updated_at'] as int;
    final incomingUpdatedAt = incoming['updated_at'] as int;
    if (localUpdatedAt != incomingUpdatedAt) {
      return localUpdatedAt > incomingUpdatedAt;
    }
    final localWriter = local['last_writer_member_id'] as String? ?? '';
    final incomingWriter = incoming['last_writer_member_id'] as String? ?? '';
    return localWriter.compareTo(incomingWriter) >= 0;
  }

  /// The newest sticker wins independently of name, duration and deletion.
  ///
  /// A row without an image never wins over one that has it: phones leave the
  /// image out when they don't hold its file. Drawings made before stickers
  /// could be changed have no timestamp and count as the oldest.
  static bool _stickerWins(
    Map<String, Object?> local,
    Map<String, Object?> incoming,
  ) {
    final localImage = local['image_src'] as String?;
    final incomingImage = incoming['image_src'] as String?;
    if (incomingImage == null) return true;
    if (localImage == null) return false;
    final localUpdatedAt = local['image_updated_at'] as int? ?? 0;
    final incomingUpdatedAt = incoming['image_updated_at'] as int? ?? 0;
    if (localUpdatedAt != incomingUpdatedAt) {
      return localUpdatedAt > incomingUpdatedAt;
    }
    return localImage.compareTo(incomingImage) >= 0;
  }

  static int? _maxTimestamp(int? first, int? second) {
    if (first == null) return second;
    if (second == null) return first;
    return first >= second ? first : second;
  }
}
