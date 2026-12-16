import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

/// Stores drawings under the SHA-256 of their contents: SVG for stickers drawn
/// in the app now, PNG for the ones drawn before stickers were vectors.
class DrawingStore {
  DrawingStore({required Future<Directory> Function() documentsDirectory})
      : _documentsDirectory = documentsDirectory;

  final Future<Directory> Function() _documentsDirectory;

  static const _extensions = ['svg', 'png'];
  static final _hashPattern = RegExp(r'^[0-9a-f]{64}$');
  static final _sourcePattern =
      RegExp(r'^drawings/([0-9a-f]{64})\.(?:png|svg)$');

  /// Files whose contents matched their name. Reading them all again for every
  /// sync would take seconds with thousands of drawings.
  final Set<String> _checked = {};

  Future<Directory> _directory() async {
    final documents = await _documentsDirectory();
    final directory = Directory(path.join(documents.path, 'drawings'));
    await directory.create(recursive: true);
    return directory;
  }

  String? hashFromSource(String? imageSrc) {
    if (imageSrc == null) return null;
    return _sourcePattern.firstMatch(imageSrc)?.group(1);
  }

  /// Whether [bytes] hold an SVG sticker rather than a PNG drawing.
  static bool isSvg(Uint8List bytes) {
    const prefix = '<svg';
    if (bytes.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[i] != prefix.codeUnitAt(i)) return false;
    }
    return true;
  }

  Future<String> save(Uint8List bytes) async {
    final hash = sha256.convert(bytes).toString();
    final fileName = _fileName(hash, bytes);
    final directory = await _directory();
    final target = File(path.join(directory.path, fileName));
    if (await _readVerified(target, hash) == null) {
      await _writeAtomically(target, bytes);
    }
    return 'drawings/$fileName';
  }

  /// The ones among [imageSources] whose file is here and intact, as hashes.
  Future<Set<String>> availableHashes(Iterable<String> imageSources) async {
    final directory = await _directory();
    final hashes = <String>{};
    for (final imageSrc in imageSources) {
      final hash = hashFromSource(imageSrc);
      if (hash == null || hashes.contains(hash)) continue;
      final file =
          File(path.join(directory.path, path.posix.basename(imageSrc)));
      final isHere = _checked.contains(file.path)
          ? await file.exists()
          : await _readVerified(file, hash) != null;
      if (isHere) hashes.add(hash);
    }
    return hashes;
  }

  Future<Uint8List?> readHash(String hash) async {
    if (!_hashPattern.hasMatch(hash)) {
      throw ArgumentError.value(hash, 'hash', 'Invalid drawing hash');
    }
    final directory = await _directory();
    for (final extension in _extensions) {
      final file = File(path.join(directory.path, '$hash.$extension'));
      final bytes = await _readVerified(file, hash);
      if (bytes != null) return bytes;
    }
    return null;
  }

  /// Reads the drawing a product points to, or null when it is not available.
  Future<Uint8List?> read(String? imageSrc) async {
    final hash = hashFromSource(imageSrc);
    if (hash == null) return null;
    return _readVerified(await _fileFor(imageSrc!), hash);
  }

  Future<void> storeDownloaded(String hash, Uint8List bytes) async {
    if (!_hashPattern.hasMatch(hash) ||
        sha256.convert(bytes).toString() != hash) {
      throw const FormatException('Drawing hash does not match its contents');
    }
    final directory = await _directory();
    await _writeAtomically(
      File(path.join(directory.path, _fileName(hash, bytes))),
      bytes,
    );
  }

  Future<void> delete(String? imageSrc) async {
    if (hashFromSource(imageSrc) == null) return;
    final file = await _fileFor(imageSrc!);
    _checked.remove(file.path);
    try {
      await file.delete();
    } on PathNotFoundException {
      // Someone else deleted it at the same time.
    }
  }

  String _fileName(String hash, Uint8List bytes) =>
      '$hash.${isSvg(bytes) ? 'svg' : 'png'}';

  Future<File> _fileFor(String imageSrc) async {
    final directory = await _directory();
    return File(path.join(directory.path, path.posix.basename(imageSrc)));
  }

  Future<Uint8List?> _readVerified(File file, String hash) async {
    // Looking first if it exists is not enough: it can be deleted in between.
    final Uint8List bytes;
    try {
      bytes = await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
    if (sha256.convert(bytes).toString() != hash) return null;
    _checked.add(file.path);
    return bytes;
  }

  Future<void> _writeAtomically(File target, Uint8List bytes) async {
    final temporary = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.part',
    );
    try {
      await temporary.writeAsBytes(bytes, flush: true);
      await temporary.rename(target.path);
    } catch (_) {
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    }
  }
}
