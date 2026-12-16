import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:heladera_sync/heladera_sync.dart';

/// Another phone of the household, on the same network.
///
/// Nobody else vouches for it, so both sign everything with the household's
/// secret.
class WifiSyncPeer implements SyncPeer {
  WifiSyncPeer({
    required HttpClient client,
    required Uri address,
    required SyncSignature signature,
    required String householdHash,
    required String memberId,
    String? expectedId,
  })  : _client = client,
        _address = address,
        _signature = signature,
        _householdHash = householdHash,
        _memberId = memberId,
        _expectedId = expectedId;

  static const protocolVersion = syncProtocolVersion;
  static const maxBodyBytes = 1024 * 1024;
  static const maxImageBytes = 10 * 1024 * 1024;

  final HttpClient _client;
  final Uri _address;
  final SyncSignature _signature;
  final String _householdHash;
  final String _memberId;

  /// Who it has to be. Null until it identifies itself if anyone will do.
  String? _expectedId;

  @override
  Future<String> identify() async {
    final random = Random.secure();
    final nonce =
        base64UrlEncode(List<int>.generate(32, (_) => random.nextInt(256)));
    final answer = await _post('/sync/verify', {'nonce': nonce});
    if (answer['protocol_version'] != protocolVersion) {
      throw const FormatException(
        'El otro dispositivo usa una versión de sincronización incompatible. '
        'Actualizá ambos dispositivos.',
      );
    }
    final id = answer['member_id'];
    if (id is! String ||
        id.isEmpty ||
        id == _memberId ||
        answer['nonce'] != nonce ||
        (_expectedId != null && id != _expectedId)) {
      throw const SyncAuthenticationException();
    }
    return _expectedId = id;
  }

  @override
  Future<Map<String, Object?>> negotiate(Map<String, Object?> request) =>
      _postToSamePeer('/sync/manifest', request);

  @override
  Future<Map<String, Object?>> exchange(Map<String, Object?> request) =>
      _postToSamePeer('/sync', request);

  @override
  Future<void> sendImage(String hash, Uint8List bytes) => _retry(() async {
        await _send(
          'POST',
          '/sync/images/$hash',
          bytes,
          contentType: imageContentType(bytes).mimeType,
          maxAnswerBytes: maxBodyBytes,
        );
      });

  @override
  Future<Uint8List> getImage(String hash) => _retry(() async {
        final bytes = await _send(
          'GET',
          '/sync/images/$hash',
          const [],
          maxAnswerBytes: maxImageBytes,
        );
        if (sha256.convert(bytes).toString() != hash) {
          throw const FormatException(
            'El hash de la imagen descargada no coincide',
          );
        }
        return bytes;
      });

  Future<Map<String, Object?>> _postToSamePeer(
    String path,
    Map<String, Object?> data,
  ) async {
    final answer = await _post(path, data);
    if (answer['member_id'] != _expectedId) {
      throw const SyncAuthenticationException();
    }
    return answer;
  }

  Future<Map<String, Object?>> _post(
    String path,
    Map<String, Object?> data,
  ) async {
    final answer = jsonDecode(
      utf8.decode(
        await _send(
          'POST',
          path,
          utf8.encode(
            jsonEncode({
              ...data,
              'member_id': _memberId,
              'household_hash': _householdHash,
            }),
          ),
          contentType: 'application/json; charset=utf-8',
          maxAnswerBytes: maxBodyBytes,
        ),
      ),
    );
    if (answer is! Map<String, dynamic>) {
      throw const FormatException(
        'La respuesta de sincronización no es válida',
      );
    }
    if (answer['household_hash'] != _householdHash) {
      throw const FormatException('La respuesta pertenece a otro hogar');
    }
    return answer;
  }

  /// Sends a signed request and returns the answer once its signature checks.
  Future<Uint8List> _send(
    String method,
    String path,
    List<int> body, {
    String? contentType,
    required int maxAnswerBytes,
  }) async {
    final uri = Uri(
      scheme: _address.scheme,
      host: _address.host,
      port: _address.port,
      path: path,
    );
    final request =
        await _client.openUrl(method, uri).timeout(const Duration(seconds: 15));
    final timestamp = SyncSignature.now();
    request.headers
      ..set('X-Household', _householdHash)
      ..set('X-Member', _memberId)
      ..set('X-Time', timestamp)
      ..set('X-Signature', _signature.sign(timestamp, body));
    if (contentType != null) {
      request.headers.set(HttpHeaders.contentTypeHeader, contentType);
    }
    if (body.isNotEmpty) request.add(body);
    final response = await request.close().timeout(const Duration(seconds: 30));
    final answer = await readBytes(response, maxAnswerBytes)
        .timeout(const Duration(seconds: 30));
    final status = response.statusCode;
    if (status == HttpStatus.unauthorized) {
      throw const SyncAuthenticationException();
    }
    if (status >= 400 && status < 500) {
      throw FormatException(
        'El otro dispositivo rechazó la solicitud ($status)',
      );
    }
    if (status != HttpStatus.ok) {
      throw HttpException(
        'El otro dispositivo respondió con un error ($status)',
        uri: uri,
      );
    }
    final answerTime = response.headers.value('X-Time');
    final answerSignature = response.headers.value('X-Signature');
    if (answerTime == null ||
        answerSignature == null ||
        response.headers.value('X-Household') != _householdHash ||
        !_signature.verify(answerTime, answer, answerSignature)) {
      throw const FormatException(
        'La respuesta del otro dispositivo no es válida',
      );
    }
    return answer;
  }

  /// A drawing that fails doesn't start the whole sync again.
  Future<T> _retry<T>(Future<T> Function() transfer) async {
    for (var attempt = 0;; attempt++) {
      try {
        return await transfer();
      } catch (error) {
        if (!isRetryable(error) || attempt >= 3) rethrow;
        await Future<void>.delayed(Duration(seconds: 1 << attempt));
      }
    }
  }

  static bool isRetryable(Object error) =>
      error is SocketException ||
      error is TimeoutException ||
      error is SyncInterruptedException ||
      (error is HttpException &&
          RegExp(r'\(5\d{2}\)$').hasMatch(error.message));

  static ContentType imageContentType(Uint8List bytes) =>
      ContentType('image', DrawingStore.isSvg(bytes) ? 'svg+xml' : 'png');

  static Future<Uint8List> readBytes(
    Stream<List<int>> stream,
    int maxBytes,
  ) async {
    final builder = BytesBuilder(copy: false);
    await for (final chunk in stream) {
      if (builder.length + chunk.length > maxBytes) {
        throw const BodyTooLargeException();
      }
      builder.add(chunk);
    }
    return builder.takeBytes();
  }
}

class BodyTooLargeException implements Exception {
  const BodyTooLargeException();
}
