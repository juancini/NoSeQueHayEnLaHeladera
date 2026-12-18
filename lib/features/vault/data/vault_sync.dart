import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/widgets.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../../core/database/app_database.dart';
import '../../groceries/data/drawing_image_storage.dart';
import '../../sync/data/account_sync.dart';
import 'key_guard.dart';
import 'vault_key.dart';
import 'vault_store.dart';

enum VaultPhase {
  /// The private lists are only on this phone. Maybe there are others in the
  /// account, which [AccountState.hasVault] says.
  off,

  /// The first time. Later it keeps saying how the last one went.
  saving,
  saved,

  /// It didn't work, and it will try again by itself.
  retrying,

  /// It won't work until someone does something. [VaultState.reason] says what.
  refused,

  /// What is in the account was locked with another key: someone started over on
  /// another phone. The new code is needed.
  locked,
}

class VaultState {
  const VaultState(this.phase, {this.reason, this.lastSavedAt});

  final VaultPhase phase;

  /// The word the server used to say no. `erased` when it was turned off on
  /// another phone.
  final String? reason;
  final DateTime? lastSavedAt;
}

/// There are private lists in the account already, locked with another key.
class VaultExists implements Exception {
  const VaultExists();
}

class VaultTimes {
  const VaultTimes({
    this.afterChange = const Duration(seconds: 2),
    this.whileOpen = const Duration(minutes: 10),
    this.firstRetry = const Duration(seconds: 10),
    this.longestRetry = const Duration(minutes: 5),
  });

  final Duration afterChange;
  final Duration whileOpen;
  final Duration firstRetry;
  final Duration longestRetry;
}

/// Keeps the private lists saved in the account, encrypted, while the app is open.
///
/// The server can't read them, so it can't merge either. Each time, this phone
/// brings what there is, merges it here, and sends everything back. If another
/// phone saved something in the meantime, the server refuses and it starts again.
class VaultSync with WidgetsBindingObserver {
  VaultSync(
    this._database, {
    required DrawingImageStorage drawings,
    required AccountSync account,
    VaultTimes times = const VaultTimes(),
    KeyGuard guard = const DeviceKeyGuard(),
  })  : _account = account,
        _guard = guard,
        _drawings = drawings,
        _store = VaultStore(_database, drawings),
        _times = times {
    WidgetsBinding.instance.addObserver(this);
    _localChanges = _database.localChanges.listen((_) {
      if (_state.phase == VaultPhase.off) return;
      _changed?.cancel();
      _changed = Timer(_times.afterChange, () => unawaited(_syncIfChanged()));
    });
    _signedIn = account.states
        .map((state) => state.email)
        .distinct()
        .listen((_) => unawaited(sync()));
  }

  // In `local_state`, apart from [VaultStore.keyName]. Signing out leaves them, so
  // the same person doesn't need the code to come back to this phone.
  static const _emailName = 'vault_email';
  static const _versionName = 'vault_version';
  static const _contentName = 'vault_content';

  static const _listsUse = 'lists';
  static const _maxTries = 5;

  final AppDatabase _database;
  final DrawingImageStorage _drawings;
  final AccountSync _account;
  final KeyGuard _guard;
  final VaultStore _store;
  final VaultTimes _times;
  final _states = StreamController<VaultState>.broadcast();
  late final StreamSubscription<void> _localChanges;
  late final StreamSubscription<void> _signedIn;

  VaultState _state = const VaultState(VaultPhase.off);
  DateTime? _lastSavedAt;
  Future<void>? _running;
  bool _again = false;
  bool _inForeground = true;
  bool _disposed = false;
  Timer? _changed;
  Timer? _next;
  late Duration _retry = _times.firstRetry;

  /// The key the server may have accepted lists with, without us knowing.
  VaultKey? _newKey;

  VaultState get state => _state;
  Stream<VaultState> get states => _states.stream;

