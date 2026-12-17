import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'refusal.dart';

/// A phone that showed a valid key.
class ConnectedPhone {
  const ConnectedPhone({required this.homeId, required this.memberId});

  final String homeId;
  final String memberId;
}

/// Who can come in: the homes, their phones and the invites to join them.
///
/// Keys and codes are only kept as fingerprints, so a copy of this database
/// opens nothing.
class Registry {
  Registry(this._database, {DateTime Function() now = DateTime.now})
      : _now = now;

  static const maxPhones = 20;
  static const inviteLife = Duration(days: 1);
  static const _maxInvites = 20;
  static const _seenEvery = Duration(hours: 1);

  final Database _database;
  final DateTime Function() _now;

  static Future<Registry> open(
    DatabaseFactory factory,
    String path, {
    DateTime Function() now = DateTime.now,
  }) async =>
      Registry(
        await factory.openDatabase(
          path,
          options: OpenDatabaseOptions(version: 1, onCreate: _create),
        ),
        now: now,
      );

  static Future<void> _create(Database db, int version) async {
    await db.execute('''
      CREATE TABLE home (
        id TEXT PRIMARY KEY,
        created_at INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE phone (
        home_id TEXT NOT NULL REFERENCES home(id),
        member_id TEXT NOT NULL,
        key_hash TEXT NOT NULL UNIQUE,
        added_at INTEGER NOT NULL,
        last_seen_at INTEGER NOT NULL,
        removed_at INTEGER,
        PRIMARY KEY (home_id, member_id)
      )
    ''');
    await db.execute('''
      CREATE TABLE invite (
        code_hash TEXT PRIMARY KEY,
        home_id TEXT NOT NULL REFERENCES home(id),
        made_by TEXT NOT NULL,
        expires_at INTEGER NOT NULL,
        used_at INTEGER,
        used_by_key_hash TEXT
      )
    ''');
  }

  Future<void> close() => _database.close();

  /// Fails if the database can't be read, for example without its disk.
  Future<void> check() => _database.query('home', limit: 1);

  /// The phone that asks is the first one of the home. Asking again with the
  /// same key is fine, since the first answer may have been lost.
  Future<void> createHome({
    required String homeId,
    required String memberId,
    required String key,
  }) =>
      _database.transaction((transaction) async {
        final homes = await transaction.query(
          'home',
          where: 'id = ?',
          whereArgs: [homeId],
          limit: 1,
        );
        if (homes.isNotEmpty) {
          if (await _isConnected(transaction, homeId, memberId, key)) return;
          throw const Refusal(409, 'home_exists');
        }
        await transaction.insert('home', {'id': homeId, 'created_at': _millis});
        await _addPhone(transaction, homeId, memberId, key);
      });

  /// A code that lets one more phone into the home of [phone].
  Future<({String code, DateTime expiresAt})> createInvite(
    ConnectedPhone phone,
  ) async {
    final random = Random.secure();
    final code = base64Url.encode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    final expiresAt = _now().add(inviteLife);
    await _database.transaction((transaction) async {
      await transaction.insert('invite', {
        'code_hash': _fingerprint(code),
        'home_id': phone.homeId,
        'made_by': phone.memberId,
        'expires_at': expiresAt.millisecondsSinceEpoch,
      });
      await transaction.delete(
        'invite',
        where: 'home_id = ? AND code_hash NOT IN (SELECT code_hash FROM invite '
            'WHERE home_id = ? ORDER BY expires_at DESC, rowid DESC LIMIT ?)',
        whereArgs: [phone.homeId, phone.homeId, _maxInvites],
      );
    });
    return (code: code, expiresAt: expiresAt);
  }

  /// Connects a phone and returns the id of its home. It can also be asked
  /// again with the same key.
  Future<String> acceptInvite({
    required String code,
    required String memberId,
    required String key,
  }) =>
      _database.transaction((transaction) async {
        final codeHash = _fingerprint(code);
        final invites = await transaction.query(
          'invite',
          where: 'code_hash = ?',
          whereArgs: [codeHash],
          limit: 1,
        );
        if (invites.isEmpty) throw const Refusal(404, 'invite_unknown');
        final invite = invites.first;
        final homeId = invite['home_id']! as String;
        final isConnected =
            await _isConnected(transaction, homeId, memberId, key);
        if (invite['used_at'] != null) {
          if (isConnected && invite['used_by_key_hash'] == _fingerprint(key)) {
            return homeId;
          }
          throw const Refusal(410, 'invite_used');
        }
        if (_millis >= (invite['expires_at']! as int)) {
          throw const Refusal(410, 'invite_expired');
        }
        // It was already in, so the invite is still good for someone else.
        if (isConnected) return homeId;
        await _addPhone(transaction, homeId, memberId, key);
        await transaction.update(
          'invite',
          {'used_at': _millis, 'used_by_key_hash': _fingerprint(key)},
          where: 'code_hash = ?',
          whereArgs: [codeHash],
        );
        return homeId;
      });

  /// Null when the key isn't, or is no longer, of any phone.
  Future<ConnectedPhone?> phoneWithKey(String key) async {
    final rows = await _database.query(
      'phone',
      where: 'key_hash = ? AND removed_at IS NULL',
      whereArgs: [_fingerprint(key)],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    // Writing takes longer than everything else here, so not every time.
    final lastSeen = rows.first['last_seen_at']! as int;
    if (_millis - lastSeen >= _seenEvery.inMilliseconds) {
      await _database.update(
        'phone',
        {'last_seen_at': _millis},
        where: 'key_hash = ?',
        whereArgs: [_fingerprint(key)],
      );
    }
    return ConnectedPhone(
      homeId: rows.first['home_id']! as String,
      memberId: rows.first['member_id']! as String,
    );
  }

  /// Its key stops working. A new invite can let it in again.
  Future<void> removePhone(ConnectedPhone phone) => _database.update(
        'phone',
        {'removed_at': _millis},
        where: 'home_id = ? AND member_id = ? AND removed_at IS NULL',
        whereArgs: [phone.homeId, phone.memberId],
      );

  Future<bool> _isConnected(
    Transaction transaction,
    String homeId,
    String memberId,
    String key,
  ) async {
    final rows = await transaction.query(
      'phone',
      where: 'home_id = ? AND member_id = ? AND key_hash = ? '
          'AND removed_at IS NULL',
      whereArgs: [homeId, memberId, _fingerprint(key)],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  Future<void> _addPhone(
    Transaction transaction,
    String homeId,
    String memberId,
    String key,
  ) async {
    // An invite must not serve to take someone else's place.
    final taken = await transaction.query(
      'phone',
      where: '(home_id = ? AND member_id = ? AND removed_at IS NULL) '
          'OR key_hash = ?',
      whereArgs: [homeId, memberId, _fingerprint(key)],
      limit: 1,
    );
    if (taken.isNotEmpty) throw const Refusal(409, 'phone_exists');
    final phones = await transaction.query(
      'phone',
      columns: ['member_id'],
      where: 'home_id = ? AND removed_at IS NULL',
      whereArgs: [homeId],
    );
    if (phones.length >= maxPhones) throw const Refusal(403, 'home_full');
    await transaction.insert(
        'phone',
        {
          'home_id': homeId,
          'member_id': memberId,
          'key_hash': _fingerprint(key),
          'added_at': _millis,
          'last_seen_at': _millis,
          'removed_at': null,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  int get _millis => _now().millisecondsSinceEpoch;

  static String _fingerprint(String secret) =>
      sha256.convert(utf8.encode(secret)).toString();
}
