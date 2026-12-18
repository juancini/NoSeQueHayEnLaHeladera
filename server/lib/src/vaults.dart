import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

import 'accounts.dart';
import 'refusal.dart';

/// What the server answers about a vault. Without a [version] there never was one,
/// and without [data] it is the version that was already known, or it was erased.
typedef StoredVault = ({String? version, String? data, bool isErased});

/// The private lists of each account, which arrive encrypted. The key is only on
/// the phones of that person, so nothing here can be read, not even how many lists
/// there are.
///
/// That is why the phones do the merging. All that this does is never let one
/// write over a version it hasn't seen.
class Vaults {
  Vaults(this._database, {DateTime Function() now = DateTime.now}) : _now = now;

  /// In base64, as everything here.
  static const maxDataLength = 2 * 1024 * 1024;
  static const maxBytes = 50 * 1024 * 1024;

  /// A drawing arrives before the version that uses it, so it has some time.
  static const _unusedLife = Duration(days: 1);

  final Database _database;
  final DateTime Function() _now;

  Future<bool> has(SignedInAccount account) async =>
      (await _read(_database, account))?['data'] != null;

  Future<StoredVault> read(SignedInAccount account, {String? known}) async {
    final row = await _read(_database, account);
    final version = row?['version'] as String?;
    final data = row?['data'] as String?;
    return (
      version: version,
      data: version == known ? null : data,
      isErased: row != null && data == null,
    );
  }

  /// Saves [data], made from the version [base], and returns its version. Or the
  /// [drawings] that have to be sent before, and then nothing was saved.
  Future<({String? version, List<String> missing})> write(
    SignedInAccount account, {
    required String? base,
    required String data,
    required Set<String> drawings,
  }) =>
      _database.transaction((transaction) async {
        final row = await _read(transaction, account);
        if (row?['version'] != base) {
          throw const Refusal(409, 'vault_changed');
        }
        final saved = await _drawings(transaction, account);
        final missing = drawings.difference(saved.keys.toSet()).toList()
          ..sort();
        if (missing.isNotEmpty) return (version: null, missing: missing);

        await _checkCovered(transaction, account);
        var used = data.length;
        for (final MapEntry(key: name, value: drawing) in saved.entries) {
          final age = _millis - drawing.addedAt;
          if (drawings.contains(name) || age < _unusedLife.inMilliseconds) {
            used += drawing.size;
          } else {
            await transaction.delete(
              'vault_drawing',
              where: 'account_id = ? AND name = ?',
              whereArgs: [account.id, name],
            );
          }
        }
        if (used > maxBytes) throw const Refusal(403, 'vault_full');
        final version = _newVersion();
        await _save(transaction, account, version: version, data: data);
        return (version: version, missing: const <String>[]);
      });

  Future<void> saveDrawing(
    SignedInAccount account,
    String name,
    Uint8List bytes,
  ) =>
      _database.transaction((transaction) async {
        await _checkCovered(transaction, account);
        final data = base64.encode(bytes);
        final saved = await _drawings(transaction, account);
        if (saved.containsKey(name)) return;
        final used = saved.values.fold(0, (sum, other) => sum + other.size);
        if (used + data.length > maxBytes) {
          throw const Refusal(403, 'vault_full');
        }
        await transaction.insert('vault_drawing', {
          'account_id': account.id,
          'name': name,
          'data': data,
          'size': data.length,
          'added_at': _millis,
        });
      });

  Future<Uint8List?> drawing(SignedInAccount account, String name) async {
    final rows = await _database.query(
      'vault_drawing',
      columns: ['data'],
      where: 'account_id = ? AND name = ?',
      whereArgs: [account.id, name],
    );
    return rows.isEmpty ? null : base64.decode(rows.first['data']! as String);
  }

  /// Erases what is in it. That it was erased is remembered, or the other phones
  /// of the account would take it for a lost one and save it again.
  Future<void> erase(SignedInAccount account) =>
      _database.transaction((transaction) async {
        await transaction.delete(
          'vault_drawing',
          where: 'account_id = ?',
          whereArgs: [account.id],
        );
        if (await _read(transaction, account) == null) return;
        await _save(transaction, account, version: _newVersion(), data: null);
      });

  /// Until there are payments, whoever has a home here could connect it with the
  /// setup code. Otherwise any email could use the disk.
  Future<void> _checkCovered(
    Transaction transaction,
    SignedInAccount account,
  ) async {
    final homes = await transaction.query(
      'home',
      columns: ['id'],
      where: 'owner_id = ?',
      whereArgs: [account.id],
      limit: 1,
    );
    if (homes.isEmpty) throw const Refusal(403, 'vault_not_covered');
  }

  Future<Map<String, Object?>?> _read(
    DatabaseExecutor database,
    SignedInAccount account,
  ) async {
    final rows = await database.query(
      'vault',
      where: 'account_id = ?',
      whereArgs: [account.id],
    );
    return rows.isEmpty ? null : rows.first;
  }

  Future<Map<String, ({int size, int addedAt})>> _drawings(
    DatabaseExecutor database,
    SignedInAccount account,
  ) async =>
      {
        for (final row in await database.query(
          'vault_drawing',
          columns: ['name', 'size', 'added_at'],
          where: 'account_id = ?',
          whereArgs: [account.id],
        ))
          row['name']! as String: (
            size: row['size']! as int,
            addedAt: row['added_at']! as int,
          ),
      };

  Future<void> _save(
    Transaction transaction,
    SignedInAccount account, {
    required String version,
    required String? data,
  }) =>
      transaction.insert(
        'vault',
        {
          'account_id': account.id,
          'version': version,
          'data': data,
          'updated_at': _millis,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

  /// Random, and not a number that grows: after restoring a backup, a new version
  /// must not look like one that some phone already knows.
  static String _newVersion() {
    final random = Random.secure();
    return base64Url.encode(List.generate(12, (_) => random.nextInt(256)));
  }

  int get _millis => _now().millisecondsSinceEpoch;
}
