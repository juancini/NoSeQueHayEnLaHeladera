import 'dart:convert';
import 'dart:math';

import 'package:sqflite_common/sqlite_api.dart';

import 'central_database.dart';
import 'refusal.dart';

/// Someone who showed a valid session key.
class SignedInAccount {
  const SignedInAccount({required this.id, required this.email});

  final String id;
  final String email;
}

/// A home of an account, to choose it from a list.
typedef OwnedHome = ({String id, String? name, DateTime createdAt, int phones});

/// Who owns the homes. Only they need an account: the others join with an invite.
///
/// There are no passwords. Whoever can read the emails sent to an address is its
/// owner, and proves it with a code each time they sign in on a phone.
class Accounts {
  Accounts(this._database, {DateTime Function() now = DateTime.now})
      : _now = now;

  static const codeLife = Duration(minutes: 10);
  static const maxTries = 5;
  static const betweenCodes = Duration(minutes: 1);
  static const maxCodesPerDay = 10;
  static const maxHomes = 5;
  static const _maxSessions = 20;
  static const _seenEvery = Duration(hours: 1);

  /// Enough to catch a typo. Whether it exists, only the code tells.
  static final _email = RegExp(r'^[^\s@]+@[^\s@.]+(\.[^\s@.]+)+$');

  final Database _database;
  final DateTime Function() _now;

  /// The same address, however it was typed.
  static String readEmail(Object? value) {
    final email = value is String ? value.trim().toLowerCase() : '';
    if (email.length > 254 || !_email.hasMatch(email)) {
      throw const Refusal(400, 'email');
    }
    return email;
  }

