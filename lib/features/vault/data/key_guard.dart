import 'dart:io';

import 'package:flutter/services.dart';

/// Keeps a secret locked while it is saved on the phone.
abstract interface class KeyGuard {
  /// What to save instead of [secret].
  Future<String> protect(String secret);

  /// The secret of what was [saved]. Null when it can't be opened any more, as
  /// after Android copied the app and its data to another phone.
  Future<String?> reveal(String saved);
}

/// On Android, with a key of the phone itself, in its Keystore. Elsewhere it is
/// saved as it is: a computer is only for trying the app, and iPhone is on hold.
class DeviceKeyGuard implements KeyGuard {
  const DeviceKeyGuard({bool? isAndroid}) : _isAndroid = isAndroid;

  static const _channel = MethodChannel('heladera/keys');

  /// Marks what was locked, so that what was saved before that still works.
  static const _locked = 'keystore:';

  final bool? _isAndroid;

  @override
  Future<String> protect(String secret) async {
    if (!(_isAndroid ?? Platform.isAndroid)) return secret;
    final locked = await _channel.invokeMethod<String>('wrap', secret);
    return '$_locked${locked!}';
  }

  @override
  Future<String?> reveal(String saved) async {
    if (!saved.startsWith(_locked)) return saved;
    return _channel.invokeMethod<String>(
      'unwrap',
      saved.substring(_locked.length),
    );
  }
}
