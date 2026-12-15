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
  ]) async {
    final answer = jsonDecode(
      utf8.decode(
        await _request(
          method,
          path,
          data == null ? const [] : utf8.encode(jsonEncode(data)),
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
    List<int> body,
  ) async {
    final answer = await _send(
      method,
      path,
      headers: {
        HttpHeaders.authorizationHeader: 'Bearer $_key',
        'x-protocol': '$syncProtocolVersion',
        'x-time': '${DateTime.now().millisecondsSinceEpoch}',
      },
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
