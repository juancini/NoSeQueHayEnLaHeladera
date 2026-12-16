import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/data/drawing_image_storage.dart';

void main() {
  late Directory documents;
  late DrawingImageStorage storage;

  setUp(() async {
    documents = await Directory.systemTemp.createTemp('heladera-drawings-');
    storage = DrawingImageStorage(documentsDirectory: () async => documents);
  });

  tearDown(() async {
    if (await documents.exists()) await documents.delete(recursive: true);
  });

  test('stores PNG bytes under their content hash and reads verified files', () async {
    final bytes = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 1, 2]);

    final imageSrc = await storage.save(bytes);

    expect(imageSrc, matches(RegExp(r'^drawings/[0-9a-f]{64}\.png$')));
    expect(await storage.availableHashes([imageSrc]), {imageSrc.split('/').last.split('.').first});
    expect(await storage.readHash(imageSrc.split('/').last.split('.').first), bytes);
    expect(await storage.read(imageSrc), bytes);
    expect(await storage.read('drawings/../not-an-image.png'), isNull);
  });

  test('keeps SVG stickers next to PNG drawings', () async {
    final svg = utf8.encode('<svg></svg>');
    final png = Uint8List.fromList([137, 80, 78, 71]);

    final svgSrc = await storage.save(svg);
    final pngSrc = await storage.save(png);
    final svgHash = storage.hashFromSource(svgSrc)!;

    expect(svgSrc, 'drawings/$svgHash.svg');
    expect(pngSrc, endsWith('.png'));
    expect(
      await storage.availableHashes([svgSrc, pngSrc, 'drawings/${'a' * 64}.svg']),
      {svgHash, storage.hashFromSource(pngSrc)},
    );
    expect(await storage.readHash(svgHash), svg);

    await storage.delete(svgSrc);
    expect(await storage.read(svgSrc), isNull);
    expect(await storage.read(pngSrc), png);

    // A download only carries the hash, so the type comes from the contents.
    await storage.storeDownloaded(svgHash, svg);
    expect(await storage.read(svgSrc), svg);
  });

  test('a damaged file counts as missing until it is saved again', () async {
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    final imageSrc = await storage.save(bytes);
    final hash = storage.hashFromSource(imageSrc)!;
    await File('${documents.path}/$imageSrc').writeAsBytes([1, 2]);

    // As after opening the app again.
    final reopened =
        DrawingImageStorage(documentsDirectory: () async => documents);
    expect(await reopened.read(imageSrc), isNull);
    expect(await reopened.readHash(hash), isNull);
    expect(await reopened.availableHashes([imageSrc]), isEmpty);

    await reopened.save(bytes);
    expect(await reopened.read(imageSrc), bytes);
  });

  test('a drawing can be deleted while it is being read', () async {
    for (var i = 0; i < 100; i++) {
      final bytes = Uint8List.fromList([1, 2, i]);
      final imageSrc = await storage.save(bytes);
      final reads = [for (var j = 0; j < 4; j++) storage.read(imageSrc)];
      await storage.delete(imageSrc);
      for (final read in await Future.wait(reads)) {
        expect(read, anyOf(isNull, bytes));
      }
    }
  });

  test('deleting a drawing twice at once is fine', () async {
    final imageSrc = await storage.save(Uint8List.fromList([1, 2, 3]));
    await Future.wait([storage.delete(imageSrc), storage.delete(imageSrc)]);
    expect(await storage.read(imageSrc), isNull);
  });

  test('rejects a mismatched hash and keeps valid re-uploads idempotent', () async {
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    final imageSrc = await storage.save(bytes);
    final hash = storage.hashFromSource(imageSrc)!;
    final file = File('${documents.path}/drawings/$hash.png');
    final before = await file.readAsBytes();

    await storage.storeDownloaded(hash, bytes);
    expect(await file.readAsBytes(), before);
    await expectLater(
      storage.storeDownloaded(hash, Uint8List.fromList([4, 3, 2, 1])),
      throwsFormatException,
    );
    expect(await file.readAsBytes(), before);
  });
}
