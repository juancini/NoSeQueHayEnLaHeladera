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

  @override
  Future<String> identify() async {
    final answer = await _ask('GET', '/sync');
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

  /// Takes a household to the server. [setupCode] is the one of whoever runs it.
  ///
  /// This and [acceptInvite] can be asked again with the same key when the answer
  /// gets lost.
  Future<void> createHome({
    required String homeId,
    required String memberId,
    required String setupCode,
  }) =>
      _ask(
        'POST',
        '/homes',
        {'home_id': homeId, 'member_id': memberId, 'key': _key},
        {'x-setup-code': setupCode},
      );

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
  ]) async {
    final answer = jsonDecode(
      utf8.decode(
        await _request(
          method,
          path,
          data == null ? const [] : utf8.encode(jsonEncode(data)),
          headers,
        ),
      ),
    );
    if (answer is! Map<String, dynamic>) {
      throw const FormatException('La respuesta del servidor no es válida');
    }
    return answer;
  }

  Future<Uint8List> _request(
    String method,
    String path,
    List<int> body, [
    Map<String, String> headers = const {},
  ]) async {
    final answer = await _send(
      method,
      path,
      headers: {..._headers, ...headers},
      body: body,
    );
    if (answer.status != HttpStatus.ok) {
      throw ServerRefusal.from(answer.status, answer.body);
    }
    return answer.body;
  }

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
