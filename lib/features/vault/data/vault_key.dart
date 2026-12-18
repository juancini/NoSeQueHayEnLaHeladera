import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

/// It isn't a recovery code, or it has a typo.
class InvalidRecoveryCode implements Exception {
  const InvalidRecoveryCode();
}

/// What was read wasn't locked with this key, or someone changed it.
class WrongVaultKey implements Exception {
  const WrongVaultKey();
}

/// Locks the private lists before they leave the phone.
///
/// It is 128 random bits, and the recovery code is those same bits written for a
/// person. Nobody else has them: the server only gets what comes out of [seal].
///
/// Everything is made with HMAC-SHA256, from the `crypto` package, in the usual
/// way: it is used as a stream of random-looking bytes to hide the text, and with
/// another key to sign the result (counter mode, then encrypt-then-MAC).
class VaultKey {
  VaultKey._(this._secret);

  factory VaultKey.random() {
    final random = Random.secure();
    return VaultKey._(_bytes(_secretLength, (_) => random.nextInt(256)));
  }

  /// Reads a recovery code, however it was typed.
  factory VaultKey.fromCode(String code) {
    final symbols = code
        .toUpperCase()
        .replaceAll(RegExp(r'[\s-]'), '')
        // The ones that look alike are not in the alphabet.
        .replaceAll('O', '0')
        .replaceAll(RegExp('[IL]'), '1');
    if (symbols.length != _codeLength) throw const InvalidRecoveryCode();
    var value = BigInt.zero;
    for (final symbol in symbols.split('')) {
      final digit = _alphabet.indexOf(symbol);
      if (digit < 0) throw const InvalidRecoveryCode();
      value = (value << 5) | BigInt.from(digit);
    }
    final check = (value & BigInt.from(0xfff)).toInt();
    value >>= 12;
    final secret = _bytes(
      _secretLength,
      (i) => ((value >> (8 * (_secretLength - 1 - i))) & BigInt.from(0xff))
          .toInt(),
    );
    if (_check(secret) != check) throw const InvalidRecoveryCode();
    return VaultKey._(secret);
  }

  static const _secretLength = 16;

  /// 128 bits and 12 to notice typos, in 28 symbols of 5 bits.
  static const _codeLength = 28;
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  static const _version = 1;
  static const _nonceLength = 16;
  static const _tagLength = 32;

  /// Everything takes a multiple of this, so that its size says little.
  static const _padding = 4096;

  final Uint8List _secret;

  /// Each use has its own key.
  late final _hiding = _derived('hide');
  late final _signing = _derived('sign');
  late final _naming = _derived('name');

  Hmac _derived(String use) => Hmac(
        sha256,
        Hmac(sha256, _secret)
            .convert(utf8.encode('heladera vault 1 $use'))
            .bytes,
      );

  /// The recovery code, like `7K2M-9QXA-…`.
  String get code {
    var value = BigInt.zero;
    for (final byte in _secret) {
      value = (value << 8) | BigInt.from(byte);
    }
    value = (value << 12) | BigInt.from(_check(_secret));
    final symbols = [
      for (var i = _codeLength - 1; i >= 0; i--)
        _alphabet[((value >> (5 * i)) & BigInt.from(31)).toInt()],
    ];
    return [
      for (var i = 0; i < _codeLength; i += 4) symbols.sublist(i, i + 4).join(),
    ].join('-');
  }

  static int _check(Uint8List secret) {
    final hash = sha256.convert(secret).bytes;
    return (hash[0] << 4) | (hash[1] >> 4);
  }

  /// What the server calls a drawing. With its real name, the server would notice
  /// when a home has the same one.
  String nameOf(String drawingHash) =>
      _naming.convert(utf8.encode(drawingHash)).toString();

  /// [use] says what it is, so that one thing can't be passed off as another.
  Uint8List seal(
    List<int> content, {
    required String use,
    @visibleForTesting Uint8List? nonce,
  }) {
    final random = Random.secure();
    final length = 4 + content.length;
    final padded = Uint8List((length + _padding - 1) ~/ _padding * _padding)
      ..buffer.asByteData().setUint32(0, content.length)
      ..setAll(4, content);
    nonce ??= _bytes(_nonceLength, (_) => random.nextInt(256));
    _hide(padded, nonce);
    final signed = Uint8List(1 + _nonceLength + padded.length)
      ..[0] = _version
      ..setAll(1, nonce)
      ..setAll(1 + _nonceLength, padded);
    return Uint8List(signed.length + _tagLength)
      ..setAll(0, signed)
      ..setAll(signed.length, _sign(signed, use));
  }

  /// Throws [WrongVaultKey] unless it is exactly what [seal] made with this key,
  /// and [FormatException] if a newer version of the app made it.
  Uint8List open(Uint8List sealed, {required String use}) {
    final end = sealed.length - _tagLength;
    if (end < 1 + _nonceLength) throw const WrongVaultKey();
    if (sealed[0] != _version) {
      throw const FormatException('Made by a newer version');
    }
    final signed = Uint8List.sublistView(sealed, 0, end);
    final tag = _sign(signed, use);
    // Always looks at all of it, so the time it takes says nothing.
    var difference = 0;
    for (var i = 0; i < _tagLength; i++) {
      difference |= tag[i] ^ sealed[end + i];
    }
    if (difference != 0) throw const WrongVaultKey();
    final nonce = Uint8List.sublistView(sealed, 1, 1 + _nonceLength);
    final padded = Uint8List.fromList(
      Uint8List.sublistView(sealed, 1 + _nonceLength, end),
    );
    _hide(padded, nonce);
    final length = padded.buffer.asByteData().getUint32(0);
    return Uint8List.sublistView(padded, 4, 4 + length);
  }

  /// Hides [data], or shows it if it was hidden.
  void _hide(Uint8List data, Uint8List nonce) {
    final block = Uint8List(_nonceLength + 4)..setAll(0, nonce);
    final counter = ByteData.sublistView(block, _nonceLength);
    for (var start = 0, i = 0; start < data.length; start += 32, i++) {
      counter.setUint32(0, i);
      final stream = _hiding.convert(block).bytes;
      final end = min(32, data.length - start);
      for (var j = 0; j < end; j++) {
        data[start + j] ^= stream[j];
      }
    }
  }

  List<int> _sign(Uint8List signed, String use) {
    final name = utf8.encode(use);
    final message = Uint8List(4 + name.length + signed.length)
      ..buffer.asByteData().setUint32(0, name.length)
      ..setAll(4, name)
      ..setAll(4 + name.length, signed);
    return _signing.convert(message).bytes;
  }

  static Uint8List _bytes(int length, int Function(int index) byte) =>
      Uint8List.fromList(List.generate(length, byte));
}