  /// Whether what changes in the private lists goes to the account.
  bool get isOn =>
      _state.phase != VaultPhase.off && _state.phase != VaultPhase.locked;

  /// How many private lists there are on this phone, to say what will be saved.
  Future<int> countLists() => _store.countLists();

  /// Null when they aren't being saved, or this phone can no longer open its own.
  Future<String?> get recoveryCode async {
    final saved = await _database.readLocalState(VaultStore.keyName);
    return saved == null ? null : _guard.reveal(saved);
  }

  /// The email of someone else who was saving the private lists of this phone in
  /// their account, and may not want them in this one. Null if nobody was.
  Future<String?> savedByAnother() async {
    final email = await _database.readLocalState(_emailName);
    return email == (await _account.signedIn())?.email ? null : email;
  }

  /// Starts saving the private lists, with a new key. Throws [VaultExists] if
  /// there are some in the account already, unless they have to be replaced.
  ///
  /// When it returns, they are in the account.
  Future<void> turnOn({bool replace = false}) => _alone(() async {
        final (:email, :account) = await _whoIs();
        final vault = await account.readVault();
        final key = _newKey ??= VaultKey.random();
        if (vault.data case final data? when !replace && !_opens(key, data)) {
          throw const VaultExists();
        }
        final content = await _store.read();
        // If the phone can't keep it, better to find out before sending anything.
        await _guard.protect(key.code);
        final version = await _write(account, key, vault.version, content);
        if (version == null) throw const ServerRefusal(409, 'vault_changed');
        await _remember(email, key, version, content);
        _newKey = null;
        _publishSaved();
        await _account.refresh();
      });

  static bool _opens(VaultKey key, Uint8List data) {
    try {
      key.open(data, use: _listsUse);
      return true;
    } on WrongVaultKey {
      return false;
    }
  }

  /// Brings the private lists of the account, and saves the ones here with them.
  /// Throws [InvalidRecoveryCode] or [WrongVaultKey].
  Future<void> unlock(String code) async {
    final key = VaultKey.fromCode(code);
    await _alone(() async {
      final (:email, :account) = await _whoIs();
      final vault = await account.readVault();
      final data = vault.data;
      if (data == null) throw const ServerRefusal(404, 'vault_empty');
      key.open(data, use: _listsUse);
      await _saveState({
        VaultStore.keyName: await _guard.protect(key.code),
        _emailName: email,
      });
      await _trySync();
    });
  }

  /// Erases them from the account. They stay on this phone, and on the others.
  Future<void> turnOff() => _alone(() async {
        final (email: _, :account) = await _whoIs();
        await account.eraseVault();
        await _forget();
        _publish(VaultPhase.off);
        await _account.refresh();
      });

  Future<({String email, ServerAccount account})> _whoIs() async =>
      await _account.signedIn() ?? (throw const ServerRefusal(401, 'session'));

  /// Most changes are in shared lists, and the server has no business knowing when
  /// the private ones didn't change.
  Future<void> _syncIfChanged() async {
    if (_disposed) return;
    final content = await _store.read();
    if (_fingerprint(content.toJson()) !=
        await _database.readLocalState(_contentName)) {
      await sync();
    }
  }

  /// Saves now what changed. If it was already doing it, it does it once more
  /// after that.
  Future<void> sync() {
    if (_disposed) return Future.value();
    if (_running case final running?) {
      _again = true;
      return running;
    }
    return _run(() async {
      do {
        _again = false;
        await _trySync();
      } while (_again && !_disposed);
    });
  }

  /// Runs [action] when nothing else is running. What it throws is for whoever
  /// asked, and the state says the same as before.
  Future<void> _alone(Future<void> Function() action) async {
    while (_running != null) {
      await _running;
    }
    final done = Completer<void>();
    unawaited(
      _run(() async {
        try {
          await action();
          done.complete();
        } on ServerRefusal catch (refusal, stackTrace) {
          await _account.onRefusal(refusal);
          done.completeError(refusal, stackTrace);
        } catch (error, stackTrace) {
          done.completeError(error, stackTrace);
        }
      }),
    );
    return done.future;
  }

