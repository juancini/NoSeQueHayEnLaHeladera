import 'package:flutter_test/flutter_test.dart';
import 'package:heladera_sync/heladera_sync.dart';

Map<String, Object?> row({
  required String name,
  required int updatedAt,
  required String writer,
  int? boughtAt,
  int? emptiedAt,
  int? deletedAt,
  String? imageSrc,
  int? imageUpdatedAt,
  int lastsDays = 3,
}) =>
    {
      'id': 'milk',
      'list_id': 'list',
      'name': name,
      'lasts_days': lastsDays,
      'last_bought_at': boughtAt,
      'last_emptied_at': emptiedAt,
      'updated_at': updatedAt,
      'deleted_at': deletedAt,
      'last_writer_member_id': writer,
      'image_src': imageSrc,
      'image_updated_at': imageUpdatedAt,
    };

void main() {
  group('SyncMergeEngine.mergeProduct', () {
    test('keeps the newest bought and emptied timestamps from either device',
        () {
      final merged = SyncMergeEngine.mergeProduct(
        local: row(name: 'Leche', updatedAt: 1, writer: 'a', boughtAt: 100),
        incoming: row(name: 'Leche', updatedAt: 1, writer: 'b', emptiedAt: 200),
      );

      expect(merged['last_bought_at'], 100);
      expect(merged['last_emptied_at'], 200);

      // Also when both have them, whichever was edited last.
      final older = row(
          name: 'Leche', updatedAt: 9, writer: 'a', boughtAt: 10, emptiedAt: 20);
      final newer = row(
          name: 'Leche', updatedAt: 1, writer: 'b', boughtAt: 40, emptiedAt: 30);
      for (final (local, incoming) in [(older, newer), (newer, older)]) {
        final both =
            SyncMergeEngine.mergeProduct(local: local, incoming: incoming);
        expect(both['last_bought_at'], 40);
        expect(both['last_emptied_at'], 30);
      }
    });

    test('chooses metadata by updated time then writer id', () {
      final merged = SyncMergeEngine.mergeProduct(
        local: row(name: 'Leche entera', updatedAt: 10, writer: 'a'),
        incoming: row(name: 'Leche', updatedAt: 10, writer: 'b', lastsDays: 5),
      );

      expect(merged['name'], 'Leche');
      expect(merged['lasts_days'], 5);
    });

    test('a newer edit wins over an older delete', () {
      final merged = SyncMergeEngine.mergeProduct(
        local: row(name: 'Leche', updatedAt: 11, writer: 'a'),
        incoming: row(name: 'Leche', updatedAt: 10, writer: 'b', deletedAt: 10),
      );

      expect(merged['deleted_at'], isNull);
    });

    test('is idempotent when the merged row is merged again', () {
      final local =
          row(name: 'Leche', updatedAt: 10, writer: 'a', boughtAt: 20);
      final incoming =
          row(name: 'Leche', updatedAt: 11, writer: 'b', emptiedAt: 25);
      final once =
          SyncMergeEngine.mergeProduct(local: local, incoming: incoming);
      final twice =
          SyncMergeEngine.mergeProduct(local: once, incoming: incoming);

      expect(twice, once);
    });

    test('keeps an untimed local image and adopts one it lacks', () {
      final fromPeer = row(
        name: 'Leche',
        updatedAt: 2,
        writer: 'b',
        imageSrc: 'drawings/${'a' * 64}.png',
      );
      final local = row(
        name: 'Leche',
        updatedAt: 1,
        writer: 'a',
        imageSrc: 'drawings/${'b' * 64}.png',
      );

      expect(
        SyncMergeEngine.mergeProduct(
            local: local, incoming: fromPeer)['image_src'],
        'drawings/${'b' * 64}.png',
      );
      expect(
        SyncMergeEngine.mergeProduct(
          local: row(name: 'Leche', updatedAt: 1, writer: 'a'),
          incoming: fromPeer,
        )['image_src'],
        'drawings/${'a' * 64}.png',
      );
    });

    test('the newest sticker wins in any order, apart from other edits', () {
      final rows = [
        row(
          name: 'Nombre más nuevo',
          updatedAt: 9,
          writer: 'a',
          imageSrc: 'drawings/${'c' * 64}.png',
        ),
        row(
          name: 'Leche',
          updatedAt: 1,
          writer: 'b',
          imageSrc: 'drawings/${'a' * 64}.svg',
          imageUpdatedAt: 20,
        ),
        row(
          name: 'Leche',
          updatedAt: 2,
          writer: 'c',
          imageSrc: 'drawings/${'b' * 64}.svg',
          imageUpdatedAt: 10,
        ),
        // A phone that doesn't hold the file sends the row without it.
        row(name: 'Leche', updatedAt: 8, writer: 'd'),
      ];
      Map<String, Object?> merge(List<int> order) => order
          .map((index) => rows[index])
          .reduce((local, incoming) =>
              SyncMergeEngine.mergeProduct(local: local, incoming: incoming));

      for (final order in _permutations([0, 1, 2, 3])) {
        final merged = merge(order);
        expect(merged['image_src'], 'drawings/${'a' * 64}.svg');
        expect(merged['image_updated_at'], 20);
        expect(merged['name'], 'Nombre más nuevo');
        expect(merge([...order, ...order]), merged);
      }
    });

    test('stickers changed at the same instant settle on the same one', () {
      final first = row(
        name: 'Leche',
        updatedAt: 1,
        writer: 'a',
        imageSrc: 'drawings/${'a' * 64}.svg',
        imageUpdatedAt: 10,
      );
      final second = row(
        name: 'Leche',
        updatedAt: 1,
        writer: 'a',
        imageSrc: 'drawings/${'b' * 64}.svg',
        imageUpdatedAt: 10,
      );

      expect(
        SyncMergeEngine.mergeProduct(local: first, incoming: second),
        SyncMergeEngine.mergeProduct(local: second, incoming: first),
      );
    });
  });
}

Iterable<List<int>> _permutations(List<int> items) sync* {
  if (items.length < 2) {
    yield items;
    return;
  }
  for (final item in items) {
    for (final rest
        in _permutations(items.where((other) => other != item).toList())) {
      yield [item, ...rest];
    }
  }
}
