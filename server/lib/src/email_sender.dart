import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// How the sign-in codes reach people.
abstract interface class EmailSender {
  /// Throws when it couldn't be sent.
  Future<void> sendCode(String email, String code);
}

/// Shows the codes instead of sending them, to try it without a domain. Whoever
/// sees them can sign in as anyone, so it is never for a server online.
class ConsoleEmails implements EmailSender {
  const ConsoleEmails(this._print);

  final void Function(String line) _print;

  @override
  Future<void> sendCode(String email, String code) async =>
      _print('Código para entrar: $code');
}

/// Sends a request and returns its status. Tests use their own.
typedef PostJson = Future<int> Function(
  Uri address,
  Map<String, String> headers,
  Map<String, Object?> body,
);

/// Sends them with resend.com.
class ResendEmails implements EmailSender {
  ResendEmails({
    required String key,
    required String from,
    PostJson post = _post,
  })  : _key = key,
        _from = from,
        _postJson = post;

  static final _address = Uri.https('api.resend.com', '/emails');

  final String _key;
  final String _from;
  final PostJson _postJson;

  @override
  Future<void> sendCode(String email, String code) async {
    final status = await _postJson(
      _address,
      {HttpHeaders.authorizationHeader: 'Bearer $_key'},
      {
        'from': _from,
        'to': [email],
        // In the subject too, to read it without opening the email.
        'subject': '$code es tu código para entrar a la heladerApp',
        'text': 'Tu código para entrar a la heladerApp es $code.\n\n'
            'Sirve por 10 minutos. Si no lo pediste vos, podés ignorar este '
            'mensaje: sin el código nadie puede entrar.\n',
      },
    );
    if (status < 200 || status >= 300) {
      throw HttpException('The email service answered $status');
    }
  }

  static Future<int> _post(
    Uri address,
    Map<String, String> headers,
    Map<String, Object?> body,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.postUrl(address);
      headers.forEach(request.headers.set);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response =
          await request.close().timeout(const Duration(seconds: 15));
      await response.drain<void>();
      return response.statusCode;
    } finally {
      client.close(force: true);
    }
  }
}
