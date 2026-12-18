import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../../core/database/app_database.dart';

enum ServerPhase {
  /// This household doesn't use the server, or this phone isn't in yet.
  disconnected,

  /// The first time. Later it keeps saying how the last one went.
  syncing,
  synced,

  /// It didn't work, and it will try again by itself.
  retrying,

  /// It won't work until someone does something. [ServerState.reason] says what.
  refused,
}

class ServerState {
  const ServerState(
    this.phase, {
    this.reason,
    this.lastSyncedAt,
    this.hasOwner,
  });

  final ServerPhase phase;

  /// The word the server used to say no, like `clock`.
  final String? reason;
  final DateTime? lastSyncedAt;

  /// Whether the household is of some account. Null until the server says.
  final bool? hasOwner;
}

/// How long to wait for each thing.
class ServerSyncTimes {
  const ServerSyncTimes({
    this.afterChange = const Duration(milliseconds: 300),
    this.whileOpen = const Duration(minutes: 1),
    this.whileListening = const Duration(minutes: 10),
    this.silence = const Duration(seconds: 60),
    this.firstRetry = const Duration(seconds: 5),
    this.longestRetry = const Duration(minutes: 1),
  });

  /// Several changes in a row go together.
  final Duration afterChange;

  /// Without news from the server, what the others do is only known by asking.
  final Duration whileOpen;

  /// With news there is no need, but it doesn't hurt.
  final Duration whileListening;

  /// The server says something more often than this. If it doesn't, the
  /// connection was lost without anyone noticing.
  final Duration silence;
  final Duration firstRetry;
  final Duration longestRetry;
}

/// Keeps the household the same as on the server while the app is open.
///
/// It only decides when to sync and what to do when it doesn't work. What is
/// sent and how it is merged is the same as between phones.
class ServerSync with WidgetsBindingObserver {
  ServerSync(
    this._database, {
    required DrawingStore drawings,
    required ServerSend send,
    ServerOpen? open,
    ServerSyncTimes times = const ServerSyncTimes(),
  })  : _send = send,
        _open = open,
        _times = times,
        _client = SyncClient(
          SyncStore(
            _database,
            imageStorage: drawings,
            lastSyncName: _lastSyncName,
          ),
          drawings,
        ) {
    WidgetsBinding.instance.addObserver(this);
    _localChanges = _database.localChanges.listen((_) {
      if (!_isConnected) return;
      _changed?.cancel();
      _changed = Timer(_times.afterChange, () => unawaited(sync()));
    });
  }

  // In `local_state`. Changing household deletes all that start with `server_`.
  static const _keyName = 'server_key';
  static const _homeName = 'server_home';
  static const _inviteName = 'server_invite';
  static const _lastSyncName = 'server_synced_at';

  final AppDatabase _database;
  final ServerSend _send;
  final ServerOpen? _open;
  final ServerSyncTimes _times;
  final SyncClient _client;
  final _states = StreamController<ServerState>.broadcast();
  late final StreamSubscription<void> _localChanges;

  ServerState _state = const ServerState(ServerPhase.disconnected);
  DateTime? _lastSyncedAt;
  bool? _hasOwner;
  bool _isConnected = false;
  bool _inForeground = true;
  bool _disposed = false;

  /// Changes with the household, to leave what was halfway.
  int _generation = 0;
  Future<void>? _running;
  bool _again = false;
  Timer? _changed;
  Timer? _next;
  late Duration _retry = _times.firstRetry;

  /// The request that stays open, to know at once when something changes.
  StreamSubscription<bool>? _news;
  Timer? _silence;
  Timer? _listenAgain;
  late Duration _listenRetry = _times.firstRetry;

  ServerState get state => _state;
  Stream<ServerState> get states => _states.stream;

  /// The address to use, or null when the app was built without one.
  ///
  /// Only a computer on the same network, to develop, can do without `https`.
  static Uri? parseAddress(String text) {
    if (text.isEmpty) return null;
    final address = Uri.tryParse(text);
    if (address == null ||
        address.host.isEmpty ||
        (address.scheme != 'https' &&
            !(address.scheme == 'http' && _isNearby(address.host)))) {
      throw ArgumentError.value(text, 'HELADERA_SERVER', 'Needs https');
    }
    return address;
  }