  Future<void> _run(Future<void> Function() action) {
    _changed?.cancel();
    _next?.cancel();
    return _running = action().whenComplete(() {
      _running = null;
      _scheduleNext();
    });
  }

  Future<void> _trySync() async {
    try {
      await _syncOnce();
    } on WrongVaultKey {
      _publish(VaultPhase.locked);
    } on ServerRefusal catch (refusal) {
      await _account.onRefusal(refusal);
      if (refusal.reason == 'session') {
        _publish(VaultPhase.off);
      } else {
        _publish(
          refusal.isTemporary ? VaultPhase.retrying : VaultPhase.refused,
          refusal.reason,
        );
      }
    } on FormatException {
      _publish(VaultPhase.refused, 'protocol');
    } catch (error, stackTrace) {
      if (_disposed) return;
      if (error is! IOException && error is! TimeoutException) {
        stderr.writeln('Vault sync failed: $error\n$stackTrace');
      }
      _publish(VaultPhase.retrying);
    }
  }

  Future<void> _syncOnce() async {
    final signedIn = await _account.signedIn();
    final code = await recoveryCode;
    if (signedIn == null ||
        code == null ||
        await _database.readLocalState(_emailName) != signedIn.email) {
      if (_state.phase != VaultPhase.off) _publish(VaultPhase.off);
      return;
    }
    if (_state.phase == VaultPhase.off) _publish(VaultPhase.saving);
    final key = VaultKey.fromCode(code);
    final account = signedIn.account;

    for (var i = 0; i < _maxTries; i++) {
      final known = await _database.readLocalState(_versionName);
      final vault = await account.readVault(known: known);
      if (vault.isErased && known != null) {
        // On another phone. Here they stay, and are no longer saved.
        await _forget();
        _publish(VaultPhase.off, 'erased');
        await _account.refresh();
        return;
      }
      var saved = await _database.readLocalState(_contentName);
      if (vault.data case final data?) {
        final opened = key.open(data, use: _listsUse);
        final json = utf8.decode(gzip.decode(opened));
        await _bring(account, key, VaultContent.fromJson(json));
        saved = _fingerprint(json);
      } else if (vault.version != known) {
        // It isn't there any more, as with a backup from before: all again.
        saved = null;
      }
      final content = await _store.read();
      if (_fingerprint(content.toJson()) == saved) {
        await _remember(signedIn.email, key, vault.version!, content);
        _publishSaved();
        return;
      }
      final version = await _write(account, key, vault.version, content);
      if (version == null) continue;
      await _remember(signedIn.email, key, version, content);
      _publishSaved();
      return;
    }
    // Someone is saving all the time.
    throw const ServerRefusal(503, 'vault_changed');
  }

  /// Merges [content] here, after bringing the drawings that it needs.
  Future<void> _bring(
    ServerAccount account,
    VaultKey key,
    VaultContent content,
  ) async {
    final here = await _drawings.availableHashes(content.drawings);
    final available = <String>{};
    final brought = <String>{};
    for (final source in content.drawings) {
      final hash = _drawings.hashFromSource(source);
      if (hash == null) continue;
      if (!here.contains(hash)) {
        final name = key.nameOf(hash);
        final Uint8List sealed;
        try {
          sealed = await account.readVaultDrawing(name);
        } on ServerRefusal catch (refusal) {
          // A phone that has it will send it again.
          if (refusal.reason == 'not_found') continue;
          rethrow;
        }
        try {
          await _drawings.storeDownloaded(
            hash,
            key.open(sealed, use: 'drawing $name'),
          );
        } on WrongVaultKey {
          // Damaged. The lists matter more.
          continue;
        }
        brought.add(source);
      }
      available.add(source);
    }
    await _store.merge(content.withDrawings(available));
    // What they were for may have been deleted here.
    for (final source in brought) {
      if (!await _database.isDrawingUsed(source)) {
        await _drawings.delete(source);
      }
    }
  }

