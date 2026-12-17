import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:shelf/shelf.dart';

import 'attempt_limiter.dart';
import 'home_store.dart';
import 'news.dart';
import 'refusal.dart';
import 'registry.dart';

/// Answers the phones. It knows nothing of ports or certificates.
class HeladeraServer {
  /// Without a [setupCode] nobody can create homes.
  HeladeraServer(
    this._registry,
    this._homes, {
    News? news,
    String? setupCode,
    String Function(Request request) addressOf = connectionAddress,
    void Function(String line) log = _toStandardOutput,
    DateTime Function() now = DateTime.now,
  })  : _news = news ?? News(),
        _setupCode = setupCode,
        _addressOf = addressOf,
        _log = log,
        _now = now,
        _limiter = AttemptLimiter(now: now);

  static const _maxBodyBytes = 4 * 1024;

  /// The same limits phones have with each other.
  static const _maxSyncBytes = 1024 * 1024;
  static const _maxImageBytes = 10 * 1024 * 1024;
  static const _clockTolerance = Duration(minutes: 5);
  static final _imagePath = RegExp(r'^/sync/images/([0-9a-f]{64})$');
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final Registry _registry;
  final HomeStore _homes;
  final News _news;
  final String? _setupCode;
  final String Function(Request request) _addressOf;
  final void Function(String line) _log;
  final DateTime Function() _now;
  final AttemptLimiter _limiter;

  /// Ends what never ends by itself, so that the server can stop.
  Future<void> close() => _news.close();

  Future<Response> call(Request request) async {
    Response response;
    try {
      response = await _answer(request);
    } on Refusal catch (refusal) {
      response = _json(refusal.status, {'error': refusal.reason});
    } catch (error, stackTrace) {
      // Database errors quote what was being saved, so only say the type.
      _log('${error.runtimeType}\n$stackTrace');
      response = _json(500, {'error': 'internal'});
    }
    // Not which drawing: the same one has the same name in every home.
    final path = '/${request.url.path}'
        .replaceFirst(RegExp(r'^/sync/images/.*'), '/sync/images');
    _log('${request.method} $path ${response.statusCode}');
    return response;
  }

  Future<Response> _answer(Request request) async {
    final path = '/${request.url.path}';
    if (path == '/sync' || path.startsWith('/sync/')) {
      return _sync(request, path);
    }
    switch ((request.method, path)) {
      case ('GET', '/health'):
        await _registry.check();
        return _json(200, {'ok': true});

      case ('POST', '/homes'):
        final data = await _read(request);
        await _withCode(request, () async {
          final setupCode = _setupCode;
          if (setupCode == null ||
              !_isSame(setupCode, request.headers['x-setup-code'] ?? '')) {
            throw const Refusal(403, 'setup_code');
          }
        });
        final homeId = _id(data, 'home_id');
        await _registry.createHome(
          homeId: homeId,
          memberId: _id(data, 'member_id'),
          key: _key(data),
        );
        return _json(200, {'home_id': homeId});

      case ('POST', '/invites'):
        final invite = await _registry.createInvite(await _phone(request));
        return _json(200, {
          'code': invite.code,
          'expires_at': invite.expiresAt.millisecondsSinceEpoch,
        });

      case ('POST', '/invites/accept'):
        final data = await _read(request);
        final code = data['code'];
        if (code is! String) throw const Refusal(400, 'code');
        final homeId = await _withCode(
          request,
          () => _registry.acceptInvite(
            code: code,
            memberId: _id(data, 'member_id'),
            key: _key(data),
          ),
        );
        return _json(200, {'home_id': homeId});

      default:
        throw const Refusal(404, 'not_found');
    }
  }

