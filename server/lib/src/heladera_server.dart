import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:shelf/shelf.dart';

import 'accounts.dart';
import 'attempt_limiter.dart';
import 'email_sender.dart';
import 'home_store.dart';
import 'news.dart';
import 'plans.dart';
import 'refusal.dart';
import 'registry.dart';
import 'vaults.dart';

/// Answers the phones. It knows nothing of ports or certificates.
class HeladeraServer {
  /// Without a [setupCode] nobody can create homes, and without [emails] nobody
  /// can sign in.
  HeladeraServer(
    this._registry,
    this._homes, {
    News? news,
    EmailSender? emails,
    String? setupCode,
    String Function(Request request) addressOf = connectionAddress,
    void Function(String line) log = _toStandardOutput,
    DateTime Function() now = DateTime.now,
  })  : _news = news ?? News(),
        _emails = emails,
        _setupCode = setupCode,
        _addressOf = addressOf,
        _log = log,
        _now = now,
        _limiter = AttemptLimiter(now: now),
        _codesSent = AttemptLimiter(now: now);

  static const _maxBodyBytes = 4 * 1024;

  /// The same limits phones have with each other.
  static const _maxSyncBytes = 1024 * 1024;
  static const _maxImageBytes = 10 * 1024 * 1024;
  static const _clockTolerance = Duration(minutes: 5);
  static final _imagePath = RegExp(r'^/sync/images/([0-9a-f]{64})$');
  static final _vaultPath =
      RegExp(r'^/account/vault(?:/drawings/([0-9a-f]{64}))?$');
  static final _vaultDrawing = RegExp(r'^[0-9a-f]{64}$');
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  final Registry _registry;
  final HomeStore _homes;
  final News _news;
  final EmailSender? _emails;
  final String? _setupCode;
  final String Function(Request request) _addressOf;
  final void Function(String line) _log;
  final DateTime Function() _now;
  final AttemptLimiter _limiter;