  static bool _isNearby(String host) {
    if (host == 'localhost') return true;
    final address = InternetAddress.tryParse(host);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return false;
    }
    final [a, b, _, _] = address.rawAddress;
    return a == 127 ||
        a == 10 ||
        (a == 172 && b >= 16 && b <= 31) ||
        (a == 192 && b == 168);
  }

  /// Call it when the household is known, whenever it changes, and after
  /// joining one with a code for the server.
  Future<void> refresh() {
    _generation++;
    _retry = _times.firstRetry;
    _stopListening();
    _lastSyncedAt = null;
    _hasOwner = null;
    _state = const ServerState(ServerPhase.disconnected);
    return sync();
  }

  /// Syncs now. If it was already syncing, it does it once more after that, as
  /// there may be something new.
  Future<void> sync() {
    if (_disposed) return Future.value();
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _running = _syncUntilDone().whenComplete(() => _running = null);
  }

  Future<void> _syncUntilDone() async {
    _changed?.cancel();
    _next?.cancel();
    do {
      _again = false;
      await _syncOnce(_generation);
    } while (_again && !_disposed);
    _scheduleNext();
  }

  Future<void> _syncOnce(int generation) async {
    bool isCurrent() => generation == _generation && !_disposed;
    try {
      final account = await _account();
      if (!isCurrent()) return;
      _isConnected = account != null;
      if (account == null) {
        // If it was already so, it may be saying why.
        if (_state.phase != ServerPhase.disconnected) {
          _publish(ServerPhase.disconnected);
        }
        return;
      }
      // It syncs often, and saying so every time would only flicker.
      if (_state.phase == ServerPhase.disconnected) {
        _publish(ServerPhase.syncing);
      }
      final server = ServerSyncPeer(send: _send, key: account.key);
      if (account.invite case final code?) {
        await server.acceptInvite(code: code, memberId: account.memberId);
        await _saveConnected(account);
      }
      try {
        await _client.syncWith(
          server,
          householdId: account.homeId,
          isCurrent: isCurrent,
        );
      } finally {
        // Even if the lists couldn't sync, or this phone would be left out of the
        // wifi as well.
        if (server.wifiSecret case final secret? when isCurrent()) {
          await _useWifiSecret(account.homeId, secret);
        }
      }
      if (!isCurrent()) return;
      _retry = _times.firstRetry;
      _lastSyncedAt = DateTime.now();
      _hasOwner = server.hasOwner;
      _publish(ServerPhase.synced);
      _listen(server);
    } on ServerRefusal catch (refusal) {
      if (isCurrent()) await _onRefusal(refusal);
    } catch (error, stackTrace) {
      // No connection, or something changed halfway. Anything else is a mistake
      // of ours, but trying later doesn't hurt either.
      if (error is! IOException &&
          error is! TimeoutException &&
          error is! SyncInterruptedException) {
        stderr.writeln('Server sync failed: $error\n$stackTrace');
      }
      if (isCurrent()) _publish(ServerPhase.retrying);
    }
  }

  /// It changes when someone is removed from the household, so that their phone
  /// can't sync over wifi either.
  Future<void> _useWifiSecret(String homeId, String secret) =>
      _database.database.transaction((transaction) async {
        final households = await transaction
            .query('household', where: 'id = ?', whereArgs: [homeId]);
        if (households.isEmpty) return;
        await transaction.update(
          'local_state',
          {'value': secret},
          where: 'key = ? AND value <> ?',
          whereArgs: ['household_secret', secret],
        );
      });

  Future<void> _onRefusal(ServerRefusal refusal) async {
    switch (refusal.reason) {
      case 'key' || 'invite_unknown' || 'invite_used' || 'invite_expired':
        // This phone isn't in. What it has stays here.
        await _forget();
        _isConnected = false;
        _stopListening();
        _publish(ServerPhase.disconnected, refusal.reason);
      case _ when refusal.isTemporary:
        _publish(ServerPhase.retrying, refusal.reason);
      default:
        _publish(ServerPhase.refused, refusal.reason);
    }
  }

  void _scheduleNext() {
    _next?.cancel();
    if (_disposed || !_inForeground || !_isConnected) return;
    switch (_state.phase) {
      case ServerPhase.synced:
        _next = Timer(
          _news == null ? _times.whileOpen : _times.whileListening,
          () => unawaited(sync()),
        );
      case ServerPhase.refused when _state.reason == 'protocol':
        // Only updating the app helps.
        break;
      default:
        _next = Timer(_retry, () => unawaited(sync()));
        final doubled = _retry * 2;
        _retry = doubled > _times.longestRetry ? _times.longestRetry : doubled;
    }
  }

  // News

  /// Keeps a request open to know at once when something changes.
  void _listen(ServerSyncPeer server) {
    final open = _open;
    if (open == null ||
        _news != null ||
        !_inForeground ||
        (_listenAgain?.isActive ?? false)) {
      return;
    }
    var isFirst = true;
    _news = server.news(open).listen(
      (changed) {
        _listenRetry = _times.firstRetry;
        _waitForSilence();
        // Something may have changed just before this was open.
        if (changed || isFirst) unawaited(sync());
        isFirst = false;
      },
      onError: (_) => _lostNews(),
      onDone: _lostNews,
      cancelOnError: true,
    );
    _waitForSilence();
  }

  void _waitForSilence() {
    _silence?.cancel();
    _silence = Timer(_times.silence, _lostNews);
  }

  /// Without news it goes on by asking, and tries to listen again in a while.
  void _lostNews() {
    _stopListening();
    if (_disposed || !_inForeground || !_isConnected) return;
    // It was counting on the news to ask less often.
    if (_state.phase == ServerPhase.synced) _scheduleNext();
    _listenAgain = Timer(_listenRetry, () => unawaited(sync()));
    final doubled = _listenRetry * 2;
    _listenRetry =
        doubled > _times.longestRetry ? _times.longestRetry : doubled;
  }

  void _stopListening() {
    _silence?.cancel();
    _listenAgain?.cancel();
    unawaited(_news?.cancel());
    _news = null;
  }

  // Getting in

  /// Takes the current household to the server. [session] is the key of the
  /// account it will be of. If it has a plan, there is no need for [setupCode].
  Future<void> createHome(String? setupCode, {String? session}) async {
    final account = await _newAccount();
    await ServerSyncPeer(send: _send, key: account.key).createHome(
      homeId: account.homeId,
      memberId: account.memberId,
      setupCode: setupCode,
      owner: session == null ? null : await _owner(account.homeId, session),
    );
    await _saveConnected(account);
    await refresh();
  }

  /// Gives the current household, already on the server, to an account.
  Future<void> linkHome(String session) async {
    final account = await _account();
    if (account == null || account.invite != null) {
      throw StateError('Primero tenés que conectar el hogar');
    }
    await ServerSyncPeer(send: _send, key: account.key)
        .linkHome(await _owner(account.homeId, session));
    // To know that it has an owner now.
    await sync();
  }

  Future<HomeOwner> _owner(String homeId, String session) =>
      _database.database.transaction((transaction) async {
        final households = await transaction.query(
          'household',
          where: 'id = ?',
          whereArgs: [homeId],
        );
        final secrets = await transaction.query(
          'local_state',
          where: 'key = ?',
          whereArgs: ['household_secret'],
        );
        // Someone changed household in the meantime.
        if (households.isEmpty) throw const SyncInterruptedException();
        return HomeOwner(
          session: session,
          name: households.first['name']! as String,
          wifiSecret: secrets.first['value']! as String,
        );
      });

  /// Call it once the server no longer has [homeIds], in case the current
  /// household is one of them. What this phone has stays here.
  Future<void> leave(Iterable<String> homeIds) async {
    final home = await _database.readLocalState(_homeName);
    if (home == null || !homeIds.contains(home)) return;
    await _forget();
    await refresh();
    _publish(ServerPhase.disconnected);
  }

  /// Gets in with a [code] as soon as there is a connection.
  Future<void> join(String code) async {
    await _newAccount(invite: code);
    await refresh();
  }

  /// A code for another phone, or null if this household isn't on the server.
  Future<String?> createInvite() async {
    final account = await _account();
    if (account == null || account.invite != null) return null;
    return ServerSyncPeer(send: _send, key: account.key).createInvite();
  }

  /// The key of this phone, or null while it isn't in.
  Future<String?> phoneKey() async {
    final account = await _account();
    return account?.invite == null ? account?.key : null;
  }

  /// Null when this phone isn't in, and has no code to try.
  Future<_Account?> _account() =>
      _database.database.transaction((transaction) async {
        final households = await transaction.query('household', limit: 1);
        final saved = {
          for (final row in await transaction.query('local_state'))
            row['key']! as String: row['value']! as String,
        };
        final lastSync = int.tryParse(saved[_lastSyncName] ?? '');
        if (lastSync != null) {
          _lastSyncedAt = DateTime.fromMillisecondsSinceEpoch(lastSync);
        }
        final key = saved[_keyName];
        final memberId = saved['member_id'];
        if (households.isEmpty || key == null || memberId == null) return null;
        final homeId = households.first['id']! as String;
        final isIn = saved[_homeName] == homeId;
        final invite = saved[_inviteName];
        if (!isIn && invite == null) return null;
        return _Account(homeId, memberId, key, isIn ? null : invite);
      });

  /// The key is made up here and saved before asking. If the answer gets lost,
  /// asking again with the same one works.
  Future<_Account> _newAccount({String? invite}) =>
      _database.database.transaction((transaction) async {
        final households = await transaction.query('household', limit: 1);
        final saved = {
          for (final row in await transaction.query('local_state'))
            row['key']! as String: row['value']! as String,
        };
        if (households.isEmpty || saved['member_id'] == null) {
          throw StateError('Primero tenés que crear un hogar');
        }
        final homeId = households.first['id']! as String;
        // It is in already, so there is no code to try.
        if (saved case {_keyName: final key, _homeName: final home}
            when home == homeId) {
          return _Account(homeId, saved['member_id']!, key, null);
        }
        final random = Random.secure();
        final key = saved[_keyName] ??
            base64Url.encode(List.generate(32, (_) => random.nextInt(256)));
        final values = {_keyName: key, if (invite != null) _inviteName: invite};
        for (final MapEntry(key: name, :value) in values.entries) {
          await transaction
              .delete('local_state', where: 'key = ?', whereArgs: [name]);
          await transaction
              .insert('local_state', {'key': name, 'value': value});
        }
        return _Account(homeId, saved['member_id']!, key, invite);
      });

  /// Only if the household didn't change while asking.
  Future<void> _saveConnected(_Account account) =>
      _database.database.transaction((transaction) async {
        final rows = await transaction.query(
          'local_state',
          where: 'key = ? AND value = ?',
          whereArgs: [_keyName, account.key],
        );
        if (rows.isEmpty) throw const SyncInterruptedException();
        for (final name in [_homeName, _inviteName]) {
          await transaction
              .delete('local_state', where: 'key = ?', whereArgs: [name]);
        }
        await transaction
            .insert('local_state', {'key': _homeName, 'value': account.homeId});
      });

  Future<void> _forget() => _database.database.transaction((transaction) async {
        for (final name in const [
          _keyName,
          _homeName,
          _inviteName,
          _lastSyncName,
        ]) {
          await transaction
              .delete('local_state', where: 'key = ?', whereArgs: [name]);
        }
      });

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _inForeground = false;
      _next?.cancel();
      _stopListening();
    } else if (state == AppLifecycleState.resumed && !_inForeground) {
      _inForeground = true;
      _retry = _times.firstRetry;
      _listenRetry = _times.firstRetry;
      if (_isConnected) unawaited(sync());
    }
  }

  void _publish(ServerPhase phase, [String? reason]) {
    _state = ServerState(
      phase,
      reason: reason,
      lastSyncedAt: _lastSyncedAt,
      hasOwner: _hasOwner,
    );
    if (!_states.isClosed) _states.add(_state);
  }

  Future<void> dispose() async {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _changed?.cancel();
    _next?.cancel();
    _stopListening();
    await _localChanges.cancel();
    await _states.close();
  }
}

/// Who this phone is for the server.
class _Account {
  const _Account(this.homeId, this.memberId, this.key, this.invite);

  final String homeId;
  final String memberId;
  final String key;

  /// The code to get in with, while it isn't.
  final String? invite;
}