  /// A new code for [email], whether it has an account or not: the answer must
  /// not tell. [send] takes it there.
  Future<void> sendCode(
    String email,
    Future<void> Function(String code) send,
  ) async {
    final code = '${Random.secure().nextInt(1000000)}'.padLeft(6, '0');
    await _database.transaction((transaction) async {
      final known = await _one(transaction, 'sign_in_code', 'email', email);
      var dayStartedAt = known?['day_started_at'] as int? ?? _millis;
      var sentThatDay = known?['sent_that_day'] as int? ?? 0;
      if (_isOver(dayStartedAt, const Duration(days: 1))) {
        dayStartedAt = _millis;
        sentThatDay = 0;
      }
      if (known != null && !_isOver(known['sent_at']! as int, betweenCodes)) {
        throw const Refusal(429, 'code_wait');
      }
      if (sentThatDay >= maxCodesPerDay) {
        throw const Refusal(429, 'too_many_codes');
      }
      await transaction.insert(
        'sign_in_code',
        {
          'email': email,
          // Six digits can be found out from their fingerprint. What protects
          // them is how little they last.
          'code_hash': fingerprint(code),
          'sent_at': _millis,
          'tries': 0,
          'day_started_at': dayStartedAt,
          'sent_that_day': sentThatDay + 1,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    try {
      await send(code);
    } catch (_) {
      // It can be asked for again right away.
      await _database.update(
        'sign_in_code',
        {'code_hash': null, 'sent_at': 0},
        where: 'email = ? AND code_hash = ?',
        whereArgs: [email, fingerprint(code)],
      );
      rethrow;
    }
  }

  /// Signs a phone in, creating the account the first time.
  ///
  /// The phone makes up its [key], so asking again with the same one is fine when
  /// the answer gets lost. Why a code doesn't work is never said.
  Future<SignedInAccount> signIn({
    required String email,
    required String code,
    required String key,
  }) async {
    final account = await _database.transaction((transaction) async {
      final known = await _withKey(transaction, key);
      if (known != null) {
        if (known.email == email) return known;
        throw const Refusal(409, 'session_exists');
      }
      final row = await _one(transaction, 'sign_in_code', 'email', email);
      if (row == null ||
          row['code_hash'] == null ||
          (row['tries']! as int) >= maxTries ||
          _isOver(row['sent_at']! as int, codeLife)) {
        return null;
      }
      if (row['code_hash'] != fingerprint(code)) {
        await transaction.update(
          'sign_in_code',
          {'tries': (row['tries']! as int) + 1},
          where: 'email = ?',
          whereArgs: [email],
        );
        return null;
      }
      await transaction.update(
        'sign_in_code',
        {'code_hash': null},
        where: 'email = ?',
        whereArgs: [email],
      );
      return _openSession(transaction, email, key);
    });
    // Outside, or the failed try would be undone too.
    return account ?? (throw const Refusal(403, 'sign_in_code'));
  }

  Future<SignedInAccount> _openSession(
    Transaction transaction,
    String email,
    String key,
  ) async {
    var id =
        (await _one(transaction, 'account', 'email', email))?['id'] as String?;
    if (id == null) {
      final random = Random.secure();
      id = base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
      await transaction.insert(
        'account',
        {'id': id, 'email': email, 'created_at': _millis},
      );
    }
    await transaction.insert('session', {
      'key_hash': fingerprint(key),
      'account_id': id,
      'created_at': _millis,
      'last_seen_at': _millis,
    });
    await transaction.delete(
      'session',
      where: 'account_id = ? AND key_hash NOT IN (SELECT key_hash FROM session '
          'WHERE account_id = ? ORDER BY last_seen_at DESC, rowid DESC LIMIT ?)',
      whereArgs: [id, id, _maxSessions],
    );
    return SignedInAccount(id: id, email: email);
  }

  /// Null when the key isn't, or is no longer, of any session.
  Future<SignedInAccount?> withKey(String key) async {
    final account = await _withKey(_database, key);
    if (account != null) {
      await _database.update(
        'session',
        {'last_seen_at': _millis},
        where: 'key_hash = ? AND last_seen_at <= ?',
        whereArgs: [fingerprint(key), _millis - _seenEvery.inMilliseconds],
      );
    }
    return account;
  }

  Future<SignedInAccount?> _withKey(
      DatabaseExecutor database, String key) async {
    final session =
        await _one(database, 'session', 'key_hash', fingerprint(key));
    if (session == null) return null;
    final account =
        await _one(database, 'account', 'id', session['account_id']! as String);
    return SignedInAccount(
      id: account!['id']! as String,
      email: account['email']! as String,
    );
  }

  /// Notes that the session with [key] is on the phone of [memberId].
  Future<void> seenOn(
    String key, {
    required String homeId,
    required String memberId,
  }) =>
      _database.update(
        'session',
        {'home_id': homeId, 'member_id': memberId},
        where: 'key_hash = ? AND (home_id IS NOT ? OR member_id IS NOT ?)',
        whereArgs: [fingerprint(key), homeId, memberId],
      );

  /// For whoever runs the server. Null when nobody signed in with [email].
  Future<SignedInAccount?> withEmail(String email) async {
    final account = await _one(_database, 'account', 'email', readEmail(email));
    return account == null
        ? null
        : SignedInAccount(
            id: account['id']! as String,
            email: account['email']! as String,
          );
  }

  Future<void> signOut(String key) => _database.delete(
        'session',
        where: 'key_hash = ?',
        whereArgs: [fingerprint(key)],
      );

  Future<List<OwnedHome>> homesOf(SignedInAccount account) async {
    final homes = await _database.query(
      'home',
      where: 'owner_id = ?',
      whereArgs: [account.id],
      orderBy: 'created_at ASC, id ASC',
    );
    return [
      for (final home in homes)
        (
          id: home['id']! as String,
          name: home['name'] as String?,
          createdAt:
              DateTime.fromMillisecondsSinceEpoch(home['created_at']! as int),
          phones: (await _database.query(
            'phone',
            columns: ['member_id'],
            where: 'home_id = ? AND removed_at IS NULL',
            whereArgs: [home['id']],
          ))
              .length,
        ),
    ];
  }

  /// Everything about the account, and who can come into its homes. What is in
  /// them is deleted apart.
  Future<void> delete(SignedInAccount account) =>
      _database.transaction((transaction) async {
        for (final table in ['phone', 'invite']) {
          await transaction.delete(
            table,
            where: 'home_id IN (SELECT id FROM home WHERE owner_id = ?)',
            whereArgs: [account.id],
          );
        }
        for (final (table, column, value) in [
          ('home', 'owner_id', account.id),
          ('vault', 'account_id', account.id),
          ('vault_drawing', 'account_id', account.id),
          ('session', 'account_id', account.id),
          ('sign_in_code', 'email', account.email),
          ('account', 'id', account.id),
        ]) {
          await transaction
              .delete(table, where: '$column = ?', whereArgs: [value]);
        }
      });

  Future<Map<String, Object?>?> _one(
    DatabaseExecutor database,
    String table,
    String column,
    String value,
  ) async {
    final rows = await database.query(table,
        where: '$column = ?', whereArgs: [value], limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  bool _isOver(int since, Duration time) =>
      _millis - since >= time.inMilliseconds;

  int get _millis => _now().millisecondsSinceEpoch;
}
