import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'sync_client.dart';

/// How a request reaches the server. Tests skip the network with their own.
typedef ServerSend = Future<({int status, Uint8List body})> Function(
  String method,
  String path, {
  required Map<String, String> headers,
  required List<int> body,
});

/// Opens a request whose answer arrives little by little.
typedef ServerOpen = Future<({int status, Stream<List<int>> body})> Function(
  String path, {
  required Map<String, String> headers,
});

/// What the server says in the request that stays open.
abstract final class ServerNews {
  static const stillHere = '.';
  static const changed = '!';
}

/// The server, as one more device to sync with.
///
/// The connection is encrypted and proves who the server is, so unlike a phone
/// on the same network, only this device has to identify itself.
class ServerSyncPeer implements SyncPeer {
  ServerSyncPeer({required ServerSend send, required String key})
      : _send = send,
        _key = key;

  final ServerSend _send;
  final String _key;

  /// Whether the household is of some account. Null until it syncs.
  bool? get hasOwner => _hasOwner;
  bool? _hasOwner;

  /// What the phones of the household have to use over wifi from now on. Null
  /// until it syncs, and when the household has no owner.
  String? get wifiSecret => _wifiSecret;
  String? _wifiSecret;

  @override
  Future<String> identify() async {
    final answer = await _ask('GET', '/sync');
    _hasOwner = answer['has_owner'] as bool?;
    _wifiSecret = answer['wifi_secret'] as String?;
    final id = answer['id'];
    if (id is! String || id.isEmpty) {
      throw const FormatException('La respuesta del servidor no es válida');
    }
    return id;
  }

  /// Says `true` when something changed on the server, and `false` now and then
  /// just to say that it is still there. It ends when the connection does.
  Stream<bool> news(ServerOpen open) {
    StreamSubscription<List<int>>? body;
    var cancelled = false;
    late final StreamController<bool> news;

    Future<void> start() async {
      try {
        final answer = await open('/sync/news', headers: _headers);
        if (answer.status != HttpStatus.ok) {
          final body = await answer.body.expand((chunk) => chunk).toList();
          throw ServerRefusal.from(answer.status, body);
        }
        body = answer.body.listen(
          (chunk) => news.add(
            utf8
                .decode(chunk, allowMalformed: true)
                .contains(ServerNews.changed),
          ),
          onError: news.addError,
          onDone: news.close,
        );
        // Nobody was waiting for it any more. It would stay open for ever.
        if (cancelled) await body?.cancel();
      } catch (error, stackTrace) {
        if (cancelled) return;
        news.addError(error, stackTrace);
        await news.close();
      }
    }

    news = StreamController(
      onListen: start,
      onCancel: () {
        cancelled = true;
        return body?.cancel();
      },
    );
    return news.stream;
  }

  Map<String, String> get _headers => {
        HttpHeaders.authorizationHeader: 'Bearer $_key',
        'x-protocol': '$syncProtocolVersion',
        'x-time': '${DateTime.now().millisecondsSinceEpoch}',
      };

  /// Takes a household to the server. [setupCode] is the one of whoever runs it,
  /// and isn't needed when the account of the [owner] has a plan.
  /// Without an [owner] it is nobody's, as before there were accounts.
  ///
  /// This and [acceptInvite] can be asked again with the same key when the answer
  /// gets lost.
  Future<void> createHome({
    required String homeId,
    required String memberId,
    required String? setupCode,
    HomeOwner? owner,
  }) =>
      _ask(
        'POST',
        '/homes',
        {
          'home_id': homeId,
          'member_id': memberId,
          'key': _key,
          ...?owner?._data,
        },
        {
          if (setupCode != null) 'x-setup-code': setupCode,
          ...?owner?._headers,
        },
      );

  /// Gives an [owner] to the household of this phone, which is already there.
  Future<void> linkHome(HomeOwner owner) =>
      _ask('POST', '/homes/link', owner._data, owner._headers);

  /// A code that lets one more phone in.
  Future<String> createInvite() async {
    final code = (await _ask('POST', '/invites'))['code'];
    if (code is! String || code.isEmpty) {
      throw const FormatException('La respuesta del servidor no es válida');
    }
    return code;
  }

  Future<void> acceptInvite({
    required String code,
    required String memberId,
  }) =>
      _ask(
        'POST',
        '/invites/accept',
        {'code': code, 'member_id': memberId, 'key': _key},
      );

  @override
  Future<Map<String, Object?>> negotiate(Map<String, Object?> request) =>
      _ask('POST', '/sync/manifest', request);

  @override
  Future<Map<String, Object?>> exchange(Map<String, Object?> request) =>
      _ask('POST', '/sync', request);

  @override
  Future<void> sendImage(String hash, Uint8List bytes) =>
      _request('POST', '/sync/images/$hash', bytes);

  @override
  Future<Uint8List> getImage(String hash) =>
      _request('GET', '/sync/images/$hash', const []);

  Future<Map<String, Object?>> _ask(
    String method,
    String path, [
    Map<String, Object?>? data,
    Map<String, String> headers = const {},
  ]) =>
      _askJson(_send, method, path, {..._headers, ...headers}, data);