  /// Sending emails costs money, and people who didn't ask get them.
  final AttemptLimiter _codesSent;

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
        .replaceFirst(RegExp(r'^/sync/images/.*'), '/sync/images')
        .replaceFirst(RegExp(r'/drawings/.*'), '/drawings');
    _log('${request.method} $path ${response.statusCode}');
    return response;
  }

  Future<Response> _answer(Request request) async {
    final path = '/${request.url.path}';
    if (path == '/sync' || path.startsWith('/sync/')) {
      return _sync(request, path);
    }
    if (path == '/account' || path.startsWith('/account/')) {
      return _account(request, path);
    }
    switch ((request.method, path)) {
      case ('GET', '/health'):
        await _registry.check();
        return _json(200, {'ok': true});

      case ('POST', '/homes'):
        final data = await _read(request);
        await _checkCanCreateHomes(request);
        final homeId = _id(data, 'home_id');
        await _registry.createHome(
          homeId: homeId,
          memberId: _id(data, 'member_id'),
          key: _key(data),
          // Versions from before accounts don't say whose it is.
          ownership: request.headers[_sessionHeader] == null
              ? null
              : await _ownership(request, data),
        );
        return _json(200, {'home_id': homeId});

      case ('POST', '/homes/link'):
        final data = await _read(request);
        final phone = await _phone(request);
        await _registry.linkHome(phone, await _ownership(request, data));
        return _json(200, {'home_id': phone.homeId});

      case ('POST', '/homes/return'):
        final data = await _read(request);
        final invite = await _registry.inviteOwner(
          await _signedIn(request),
          _id(data, 'home_id'),
        );
        return _json(200, {
          'name': invite.name,
          'wifi_secret': invite.wifiSecret,
          'code': invite.code,
        });

      case ('POST', '/homes/remove'):
        final data = await _read(request);
        final owner = await _signedIn(request);
        final phone = ConnectedPhone(
          homeId: _id(data, 'home_id'),
          memberId: _id(data, 'member_id'),
        );
        await _registry.removeFromHome(owner, phone);
        _news.closePhone(phone);
        // So that the rest get the new secret now.
        _news.tellOthers(phone);
        return _json(200, const {});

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

  /// With a plan there is no need for the setup code. With the code, the account
  /// gets a plan as a gift.
  Future<void> _checkCanCreateHomes(Request request) async {
    final account = request.headers[_sessionHeader] == null
        ? null
        : await _signedIn(request);
    if (account != null && await _registry.plans.covers(account.id)) return;
    final code = request.headers['x-setup-code'];
    if (account != null && code == null) {
      throw const Refusal(402, 'plan_needed');
    }
    await _withCode(request, () async {
      final setupCode = _setupCode;
      if (setupCode == null || !_isSame(setupCode, code ?? '')) {
        throw const Refusal(403, 'setup_code');
      }
    });
    if (account != null) await _registry.plans.give(account.id);
  }

  /// Signing in, and what only the owner of a home can do.
  Future<Response> _account(Request request, String path) async {
    final accounts = _registry.accounts;
    switch ((request.method, path)) {
      case ('POST', '/account/code'):
        final email = Accounts.readEmail((await _read(request))['email']);
        final emails = _emails ?? (throw const Refusal(503, 'email_service'));
        final address = _addressOf(request);
        if (_codesSent.isBlocked(address)) {
          throw const Refusal(429, 'too_many_attempts');
        }
        await accounts.sendCode(email, (code) async {
          _codesSent.addFailure(address);
          try {
            await emails.sendCode(email, code);
          } catch (error) {
            // It may quote the address.
            _log('Email: ${error.runtimeType}');
            throw const Refusal(503, 'email_service');
          }
        });
        return _json(200, const {});

      case ('POST', '/account/sign-in'):
        final data = await _read(request);
        final email = Accounts.readEmail(data['email']);
        final code = data['code'];
        if (code is! String) throw const Refusal(400, 'code');
        final account = await _withCode(
          request,
          () => accounts.signIn(
            email: email,
            // Some people copy it with spaces.
            code: code.replaceAll(RegExp(r'\s'), ''),
            key: _key(data),
          ),
        );
        return _json(200, {'email': account.email});

      case ('GET', '/account'):
        final account = await _signedIn(request);
        // If it is on a phone of a home, removing it from there also ends this.
        if (await _phoneOrNull(request) case final phone?) {
          await accounts.seenOn(
            request.headers[_sessionHeader]!,
            homeId: phone.homeId,
            memberId: phone.memberId,
          );
        }
        return _json(200, {
          'email': account.email,
          'has_vault': await _registry.vaults.has(account),
          'plan': switch (await _registry.plans.of(account)) {
            null => null,
            final plan => {
                'kind': plan.kind.name,
                'state': plan.state.name,
                'until': plan.until?.millisecondsSinceEpoch,
                'grace_until':
                    plan.until?.add(Plans.grace).millisecondsSinceEpoch,
                'renews': plan.renews,
              },
          },
          // For the app to say whose a purchase is. Without it, nothing is sold.
          'store_tag': _registry.plans.store == null
              ? null
              : Plans.tagOf(account.id),
          'homes': [
            for (final home in await accounts.homesOf(account))
              {
                'id': home.id,
                'name': home.name,
                'created_at': home.createdAt.millisecondsSinceEpoch,
                'phones': home.phones,
              },
          ],
        });

      case ('POST', '/account/purchase'):
        final account = await _signedIn(request);
        final token = (await _read(request))['token'];
        if (token is! String || token.isEmpty) {
          throw const Refusal(400, 'token');
        }
        await _registry.plans.buy(account, token);
        return _json(200, const {});

      case ('POST', '/account/sign-out'):
        await _signedIn(request);
        await accounts.signOut(request.headers[_sessionHeader]!);
        return _json(200, const {});

      case ('DELETE', '/account'):
        final account = await _signedIn(request);
        final homes = await accounts.homesOf(account);
        // First who can come in, so that nobody puts back what is deleted.
        await accounts.delete(account);
        for (final home in homes) {
          _news.closeHome(home.id);
          await _homes.delete(home.id);
        }
        return _json(200, const {});

      case _ when _vaultPath.hasMatch(path):
        return _vault(request, path);

      default:
        throw const Refusal(404, 'not_found');
    }
  }

  /// The private lists of the account, which the server can't read.
  Future<Response> _vault(Request request, String path) async {
    final vaults = _registry.vaults;
    final account = await _signedIn(request);
    final drawing = _vaultPath.firstMatch(path)?.group(1);
    switch (request.method) {
      case 'GET' when drawing != null:
        final bytes = await vaults.drawing(account, drawing);
        if (bytes == null) throw const Refusal(404, 'not_found');
        return Response.ok(
          bytes,
          headers: {'content-type': 'application/octet-stream'},
        );

      case 'PUT' when drawing != null:
        final bytes = await _readBytes(request, _maxImageBytes);
        await vaults.saveDrawing(account, drawing, bytes);
        return _json(200, const {});

      case 'GET':
        final vault = await vaults.read(
          account,
          known: request.url.queryParameters['known'],
        );
        return _json(200, {
          'version': vault.version,
          'data': vault.data,
          'erased': vault.isErased,
        });

      case 'PUT':
        // Between the phones of one person the newest change wins too.
        _checkClock(request);
        final body = await _read(request, Vaults.maxDataLength * 2);
        if (body
            case {
              'base': final String? base,
              'data': final String data,
              'drawings': final List<Object?> drawings,
            } when drawings.every(_isVaultDrawing)) {
          if (data.length > Vaults.maxDataLength) {
            throw const Refusal(403, 'vault_full');
          }
          final saved = await vaults.write(
            account,
            base: base,
            data: data,
            drawings: drawings.cast<String>().toSet(),
          );
          return _json(
            200,
            {'version': saved.version, 'missing': saved.missing},
          );
        }
        throw const Refusal(400, 'vault');

      case 'DELETE':
        await vaults.erase(account);
        return _json(200, const {});

      default:
        throw const Refusal(404, 'not_found');
    }
  }

  static bool _isVaultDrawing(Object? name) =>
      name is String && _vaultDrawing.hasMatch(name);

  /// What phones ask each other, asked to the server.
  Future<Response> _sync(Request request, String path) async {
    final phone = await _phone(request);
    if (request.headers['x-protocol'] != '$syncProtocolVersion') {
      throw const Refusal(426, 'protocol');
    }
    _checkClock(request);
    final home = await _registry.stateOf(phone.homeId);
    if (!home.isCovered) throw const Refusal(402, 'plan_ended');
    final imageHash = _imagePath.firstMatch(path)?.group(1);
    final id = phone.memberId;
    try {
      switch ((request.method, path)) {
        case ('GET', '/sync'):
          return await _homes.use(
            phone.homeId,
            (copy) async => _json(200, {
              'id': copy.copyId,
              'has_owner': home.wifiSecret != null,
              // It changes when someone is removed.
              'wifi_secret': home.wifiSecret,
            }),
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
      if (refusal.reason
          case 'setup_code' || 'invite_unknown' || 'sign_in_code') {
        _limiter.addFailure(address);
      }
      rethrow;
    }
  }

  /// Apart from the key of the phone, as some requests need both.
  static const _sessionHeader = 'x-session';

  Future<SignedInAccount> _signedIn(Request request) async {
    final key = request.headers[_sessionHeader];
    final account = key == null ? null : await _registry.accounts.withKey(key);
    return account ?? (throw const Refusal(401, 'session'));
  }

  Future<HomeOwnership> _ownership(
    Request request,
    Map<String, Object?> data,
  ) async {
    final account = await _signedIn(request);
    final name = data['name'];
    if (name is! String || name.trim().isEmpty || name.length > 200) {
      throw const Refusal(400, 'name');
    }
    return HomeOwnership(
      account: account,
      name: name.trim(),
      wifiSecret: _secret(data, 'wifi_secret'),
    );
  }

  Future<ConnectedPhone> _phone(Request request) async =>
      await _phoneOrNull(request) ?? (throw const Refusal(401, 'key'));

  Future<ConnectedPhone?> _phoneOrNull(Request request) async {
    const scheme = 'Bearer ';
    final header = request.headers['authorization'] ?? '';
    return header.startsWith(scheme)
        ? await _registry.phoneWithKey(header.substring(scheme.length))
        : null;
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
  String _key(Map<String, Object?> data) => _secret(data, 'key');

  /// 32 random bytes.
  String _secret(Map<String, Object?> data, String field) {
    try {
      final secret = data[field]! as String;
      if (base64Url.decode(secret).length == 32) return secret;
    } on Object {
      // Refused below.
    }
    throw Refusal(400, field);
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
