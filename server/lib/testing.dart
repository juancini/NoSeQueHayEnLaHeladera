/// For the tests of the server and of the app.
library;

import 'dart:typed_data';

import 'package:heladera_sync/heladera_sync.dart';
import 'package:shelf/shelf.dart';

import 'heladera_server.dart';

/// Sends the requests straight to a server, without a network. It is asked for
/// the server every time, since a test may restart it.
ServerSend sendTo(HeladeraServer Function() server) => (
      method,
      path, {
      required headers,
      required body,
    }) async {
      final response = await server()(
        Request(
          method,
          Uri.parse('http://server$path'),
          headers: headers,
          body: body,
        ),
      );
      final bytes = BytesBuilder(copy: false);
      await response.read().forEach(bytes.add);
      return (status: response.statusCode, body: bytes.takeBytes());
    };

/// Opens a request that never ends, in the same way.
ServerOpen openTo(HeladeraServer Function() server) =>
    (path, {required headers}) async {
      final response = await server()(
        Request('GET', Uri.parse('http://server$path'), headers: headers),
      );
      return (status: response.statusCode, body: response.read());
    };