  Future<Uint8List> _request(String method, String path, List<int> body) =>
      _askBytes(_send, method, path, _headers, body);

  /// Sends requests to the server at [address] for real.
  static ServerSend over(HttpClient client, Uri address) => (
        method,
        path, {
        required headers,
        required body,
      }) async {
        final request = await client
            .openUrl(method, address.resolve(path))
            .timeout(const Duration(seconds: 15));
        headers.forEach(request.headers.set);
        if (body.isNotEmpty) request.add(body);
        final response =
            await request.close().timeout(const Duration(seconds: 30));
        final bytes = BytesBuilder(copy: false);
        await response.forEach((chunk) {
          if (bytes.length + chunk.length > _maxAnswerBytes) {
            throw const FormatException('La respuesta es demasiado grande');
          }
          bytes.add(chunk);
        }).timeout(const Duration(seconds: 30));
        return (status: response.statusCode, body: bytes.takeBytes());
      };

  static const _maxAnswerBytes = 10 * 1024 * 1024;

  /// The same as [over], for requests that stay open.
  static ServerOpen openOver(HttpClient client, Uri address) => (
        path, {
        required headers,
      }) async {
        final request = await client
            .getUrl(address.resolve(path))
            .timeout(const Duration(seconds: 15));
        headers.forEach(request.headers.set);
        final response =
            await request.close().timeout(const Duration(seconds: 30));
        return (status: response.statusCode, body: response);
      };
}

/// Who a home is of. The server keeps its name and its wifi secret too, to bring
/// it back whole on another phone.
class HomeOwner {
  const HomeOwner({
    required this.session,
    required this.name,
    required this.wifiSecret,
  });

  /// The key of a signed in [ServerAccount].
  final String session;
  final String name;
  final String wifiSecret;

  Map<String, String> get _headers => {ServerAccount._header: session};
  Map<String, Object?> get _data => {'name': name, 'wifi_secret': wifiSecret};
}

/// The account of whoever pays for a home, on this phone.
class ServerAccount {
  ServerAccount({required ServerSend send, required String key})
      : _send = send,
        _key = key;

  static const _header = 'x-session';

  final ServerSend _send;

  /// Made up by the phone, like the one of [ServerSyncPeer] but apart from it.
  final String _key;

  /// Sends a code to [email], to sign in with it.
  static Future<void> requestCode(ServerSend send, String email) =>
      _askJson(send, 'POST', '/account/code', const {}, {'email': email});

  /// The first time it creates the account. It can be asked again with the same
  /// key when the answer gets lost. Returns the email as the server wrote it.
  Future<String> signIn({required String email, required String code}) async =>
      _email(
        await _askJson(_send, 'POST', '/account/sign-in', const {}, {
          'email': email,
          'code': code,
          'key': _key,
        }),
      );

  /// With the [phoneKey] that this phone uses to sync, the server knows that the
  /// session is on it, and ends it if the phone is removed from the home.
  Future<
      ({
        String email,
        List<ServerHome> homes,
        bool hasVault,
        ServerPlan? plan,
        String? storeTag,
      })> read({String? phoneKey}) async {
    final answer = await _askJson(_send, 'GET', '/account', {
      _header: _key,
      if (phoneKey != null) HttpHeaders.authorizationHeader: 'Bearer $phoneKey',
    });
    return (
      email: _email(answer),
      homes: [
        for (final home in answer['homes'] as List? ?? const [])
          if (home case {'id': final String id})
            (id: id, name: home['name'] as String? ?? ''),
      ],
      hasVault: answer['has_vault'] == true,
      plan: ServerPlan._read(answer['plan'] as Map<String, Object?>?),
      storeTag: answer['store_tag'] as String?,
    );
  }

  // The vault: the private lists, encrypted by whoever uses this.

  static const _vault = '/account/vault';

  /// Without `data` when it is still the version [known], when there is none, or
  /// when it was erased.
  Future<ServerVault> readVault({String? known}) async {
    final answer = await _ask(
      'GET',
      known == null ? _vault : '$_vault?known=${Uri.encodeComponent(known)}',
    );
    if (answer
        case {
          'version': final String? version,
          'data': final String? data,
          'erased': final bool isErased,
        }) {
      return (
        version: version,
        data: data == null ? null : base64.decode(data),
        isErased: isErased,
      );
    }
    throw const FormatException('La respuesta del servidor no es válida');
  }

  /// Saves [data] only if the server still has the version [base]. Without a
  /// version in the answer, the drawings in `missing` have to go first.
  Future<({String? version, List<String> missing})> writeVault({
    required String? base,
    required Uint8List data,
    required List<String> drawings,
  }) async {
    final answer = await _askJson(
      _send,
      'PUT',
      _vault,
      {_header: _key, 'x-time': '${DateTime.now().millisecondsSinceEpoch}'},
      {'base': base, 'data': base64.encode(data), 'drawings': drawings},
    );
    if (answer
        case {
          'version': final String? version,
          'missing': final List<dynamic> missing,
        }) {
      return (version: version, missing: missing.cast<String>());
    }
    throw const FormatException('La respuesta del servidor no es válida');
  }

