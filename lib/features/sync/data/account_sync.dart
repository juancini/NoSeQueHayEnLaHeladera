import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:heladera_sync/heladera_sync.dart';

import '../../../core/database/app_database.dart';
import '../../household/domain/entities/household_invite.dart';
import 'server_sync.dart';

class AccountState {
  const AccountState({
    this.email,
    this.homes,
    this.hasVault,
    this.plan,
    this.storeTag,
    this.reason,
  });

  /// Null when nobody is signed in on this phone.
  final String? email;

  /// Null while they aren't known, for example without a connection.
  final List<ServerHome>? homes;

  /// Whether private lists are saved in the account. Null like [homes].
  final bool? hasVault;

  /// What is paid. Null without a plan, and also while it isn't known.
  final ServerPlan? plan;

  /// What to tell the store about who buys. Null when the server sells nothing.
  final String? storeTag;

  /// Why it is no longer signed in, in the word the server used.
  final String? reason;

  bool get isSignedIn => email != null;
  bool get isCovered => plan?.isGood ?? false;
  bool? owns(String homeId) => homes?.any((home) => home.id == homeId);
}

/// The account of whoever uses this phone.
///
/// It is only needed to connect a household and to manage it. Syncing doesn't use
/// it, so signing out stops nothing.
class AccountSync {
  AccountSync(
    this._database, {
    required ServerSend send,
    required ServerSync server,
  })  : _send = send,
        _server = server;

  // In `local_state`. They don't start with `server_`, so that changing household
  // doesn't sign out.
  static const _keyName = 'account_key';
  static const _emailName = 'account_email';

  final AppDatabase _database;
  final ServerSend _send;
  final ServerSync _server;
  final _states = StreamController<AccountState>.broadcast();

  AccountState _state = const AccountState();

  /// The key the server may have accepted without us knowing.
  ({String email, String key})? _attempt;
  bool _mayBeDeleted = false;

  AccountState get state => _state;
  Stream<AccountState> get states => _states.stream;

  /// Reads who is signed in, and then asks the server for their homes. Returns
  /// whether it could. Without a connection it keeps what it knew.
  Future<bool> refresh() async {
    final (:key, :email) = await _saved();
    if (key == null || email == null) {
      if (_state.isSignedIn) _publish(const AccountState());
      return false;
    }
    if (_state.email != email) _publish(AccountState(email: email));
    try {
      final account =
          await _account(key).read(phoneKey: await _server.phoneKey());
      if ((await _saved()).key != key) return false;
      _publish(
        AccountState(
          email: account.email,
          homes: account.homes,
          hasVault: account.hasVault,
          plan: account.plan,
          storeTag: account.storeTag,
        ),
      );
      return true;
    } on ServerRefusal catch (refusal) {
      await _onRefusal(refusal, key);
    } catch (_) {
      // No connection. It is asked again the next time.
    }
    return false;
  }

  /// Who is signed in, to ask the server for something else of theirs. Null when
  /// nobody is.
  Future<({String email, ServerAccount account})?> signedIn() async {
    final (:key, :email) = await _saved();
    if (key == null || email == null) return null;
    return (email: email, account: _account(key));
  }

  /// Call it when the server refused something asked with [signedIn].
  Future<void> onRefusal(ServerRefusal refusal) async {
    if ((await _saved()).key case final key?) await _onRefusal(refusal, key);
  }

  Future<void> requestCode(String email) =>
      ServerAccount.requestCode(_send, email);

  /// Signs in with the code that got to [email]. If the answer gets lost, trying
  /// again with the same one works.
  Future<void> signIn({required String email, required String code}) async {
    final random = Random.secure();
    final attempt = switch (_attempt) {
      final attempt? when attempt.email == email => attempt,
      _ => (
          email: email,
          key: base64Url.encode(List.generate(32, (_) => random.nextInt(256))),
        ),
    };
    _attempt = attempt;
    final accepted =
        await _account(attempt.key).signIn(email: email, code: code);
    await _database.database.transaction((transaction) async {
      for (final MapEntry(key: name, :value) in {
        _keyName: attempt.key,
        _emailName: accepted,
      }.entries) {
        await transaction
            .delete('local_state', where: 'key = ?', whereArgs: [name]);
        await transaction.insert('local_state', {'key': name, 'value': value});
      }
    });
    _attempt = null;
    await refresh();
  }

