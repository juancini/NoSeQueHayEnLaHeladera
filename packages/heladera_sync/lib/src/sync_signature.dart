import 'dart:convert';

import 'package:crypto/crypto.dart';

/// How devices that share a household's secret prove it to each other, without
/// ever sending it.
class SyncSignature {
  factory SyncSignature(String encodedSecret) {
    final secret = base64Url.decode(encodedSecret);
    if (secret.length != 32) throw const SyncAuthenticationException();
    return SyncSignature._(secret);
  }

  const SyncSignature._(this._secret);

  final List<int> _secret;

  static const _clockToleranceMs = 5 * 60 * 1000;
  static final _format = RegExp(r'^[0-9a-f]{64}$');

  /// Names a household without revealing its id.
  static String householdHash(String householdId) =>
      sha256.convert(utf8.encode(householdId)).toString();

  static String now() =>
      DateTime.now().toUtc().millisecondsSinceEpoch.toString();

  String sign(String timestamp, List<int> body) => Hmac(sha256, _secret)
      .convert([...utf8.encode('$timestamp\n'), ...body]).toString();

  /// Whether [signature] was made with this secret, for this [body] and less
  /// than five minutes away from now.
  bool verify(String timestampText, List<int> body, String signature) {
    final timestamp = int.tryParse(timestampText);
    if (timestamp == null ||
        (DateTime.now().toUtc().millisecondsSinceEpoch - timestamp).abs() >
            _clockToleranceMs ||
        !_format.hasMatch(signature)) {
      return false;
    }
    return _constantTimeEquals(sign(timestampText, body), signature);
  }

  bool _constantTimeEquals(String expected, String actual) {
    if (expected.length != actual.length) return false;
    var difference = 0;
    for (var i = 0; i < expected.length; i++) {
      difference |= expected.codeUnitAt(i) ^ actual.codeUnitAt(i);
    }
    return difference == 0;
  }
}

class SyncAuthenticationException implements Exception {
  const SyncAuthenticationException();

  @override
  String toString() => 'ese teléfono ya no está en el hogar, o todavía no se '
      'enteró de que alguien salió. Si sigue en el hogar, abrí la app ahí con '
      'internet';
}
