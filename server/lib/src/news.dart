import 'dart:async';
import 'dart:convert';

import 'package:heladera_sync/heladera_sync.dart';

import 'registry.dart';

typedef _Listeners = Map<String, List<StreamController<List<int>>>>;

/// Tells the phones that are open when something changed in their home.
///
/// Each one has a request that never ends, and gets a character now and then. It
/// never says what changed: they find out by syncing.
class News {
  News({Duration heartbeat = const Duration(seconds: 25)}) {
    // It keeps whatever is in the middle from closing a quiet connection, and
    // finds out about the phones that left.
    _heartbeat = Timer.periodic(heartbeat, (_) {
      for (final listener in _homes.values.expand(_all)) {
        listener.add(_stillHere);
      }
    });
  }

  static final _stillHere = utf8.encode(ServerNews.stillHere);
  static final _changed = utf8.encode(ServerNews.changed);

  /// Android copies the app with its key to a new phone, and then two of them are
  /// the same member. More than this are requests that were left open.
  static const _maxPerMember = 3;

  late final Timer _heartbeat;

  /// By home and member, from the oldest to the newest.
  final Map<String, _Listeners> _homes = {};

  int get listenerCount => _homes.values.expand(_all).length;

  static Iterable<StreamController<List<int>>> _all(_Listeners listeners) =>
      listeners.values.expand((ofMember) => ofMember);

  Stream<List<int>> listen(ConnectedPhone phone) {
    final ofMember = _homes
        .putIfAbsent(phone.homeId, () => {})
        .putIfAbsent(phone.memberId, () => []);
    late final StreamController<List<int>> listener;
    listener = StreamController(onCancel: () => _remove(phone, listener));
    ofMember.add(listener);
    if (ofMember.length > _maxPerMember) {
      unawaited(ofMember.removeAt(0).close());
    }
    return (listener..add(_stillHere)).stream;
  }

  void _remove(
    ConnectedPhone phone,
    StreamController<List<int>> listener,
  ) {
    final listeners = _homes[phone.homeId];
    final ofMember = listeners?[phone.memberId];
    if (listeners == null || ofMember == null || !ofMember.remove(listener)) {
      return;
    }
    if (ofMember.isEmpty) listeners.remove(phone.memberId);
    if (listeners.isEmpty) _homes.remove(phone.homeId);
  }

  /// Something of [phone] was saved, so the others have something to ask for.
  void tellOthers(ConnectedPhone phone) {
    final listeners = _homes[phone.homeId]?.entries ?? const [];
    for (final MapEntry(key: memberId, value: ofMember) in listeners) {
      // There is no telling which copy of the phone it was, so if there are two,
      // both hear it. For the one that did it, it is one sync too many.
      if (memberId == phone.memberId && ofMember.length < 2) continue;
      for (final listener in ofMember) {
        listener.add(_changed);
      }
    }
  }

  /// For a phone that is no longer in.
  void closePhone(ConnectedPhone phone) {
    final listeners = _homes[phone.homeId];
    for (final listener in [...?listeners?.remove(phone.memberId)]) {
      unawaited(listener.close());
    }
    if (listeners?.isEmpty ?? false) _homes.remove(phone.homeId);
  }

  /// For a home that no longer exists.
  void closeHome(String homeId) {
    for (final listener in _all(_homes.remove(homeId) ?? const {}).toList()) {
      unawaited(listener.close());
    }
  }

  Future<void> close() async {
    _heartbeat.cancel();
    final listeners = _homes.values.expand(_all).toList();
    _homes.clear();
    // Not waiting for each one: a phone that left never reads the end.
    for (final listener in listeners) {
      unawaited(listener.close());
    }
  }
}