  /// It always works: without the key, this phone is out. The server is told so
  /// that it forgets it too, if it can be reached.
  Future<void> signOut() async {
    final key = (await _saved()).key;
    await _forget();
    if (key != null) unawaited(_endSession(key));
  }

  Future<void> _endSession(String key) async {
    try {
      await _account(key).signOut();
    } catch (_) {
      // Nobody has that key any more, so it is no use to anyone.
    }
  }

  /// Gives the account what was bought in the store with [token].
  Future<void> buy(String token) async {
    final key = await _session();
    try {
      await _account(key).buy(token);
    } on ServerRefusal catch (refusal) {
      await _onRefusal(refusal, key);
      rethrow;
    }
    await refresh();
    // If its home had stopped, it goes on.
    await _server.sync();
  }

  /// Takes the current household to the server, in the name of the account.
  /// Without a plan it needs the [setupCode], and gets one as a gift.
  Future<void> connectHome([String? setupCode]) => _asOwner(
        (session) => _server.createHome(setupCode, session: session),
      );

  /// Puts the current household, already on the server, in its name.
  Future<void> linkHome() => _asOwner(_server.linkHome);

  /// Takes someone out of a home of the account: their phone no longer syncs, in
  /// any way. It keeps the lists it has.
  Future<void> removeFromHome(String homeId, String memberId) async {
    final key = await _session();
    try {
      await _account(key).removeFromHome(homeId, memberId);
    } on ServerRefusal catch (refusal) {
      await _onRefusal(refusal, key);
      rethrow;
    }
  }

  /// An invite to one of the homes of the account, for a phone without any.
  Future<HouseholdInvite> returnTo(String homeId) async {
    final key = await _session();
    try {
      final home = await _account(key).returnTo(homeId);
      return HouseholdInvite(
        householdId: homeId,
        householdName: home.name,
        secret: home.wifiSecret,
        serverCode: home.code,
      );
    } on ServerRefusal catch (refusal) {
      await _onRefusal(refusal, key);
      rethrow;
    }
  }

  /// Deletes the account and its homes from the server. The phones keep what
  /// they have.
  Future<void> delete() async {
    final key = await _session();
    // The ones that this phone knows, in case the answer gets lost.
    final homes = [...?_state.homes];
    try {
      await _account(key).delete();
    } on ServerRefusal catch (refusal) {
      if (refusal.reason != 'session' || !_mayBeDeleted) {
        await _onRefusal(refusal, key);
        rethrow;
      }
      // The time before it did work, only that the answer got lost.
    } catch (_) {
      _mayBeDeleted = true;
      rethrow;
    }
    await _forget();
    // With the account went the private lists that were saved in it.
    await _database.database
        .delete('local_state', where: "key LIKE 'vault_%'");
    await _server.leave(homes.map((home) => home.id));
  }

  Future<void> _asOwner(Future<void> Function(String session) action) async {
    final key = await _session();
    try {
      await action(key);
    } on ServerRefusal catch (refusal) {
      await _onRefusal(refusal, key);
      // It ended since the last time that it was asked.
      if (refusal.reason == 'plan_needed') await refresh();
      rethrow;
    }
    await refresh();
  }

  Future<String> _session() async =>
      (await _saved()).key ?? (throw const ServerRefusal(401, 'session'));

  Future<void> _onRefusal(ServerRefusal refusal, String key) async {
    if (refusal.reason != 'session' || (await _saved()).key != key) return;
    await _forget(refusal.reason);
  }

  ServerAccount _account(String key) => ServerAccount(send: _send, key: key);

  Future<({String? key, String? email})> _saved() async => (
        key: await _database.readLocalState(_keyName),
        email: await _database.readLocalState(_emailName),
      );

  Future<void> _forget([String? reason]) async {
    _mayBeDeleted = false;
    await _database.database.delete(
      'local_state',
      where: 'key IN (?, ?)',
      whereArgs: [_keyName, _emailName],
    );
    _publish(AccountState(reason: reason));
  }

  void _publish(AccountState state) {
    _state = state;
    if (!_states.isClosed) _states.add(state);
  }

  Future<void> dispose() => _states.close();
}
