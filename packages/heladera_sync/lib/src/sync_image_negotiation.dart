import 'drawing_store.dart';

class SyncImageNegotiation {
  const SyncImageNegotiation._();

  static final _hash = RegExp(r'^[0-9a-f]{64}$');

  static List<String> missingHashes({
    required Iterable<String> referenced,
    required Iterable<String> available,
  }) {
    final availableSet = available.toSet();
    return referenced
        .where((hash) => !availableSet.contains(hash))
        .toSet()
        .toList()
      ..sort();
  }

  static List<String> readHashes(Object? value) {
    if (value is! List || value.any((entry) => entry is! String)) {
      throw const FormatException('La lista de imágenes no es válida');
    }
    final hashes = value.cast<String>();
    if (hashes.any((hash) => !_hash.hasMatch(hash))) {
      throw const FormatException('La lista contiene un hash inválido');
    }
    return hashes;
  }

  /// The tables whose rows can have a drawing. Older versions only know the one of
  /// products, and say so by not saying `member_images`.
  static const _drawn = {'product', 'member'};

  /// The same changes, where rows whose drawing isn't [available] say nothing
  /// about it.
  static List<Map<String, Object?>> withoutMissingImages(
    Object? changes,
    Set<String> available,
    DrawingStore images,
  ) {
    if (changes is! List) throw const FormatException('changes must be a list');
    return changes.map((change) {
      if (change is! Map ||
          change['table'] is! String ||
          change['row'] is! Map) {
        throw const FormatException('Invalid change record');
      }
      final table = change['table'] as String;
      final row = Map<String, Object?>.from(change['row'] as Map);
      if (_drawn.contains(table) && row['image_src'] != null) {
        final source = row['image_src'];
        final hash = source is String ? images.hashFromSource(source) : null;
        if (hash == null) throw const FormatException('Invalid image');
        if (!available.contains(hash)) {
          row['image_src'] = null;
          row['image_updated_at'] = null;
        }
      }
      return {'table': table, 'row': row};
    }).toList();
  }

  /// The drawings that [changes] need.
  static Set<String> referenced(
    List<Map<String, Object?>> changes,
    DrawingStore images, {
    bool ofPeople = true,
  }) =>
      {
        for (final change in changes)
          if (change['table'] == 'product' ||
              ofPeople && change['table'] == 'member')
            if (images.hashFromSource(
              (change['row']! as Map)['image_src'] as String?,
            )
                case final hash?)
              hash,
      };
}