  Future<void> eraseVault() => _ask('DELETE', _vault);

  Future<Uint8List> readVaultDrawing(String name) => _askBytes(
        _send,
        'GET',
        '$_vault/drawings/$name',
        {_header: _key},
        const [],
      );

  Future<void> writeVaultDrawing(String name, Uint8List bytes) => _askBytes(
        _send,
        'PUT',
        '$_vault/drawings/$name',
        {_header: _key},
        bytes,
      );

  /// What it takes to bring a home of the account to a phone that has nothing:
  /// the same as in an invite, with a code for the server.
  Future<({String name, String wifiSecret, String code})> returnTo(
    String homeId,
  ) async {
    final answer =
        await _ask('POST', '/homes/return', {'home_id': homeId});
    if (answer
        case {
          'name': final String name,
          'wifi_secret': final String wifiSecret,
          'code': final String code,
        }) {
      return (name: name, wifiSecret: wifiSecret, code: code);
    }
    throw const FormatException('La respuesta del servidor no es válida');
  }

  /// Takes someone out of a home of the account. Their phone no longer syncs, and
  /// the others get a new wifi secret the next time they do.
  Future<void> removeFromHome(String homeId, String memberId) => _ask(
        'POST',
        '/homes/remove',
        {'home_id': homeId, 'member_id': memberId},
      );

  /// Gives the account what was bought in the store with [token]. It can be said
  /// again when the answer gets lost.
  Future<void> buy(String token) =>
      _ask('POST', '/account/purchase', {'token': token});

  Future<void> signOut() => _ask('POST', '/account/sign-out');

  /// The account, and its homes on the server.
  Future<void> delete() => _ask('DELETE', '/account');

  Future<Map<String, Object?>> _ask(
    String method,
    String path, [
    Map<String, Object?>? data,
  ]) =>
      _askJson(_send, method, path, {_header: _key}, data);

  static String _email(Map<String, Object?> answer) {
    if (answer case {'email': final String email}) return email;
    throw const FormatException('La respuesta del servidor no es válida');
  }
}

/// What an account has paid, as the server says it.
class ServerPlan {
  const ServerPlan({
    required this.kind,
    required this.state,
    this.until,
    this.graceUntil,
    this.renews,
  });

  static ServerPlan? _read(Map<String, Object?>? data) => switch (data) {
        {
          'kind': final String kind,
          'state': final String state,
          'until': final int? until,
          'grace_until': final int? graceUntil,
        } =>
          ServerPlan(
            kind: kind,
            state: ServerPlanState.values.asNameMap()[state] ??
                ServerPlanState.active,
            until: _date(until),
            graceUntil: _date(graceUntil),
            renews: data['renews'] as bool?,
          ),
        _ => null,
      };

  static DateTime? _date(int? millis) =>
      millis == null ? null : DateTime.fromMillisecondsSinceEpoch(millis);

  /// `gift`, `trial`, `month` or `year`. A newer server may have others.
  final String kind;
  final ServerPlanState state;

  /// Null when it has no end.
  final DateTime? until;

  /// Until when there is time to renew it before anything stops.
  final DateTime? graceUntil;

  /// Whether the store will charge it again. Null when nobody pays for it.
  final bool? renews;

  /// Whether what is paid can be used.
  bool get isGood => state != ServerPlanState.ended;
}

enum ServerPlanState { active, grace, ended }

typedef ServerVault = ({String? version, Uint8List? data, bool isErased});

/// A home of an account.
typedef ServerHome = ({String id, String name});

Future<Map<String, Object?>> _askJson(
  ServerSend send,
  String method,
  String path,
  Map<String, String> headers, [
  Map<String, Object?>? data,
]) async {
  final body = data == null ? const <int>[] : utf8.encode(jsonEncode(data));
  final answer = jsonDecode(
    utf8.decode(await _askBytes(send, method, path, headers, body)),
  );
  if (answer is! Map<String, dynamic>) {
    throw const FormatException('La respuesta del servidor no es válida');
  }
  return answer;
}

Future<Uint8List> _askBytes(
  ServerSend send,
  String method,
  String path,
  Map<String, String> headers,
  List<int> body,
) async {
  final answer = await send(method, path, headers: headers, body: body);
  if (answer.status != HttpStatus.ok) {
    throw ServerRefusal.from(answer.status, answer.body);
  }
  return answer.body;
}

/// The server understood and said no, or couldn't answer now.
class ServerRefusal implements Exception {
  const ServerRefusal(this.status, this.reason);

  factory ServerRefusal.from(int status, List<int> body) {
    try {
      final data = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      return ServerRefusal(status, data['error']! as String);
    } on Object {
      // Something between the phone and the server answered.
      return ServerRefusal(status, 'unknown');
    }
  }

  final int status;

  /// One word for the app to explain, like `clock` or `key`.
  final String reason;

  /// Whether trying later may work without anyone doing anything.
  bool get isTemporary => status >= 500 || status == 429;

  @override
  String toString() => 'ServerRefusal($status, $reason)';
}