  /// Returns the new version, or null if it wasn't [base] any more.
  Future<String?> _write(
    ServerAccount account,
    VaultKey key,
    String? base,
    VaultContent content,
  ) async {
    final hashes = {
      for (final source in content.drawings)
        if (_drawings.hashFromSource(source) case final hash?)
          key.nameOf(hash): hash,
    };
    final data = key.seal(
      gzip.encode(utf8.encode(content.toJson())),
      use: _listsUse,
    );
    try {
      var answer = await account.writeVault(
        base: base,
        data: data,
        drawings: [...hashes.keys],
      );
      if (answer.version == null) {
        for (final name in answer.missing) {
          final bytes = await _drawings.readHash(hashes[name]!);
          // It was deleted just now, so there is something newer to save.
          if (bytes == null) return null;
          await account.writeVaultDrawing(
            name,
            key.seal(bytes, use: 'drawing $name'),
          );
        }
        answer = await account.writeVault(
          base: base,
          data: data,
          drawings: [...hashes.keys],
        );
      }
      return answer.version;
    } on ServerRefusal catch (refusal) {
      if (refusal.reason == 'vault_changed') return null;
      rethrow;
    }
  }

  static String _fingerprint(String json) =>
      sha256.convert(utf8.encode(json)).toString();

  Future<void> _remember(
    String email,
    VaultKey key,
    String version,
    VaultContent content,
  ) async =>
      _saveState({
        VaultStore.keyName: await _guard.protect(key.code),
        _emailName: email,
        _versionName: version,
        _contentName: _fingerprint(content.toJson()),
      });

  /// All or nothing, and without the ones from before.
  Future<void> _saveState(Map<String, String> values) =>
      _database.database.transaction((transaction) async {
        await transaction.delete('local_state', where: "key LIKE 'vault_%'");
        for (final MapEntry(:key, :value) in values.entries) {
          await transaction.insert('local_state', {'key': key, 'value': value});
        }
      });

  Future<void> _forget() => _database.database.transaction((transaction) async {
        await transaction.delete('local_state', where: "key LIKE 'vault_%'");
        // That they were deleted only mattered to the other phones.
        await transaction.delete(
          'list',
          where: 'household_id IS NULL AND deleted_at IS NOT NULL',
        );
      });

  void _scheduleNext() {
    _next?.cancel();
    if (_disposed || !_inForeground) return;
    switch (_state.phase) {
      case VaultPhase.off:
        break;
      case VaultPhase.saved || VaultPhase.locked:
        _next = Timer(_times.whileOpen, () => unawaited(sync()));
      case VaultPhase.refused when _state.reason == 'protocol':
        // Only updating the app helps.
        break;
      default:
        _next = Timer(_retry, () => unawaited(sync()));
        final doubled = _retry * 2;
        _retry = doubled > _times.longestRetry ? _times.longestRetry : doubled;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _inForeground = false;
      _next?.cancel();
      // What just changed shouldn't wait until the app is open again.
      if (_changed?.isActive ?? false) unawaited(sync());
    } else if (state == AppLifecycleState.resumed && !_inForeground) {
      _inForeground = true;
      _retry = _times.firstRetry;
      if (_state.phase != VaultPhase.off) unawaited(sync());
    }
  }

  void _publishSaved() {
    _retry = _times.firstRetry;
    _lastSavedAt = DateTime.now();
    _publish(VaultPhase.saved);
  }

  void _publish(VaultPhase phase, [String? reason]) {
    _state = VaultState(phase, reason: reason, lastSavedAt: _lastSavedAt);
    if (!_states.isClosed) _states.add(_state);
  }

  Future<void> dispose() async {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _changed?.cancel();
    _next?.cancel();
    await _localChanges.cancel();
    await _signedIn.cancel();
    await _states.close();
  }
}
