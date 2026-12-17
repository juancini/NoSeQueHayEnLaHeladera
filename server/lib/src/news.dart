import 'dart:async';
import 'dart:convert';

import 'package:heladera_sync/heladera_sync.dart';

import 'registry.dart';

/// Tells the phones that are open when something changed in their home.
///
/// Each one has a request that never ends, and gets a character now and then. It
/// never says what changed: they find out by syncing.
class News {
  News({Duration heartbeat = const Duration(seconds: 25)}) {
    // It keeps whatever is in the middle from closing a quiet connection, and
    // finds out about the phones that left.
    _heartbeat = Timer.periodic(heartbeat, (_) {
      for (final listeners in _homes.values) {
        for (final listener in listeners.values) {
          listener.add(_stillHere);
        }
      }
    });
  }

  static final _stillHere = utf8.encode(ServerNews.stillHere);
  static final _changed = utf8.encode(ServerNews.changed);

  late final Timer _heartbeat;

  /// By home and member.
  final Map<String, Map<String, StreamController<List<int>>>> _homes = {};

  int get listenerCount =>
      _homes.values.fold(0, (count, listeners) => count + listeners.length);

  /// A phone has one at a time: a new one ends the one it had.
  Stream<List<int>> listen(ConnectedPhone phone) {
    final listeners = _homes.putIfAbsent(phone.homeId, () => {});
    unawaited(listeners[phone.memberId]?.close());
    late final StreamController<List<int>> listener;
    listener = StreamController(
      onCancel: () {
        if (!identical(listeners[phone.memberId], listener)) return;
        listeners.remove(phone.memberId);
        if (listeners.isEmpty) _homes.remove(phone.homeId);
      },
    );
    listeners[phone.memberId] = listener;
    return (listener..add(_stillHere)).stream;
  }

  /// Something of [phone] was saved, so the others have something to ask for.
  void tellOthers(ConnectedPhone phone) {
    final listeners = _homes[phone.homeId]?.entries ?? const [];
    for (final MapEntry(key: memberId, value: listener) in listeners) {
      if (memberId != phone.memberId) listener.add(_changed);
    }
  }

  /// For a home that no longer exists.
  void closeHome(String homeId) {
    for (final listener in [...?_homes.remove(homeId)?.values]) {
      unawaited(listener.close());
    }
  }

  Future<void> close() async {
    _heartbeat.cancel();
    final listeners = [
      for (final home in _homes.values) ...home.values,
    ];
    _homes.clear();
    // Not waiting for each one: a phone that left never reads the end.
    for (final listener in listeners) {
      unawaited(listener.close());
    }
  }
}
