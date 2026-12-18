import 'dart:convert';
import 'dart:math';

import 'package:sqflite_common/sqlite_api.dart';

import 'accounts.dart';
import 'central_database.dart';
import 'plans.dart';
import 'refusal.dart';
import 'store.dart';
import 'vaults.dart';

/// Whose a home is, and what its owner needs to bring it back on a new phone.
class HomeOwnership {
  const HomeOwnership({
    required this.account,
    required this.name,
    required this.wifiSecret,
  });

  final SignedInAccount account;
  final String name;

  /// What phones of the home use to sync over wifi. It is only good on their own
  /// network, and the server can already read the shared lists.
  final String wifiSecret;
}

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
  Registry(
    this._database, {
    DateTime Function() now = DateTime.now,
    Store? store,
  })  : _now = now,
        _store = store;

  static const maxPhones = 20;
  static const inviteLife = Duration(days: 1);
  static const _maxInvites = 20;
  static const _seenEvery = Duration(hours: 1);

  final Database _database;
  final DateTime Function() _now;
  final Store? _store;

  static Future<Registry> open(
    DatabaseFactory factory,
    String path, {
    DateTime Function() now = DateTime.now,
    Store? store,
  }) async =>
      Registry(
        await openCentralDatabase(factory, path),
        now: now,
        store: store,
      );

  /// The people who own the homes.
  late final accounts = Accounts(_database, now: _now);

  /// What they have paid.
  late final plans = Plans(_database, now: _now, store: _store);

  /// Their private lists, encrypted.
  late final vaults = Vaults(_database, plans, now: _now);

  Future<void> close() => _database.close();

  /// Fails if the database can't be read, for example without its disk.
  Future<void> check() => _database.query('home', limit: 1);

  /// The phone that asks is the first one of the home. Asking again with the
  /// same key is fine, since the first answer may have been lost.
  Future<void> createHome({
    required String homeId,
    required String memberId,
    required String key,
    HomeOwnership? ownership,
  }) =>
      _database.transaction((transaction) async {
        final homes = await transaction.query(
          'home',
          where: 'id = ?',
          whereArgs: [homeId],
          limit: 1,
        );
        if (homes.isNotEmpty) {
          if (!await _isConnected(transaction, homeId, memberId, key)) {
            throw const Refusal(409, 'home_exists');
          }
        } else {
          await transaction
              .insert('home', {'id': homeId, 'created_at': _millis});
          await _addPhone(transaction, homeId, memberId, key);
        }
        if (ownership != null) await _own(transaction, homeId, ownership);
      });

  /// Gives the home of [phone] an owner, if it has none.
  Future<void> linkHome(ConnectedPhone phone, HomeOwnership ownership) =>
      _database.transaction(
        (transaction) => _own(transaction, phone.homeId, ownership),
      );

  Future<void> _own(
    Transaction transaction,
    String homeId,
    HomeOwnership ownership,
  ) async {
    final account = ownership.account.id;
    final home = (await transaction.query(
      'home',
      where: 'id = ?',
      whereArgs: [homeId],
      limit: 1,
    ))
        .single;
    final owner = home['owner_id'];
    if (owner != null && owner != account) {
      throw const Refusal(409, 'home_owned');
    }
    if (owner == null) {
      final owned = await transaction.query(
        'home',
        columns: ['id'],
        where: 'owner_id = ?',
        whereArgs: [account],
      );
      if (owned.length >= Accounts.maxHomes) {
        throw const Refusal(403, 'too_many_homes');
      }
    }
    // Asking again changes nothing. The secret may have changed since then.
    if (owner != null) return;
    // A home without an owner could only be made with the setup code.
    await plans.give(account, transaction);
    await transaction.update(
      'home',
      {
        'owner_id': account,
        'name': ownership.name,
        'wifi_secret': ownership.wifiSecret,
      },
      where: 'id = ?',
      whereArgs: [homeId],
    );
  }

  /// Whether a home can sync here, and what its phones have to use to sync over
  /// wifi. Without an owner, only the phones know that, and nobody can be removed.
  Future<({bool isCovered, String? wifiSecret})> stateOf(String homeId) async {
    final homes = await _database.query(
      'home',
      columns: ['owner_id', 'wifi_secret'],
      where: 'id = ? AND owner_id IS NOT NULL',
      whereArgs: [homeId],
    );
    if (homes.isEmpty) return (isCovered: true, wifiSecret: null);
    return (
      isCovered: await plans.covers(homes.first['owner_id']! as String),
      wifiSecret: homes.first['wifi_secret']! as String,
    );
  }

  /// Takes [phone] out of a home of [owner], in every way it could come back: its
  /// key, the invites that nobody used, the session of the owner on it, and the
  /// secret of the wifi, which changes for the rest.
  Future<void> removeFromHome(
    SignedInAccount owner,
    ConnectedPhone phone,
  ) =>
      _database.transaction((transaction) async {
        final random = Random.secure();
        final count = await transaction.update(
          'home',
          {
            'wifi_secret': base64Url
                .encode(List.generate(32, (_) => random.nextInt(256))),
          },
          where: 'id = ? AND owner_id = ?',
          whereArgs: [phone.homeId, owner.id],
        );
        if (count == 0) throw const Refusal(404, 'home_unknown');
        await _removePhone(transaction, phone);
        await transaction.delete(
          'invite',
          where: 'home_id = ? AND used_at IS NULL',
          whereArgs: [phone.homeId],
        );
        await transaction.delete(
          'session',
          where: 'account_id = ? AND home_id = ? AND member_id = ?',
          whereArgs: [owner.id, phone.homeId, phone.memberId],
        );
      });

  /// All that a phone with nothing needs to get into a home of [account]: the
  /// same as in an invite made by another phone.
  Future<({String name, String wifiSecret, String code})> inviteOwner(
    SignedInAccount account,
    String homeId,
  ) async {
    final homes = await _database.query(
      'home',
      where: 'id = ? AND owner_id = ?',
      whereArgs: [homeId, account.id],
    );
    if (homes.isEmpty) throw const Refusal(404, 'home_unknown');
    return (
      name: homes.first['name']! as String,
      wifiSecret: homes.first['wifi_secret']! as String,
      code: (await _createInvite(homeId, madeBy: account.id)).code,
    );
  }

  /// A code that lets one more phone into the home of [phone].
  Future<({String code, DateTime expiresAt})> createInvite(
    ConnectedPhone phone,
  ) =>
      _createInvite(phone.homeId, madeBy: phone.memberId);

  Future<({String code, DateTime expiresAt})> _createInvite(
    String homeId, {
    required String madeBy,
  }) async {
    final random = Random.secure();
    final code = base64Url.encode(
      List.generate(18, (_) => random.nextInt(256)),
    );
    final expiresAt = _now().add(inviteLife);
    await _database.transaction((transaction) async {
      await transaction.insert('invite', {
        'code_hash': fingerprint(code),
        'home_id': homeId,
        'made_by': madeBy,
        'expires_at': expiresAt.millisecondsSinceEpoch,
      });
      await transaction.delete(
        'invite',
        where: 'home_id = ? AND code_hash NOT IN (SELECT code_hash FROM invite '
            'WHERE home_id = ? ORDER BY expires_at DESC, rowid DESC LIMIT ?)',
        whereArgs: [homeId, homeId, _maxInvites],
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
        final codeHash = fingerprint(code);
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
          if (isConnected && invite['used_by_key_hash'] == fingerprint(key)) {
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
          {'used_at': _millis, 'used_by_key_hash': fingerprint(key)},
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
      whereArgs: [fingerprint(key)],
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
        whereArgs: [fingerprint(key)],
      );
    }
    return ConnectedPhone(
      homeId: rows.first['home_id']! as String,
      memberId: rows.first['member_id']! as String,
    );
  }

  /// Its key stops working. A new invite can let it in again.
  Future<void> removePhone(ConnectedPhone phone) =>
      _removePhone(_database, phone);

  Future<void> _removePhone(DatabaseExecutor database, ConnectedPhone phone) =>
      database.update(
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
      whereArgs: [homeId, memberId, fingerprint(key)],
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
      whereArgs: [homeId, memberId, fingerprint(key)],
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
          'key_hash': fingerprint(key),
          'added_at': _millis,
          'last_seen_at': _millis,
          'removed_at': null,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  int get _millis => _now().millisecondsSinceEpoch;
}
