import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite_common/sqlite_api.dart';

import 'refusal.dart';
import 'registry.dart';

/// The lists of every home, each in its own folder. Nothing here looks for
/// something in more than one.
class HomeStore {
  HomeStore(this._root, this._factory, {DateTime Function() now = DateTime.now})
      : _now = now;

  /// Longer than a negotiation lasts, since closing a home forgets them.
  static const idleTime = Duration(minutes: 10);

  final Directory _root;
  final DatabaseFactory _factory;
  final DateTime Function() _now;
  final Map<String, Future<Home>> _open = {};
  final Map<String, Future<void>> _closing = {};

  /// After restoring a backup that includes the names of the copies: gives all of
  /// them a new one. No server may be using them. Returns how many there were.
  static Future<int> renameCopies(Directory root) async {
    var count = 0;
    if (!await root.exists()) return count;
    await for (final folder in root.list()) {
      final file = File(path.join(folder.path, _copyIdName));
      if (await file.exists()) {
        await file.delete();
        count++;
      }
    }
    return count;
  }

  static const _copyIdName = 'copy-id';

  /// Runs [action] with the home open.
  Future<T> use<T>(String homeId, Future<T> Function(Home home) action) async {
    final opening = _open[homeId] ??= _openHome(homeId);
    final Home home;
    try {
      home = await opening;
    } catch (_) {
      if (identical(_open[homeId], opening)) _open.remove(homeId);
      rethrow;
    }
    // It may have been closed for being idle in the meantime.
    if (!identical(_open[homeId], opening)) return use(homeId, action);
    home._users++;
    try {
      return await action(home);
    } finally {
      home._users--;
      home._lastUse = _now();
    }
  }

  /// Deletes the lists of a home. Nobody can be let into it any more, but someone
  /// may still be in the middle of something.
  Future<void> delete(String homeId) async {
    if (_open[homeId] case final opening?) {
      final home = await opening;
      for (var i = 0; i < 500 && home._users > 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await _close(homeId, home);
    }
    await _closing[homeId];
    final folder = _folderOf(homeId);
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  Directory _folderOf(String homeId) => Directory(
        path.join(_root.path, sha256.convert(utf8.encode(homeId)).toString()),
      );

  int get openCount => _open.length;

  /// Closes the homes that nobody has used for a while.
  Future<void> closeIdle() async {
    for (final MapEntry(key: id, value: opening) in [..._open.entries]) {
      try {
        final home = await opening;
        if (home._users == 0 && _now().difference(home._lastUse) > idleTime) {
          await _close(id, home);
        }
      } on Object {
        // Whoever was opening it already knows.
      }
    }
  }

  Future<void> close() async {
    for (final MapEntry(key: id, value: opening) in [..._open.entries]) {
      await _close(id, await opening);
    }
  }

  Future<void> _close(String homeId, Home home) async {
    _open.remove(homeId);
    // Whoever opens it again waits for this.
    try {
      await (_closing[homeId] = home._database.database.close());
    } finally {
      _closing.remove(homeId);
    }
  }

  Future<Home> _openHome(String homeId) async {
    await _closing[homeId];
    final folder = _folderOf(homeId);
    await folder.create(recursive: true);
    final file = File(path.join(folder.path, 'heladera.sqlite'));
    final isNew = !await file.exists();
    final database = await HouseholdDatabase.open(_factory, file.path);
    // Always, in case it stopped halfway the first time. The rest arrives from
    // the phones.
    await database.database.insert(
      'household',
      {'id': homeId, 'name': ''},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return Home._(
      folder,
      file,
      database,
      await _copyId(folder, isNew: isNew),
      _now,
    );
  }

  /// Phones remember how far they got with each copy of a home. A restored one
  /// is behind, so it must not be taken for the one they knew: without this
  /// file, which backups leave out, it gets a new name and they start over.
  Future<String> _copyId(Directory folder, {required bool isNew}) async {
    final file = File(path.join(folder.path, _copyIdName));
    if (!isNew && await file.exists()) return file.readAsString();
    final random = Random.secure();
    final id =
        'server-${base64Url.encode(List.generate(18, (_) => random.nextInt(256)))}';
    await file.writeAsString(id, flush: true);
    return id;
  }
}

/// The lists of one home. It syncs like another phone that never asks.
class Home {
  Home._(
    this._folder,
    this._file,
    this._database,
    this.copyId,
    DateTime Function() now,
  ) : _lastUse = now() {
    final drawings = DrawingStore(documentsDirectory: () async => _folder);
    _host = SyncHost(
      SyncStore(_database, imageStorage: drawings),
      drawings,
      now: now,
      maxSnapshots: Registry.maxPhones * 2,
    );
  }

  static const maxProducts = 5000;
  static const maxBytes = 200 * 1024 * 1024;

  final Directory _folder;
  final File _file;
  final HouseholdDatabase _database;
  final String copyId;
  late final SyncHost _host;
  int _users = 0;
  DateTime _lastUse;

  /// What the drawings take. It may be too much, as it doesn't notice the ones
  /// that are deleted, so it is measured again before refusing anything.
  int? _drawingBytes;

  Future<Map<String, Object?>> negotiate(
    String memberId,
    Map<String, Object?> request,
  ) =>
      _host.negotiate(memberId, request);

  Future<void> receiveImage(
    String memberId,
    String hash,
    Uint8List bytes,
  ) async {
    await _checkSpaceFor(bytes.length);
    await _host.receiveImage(memberId, hash, bytes);
    _drawingBytes = _drawingBytes! + bytes.length;
  }

  Future<Uint8List?> imageFor(String memberId, String hash) =>
      _host.imageFor(memberId, hash);

  Future<Map<String, Object?>> exchange(
    String memberId,
    Map<String, Object?> request,
  ) async {
    await _checkProducts(request['changes']);
    return _host.exchange(memberId, request);
  }

  Future<void> _checkSpaceFor(int bytes) async {
    final used = await _file.length();
    _drawingBytes ??= await _measureDrawings();
    if (used + _drawingBytes! + bytes <= maxBytes) return;
    _drawingBytes = await _measureDrawings();
    if (used + _drawingBytes! + bytes > maxBytes) {
      throw const Refusal(403, 'no_space');
    }
  }

  Future<int> _measureDrawings() async {
    final drawings = Directory(path.join(_folder.path, 'drawings'));
    if (!await drawings.exists()) return 0;
    var bytes = 0;
    await for (final file in drawings.list()) {
      bytes += (await file.stat()).size;
    }
    return bytes;
  }

  /// A home that is full can still change and delete what it has.
  Future<void> _checkProducts(Object? changes) async {
    if (changes is! List) return;
    final added = <String>{};
    final deleted = <String>{};
    for (final change in changes) {
      if (change case {'table': 'product', 'row': {'id': final String id}}) {
        (change['row']['deleted_at'] == null ? added : deleted).add(id);
      }
    }
    if (added.isEmpty) return;
    await _checkSpaceFor(0);
    final current = {
      for (final row in await _database.database.query(
        'product',
        columns: ['id'],
        where: 'deleted_at IS NULL',
      ))
        row['id']! as String,
    };
    final after = current.union(added).difference(deleted);
    if (after.length > maxProducts && after.length > current.length) {
      throw const Refusal(403, 'too_many_products');
    }
  }
}