  /// What phones ask each other, asked to the server.
  Future<Response> _sync(Request request, String path) async {
    final phone = await _phone(request);
    if (request.headers['x-protocol'] != '$syncProtocolVersion') {
      throw const Refusal(426, 'protocol');
    }
    _checkClock(request);
    final imageHash = _imagePath.firstMatch(path)?.group(1);
    final id = phone.memberId;
    try {
      switch ((request.method, path)) {
        case ('GET', '/sync'):
          return await _homes.use(
            phone.homeId,
            (home) async => _json(200, {'id': home.copyId}),
          );

        case ('POST', '/sync/manifest'):
          final data = await _read(request, _maxSyncBytes);
          return await _homes.use(
            phone.homeId,
            (home) async => _json(200, await home.negotiate(id, data)),
          );

        case ('POST', '/sync'):
          final data = await _read(request, _maxSyncBytes);
          final answer = await _homes.use(
            phone.homeId,
            (home) => home.exchange(id, data),
          );
          if (data['changes'] case [_, ...]) _news.tellOthers(phone);
          return _json(200, answer);

        case ('GET', '/sync/news'):
          return Response.ok(
            _news.listen(phone),
            headers: {
              'content-type': 'text/plain',
              // Nobody in between should keep it for later.
              'cache-control': 'no-store',
              'x-accel-buffering': 'no',
            },
            context: {'shelf.io.buffer_output': false},
          );

        case ('POST', _) when imageHash != null:
          final bytes = await _readBytes(request, _maxImageBytes);
          await _homes.use(
            phone.homeId,
            (home) => home.receiveImage(id, imageHash, bytes),
          );
          return _json(200, const {});

        case ('GET', _) when imageHash != null:
          final bytes = await _homes.use(
            phone.homeId,
            (home) => home.imageFor(id, imageHash),
          );
          if (bytes == null) throw const Refusal(404, 'not_found');
          return Response.ok(
            bytes,
            headers: {'content-type': 'application/octet-stream'},
          );

        default:
          throw const Refusal(404, 'not_found');
      }
    } on SyncInterruptedException {
      throw const Refusal(503, 'try_again');
    } on FormatException {
      // The app can't do anything about the details.
      throw const Refusal(400, 'sync');
    }
  }

  /// The newest change wins, so a phone that lives in the future would always
  /// win.
  void _checkClock(Request request) {
    final millis = int.tryParse(request.headers['x-time'] ?? '');
    if (millis == null ||
        _now().difference(DateTime.fromMillisecondsSinceEpoch(millis)).abs() >
            _clockTolerance) {
      throw const Refusal(400, 'clock');
    }
  }

  /// Runs [check], which throws when the code is wrong. Only codes count as
  /// attempts: a removed phone keeps trying its old key, and that must not block
  /// the others on its network.
  Future<T> _withCode<T>(Request request, Future<T> Function() check) async {
    final address = _addressOf(request);
    if (_limiter.isBlocked(address)) {
      throw const Refusal(429, 'too_many_attempts');
    }
    try {
      return await check();
    } on Refusal catch (refusal) {
      if (refusal.reason case 'setup_code' || 'invite_unknown') {
        _limiter.addFailure(address);
      }
      rethrow;
    }
  }

  Future<ConnectedPhone> _phone(Request request) async {
    const scheme = 'Bearer ';
    final header = request.headers['authorization'] ?? '';
    final phone = header.startsWith(scheme)
        ? await _registry.phoneWithKey(header.substring(scheme.length))
        : null;
    return phone ?? (throw const Refusal(401, 'key'));
  }

  Future<Uint8List> _readBytes(Request request, int maxBytes) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in request.read()) {
      bytes.add(chunk);
      if (bytes.length > maxBytes) throw const Refusal(413, 'too_large');
    }
    return bytes.takeBytes();
  }

  Future<Map<String, Object?>> _read(
    Request request, [
    int maxBytes = _maxBodyBytes,
  ]) async {
    final bytes = await _readBytes(request, maxBytes);
    try {
      return jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
    } on Object {
      throw const Refusal(400, 'body');
    }
  }

  String _id(Map<String, Object?> data, String field) {
    final id = data[field];
    if (id is! String || !_uuid.hasMatch(id)) throw Refusal(400, field);
    return id;
  }

  /// The phone makes up its own key, so it can ask again when an answer gets
  /// lost. It has to be impossible to guess.
  String _key(Map<String, Object?> data) {
    try {
      final key = data['key']! as String;
      if (base64Url.decode(key).length == 32) return key;
    } on Object {
      // Refused below.
    }
    throw const Refusal(400, 'key');
  }

  /// Comparing fingerprints takes the same time however close the code is.
  static bool _isSame(String a, String b) =>
      sha256.convert(utf8.encode(a)) == sha256.convert(utf8.encode(b));

  static Response _json(int status, Map<String, Object?> data) => Response(
        status,
        body: jsonEncode(data),
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  /// Whoever is at the other end of the connection.
  static String connectionAddress(Request request) =>
      (request.context['shelf.io.connection_info'] as HttpConnectionInfo?)
          ?.remoteAddress
          .address ??
      '';

  /// For a server behind a proxy, which is at the other end of every connection:
  /// it says who it was for in [header]. Only for a proxy that always writes it,
  /// or anyone could say they are someone else.
  static String Function(Request request) addressFrom(String header) =>
      (request) => request.headers[header] ?? connectionAddress(request);

  static void _toStandardOutput(String line) => stdout.writeln(line);
}
