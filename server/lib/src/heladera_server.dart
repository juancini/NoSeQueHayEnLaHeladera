import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shelf/shelf.dart';

import 'attempt_limiter.dart';
import 'refusal.dart';
import 'registry.dart';

/// Answers the phones. It knows nothing of ports or certificates.
class HeladeraServer {
  /// Without a [setupCode] nobody can create homes.
  HeladeraServer(
    this._registry, {
    String? setupCode,
    String Function(Request request) addressOf = _connectionAddress,
    void Function(String line) log = _toStandardOutput,
    DateTime Function() now = DateTime.now,
  })  : _setupCode = setupCode,
        _addressOf = addressOf,
        _log = log,
        _limiter = AttemptLimiter(now: now);

  static const _maxBodyBytes = 4 * 1024;
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final Registry _registry;
  final String? _setupCode;
  final String Function(Request request) _addressOf;
  final void Function(String line) _log;
  final AttemptLimiter _limiter;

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
    _log('${request.method} /${request.url.path} ${response.statusCode}');
    return response;
  }

  Future<Response> _answer(Request request) async {
    switch ((request.method, '/${request.url.path}')) {
      case ('GET', '/health'):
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

  Future<Map<String, Object?>> _read(Request request) async {
    final bytes = <int>[];
    await for (final chunk in request.read()) {
      bytes.addAll(chunk);
      if (bytes.length > _maxBodyBytes) throw const Refusal(413, 'too_large');
    }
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

  static String _connectionAddress(Request request) =>
      (request.context['shelf.io.connection_info'] as HttpConnectionInfo?)
          ?.remoteAddress
          .address ??
      '';

  static void _toStandardOutput(String line) => stdout.writeln(line);
}
