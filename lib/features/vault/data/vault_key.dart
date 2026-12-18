import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'sodium.dart';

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
/// What locks is XChaCha20-Poly1305 from libsodium, which hides and signs in one
/// step. The `crypto` package only makes, from those bits, a key for each use.
class VaultKey {
  VaultKey._(this._secret);

  factory VaultKey.random() =>
      VaultKey._(Sodium.instance.randomBytes(_secretLength));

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

  /// The first byte of what is locked says how it was done.
  static const _version = 2;

  /// Everything takes a multiple of this, so that its size says little.
  static const _padding = 4096;

  final Uint8List _secret;

  /// Each use has its own key.
  late final _locking = Uint8List.fromList(_derived(2, 'lock'));
  late final _naming = Hmac(sha256, _derived(1, 'name'));

  List<int> _derived(int version, String use) => Hmac(sha256, _secret)
      .convert(utf8.encode('heladera vault $version $use'))
      .bytes;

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
    final length = 4 + content.length;
    final padded = Uint8List((length + _padding - 1) ~/ _padding * _padding)
      ..buffer.asByteData().setUint32(0, content.length)
      ..setAll(4, content);
    nonce ??= Sodium.instance.randomBytes(Sodium.nonceLength);
    final hidden = Sodium.instance.encrypt(
      padded,
      about: _about(_version, use),
      nonce: nonce,
      key: _locking,
    );
    return Uint8List(1 + nonce.length + hidden.length)
      ..[0] = _version
      ..setAll(1, nonce)
      ..setAll(1 + nonce.length, hidden);
  }

  /// Throws [WrongVaultKey] unless it is exactly what [seal] made with this key,
  /// and [FormatException] if a newer version of the app made it.
  Uint8List open(Uint8List sealed, {required String use}) {
    if (sealed.isEmpty) throw const WrongVaultKey();
    final padded = switch (sealed[0]) {
      _version => _openSealed(sealed, use),
      1 => _openFirstKind(sealed, use),
      > _version => throw const FormatException('Made by a newer version'),
      _ => null,
    };
    if (padded == null || padded.length < 4) throw const WrongVaultKey();
    final length = padded.buffer.asByteData().getUint32(0);
    if (length > padded.length - 4) throw const WrongVaultKey();
    return Uint8List.sublistView(padded, 4, 4 + length);
  }

  Uint8List? _openSealed(Uint8List sealed, String use) {
    const start = 1 + Sodium.nonceLength;
    if (sealed.length < start) return null;
    return Sodium.instance.decrypt(
      Uint8List.sublistView(sealed, start),
      about: _about(_version, use),
      nonce: Uint8List.sublistView(sealed, 1, start),
      key: _locking,
    );
  }

  static Uint8List _about(int version, String use) =>
      Uint8List.fromList([version, ...utf8.encode(use)]);

  // What was saved before libsodium. It is only read: the next time that it is
  // saved, it is locked the new way. Delete all of this once nothing of the first
  // kind is left.

  Uint8List? _openFirstKind(Uint8List sealed, String use) {
    const nonceLength = 16;
    const tagLength = 32;
    final end = sealed.length - tagLength;
    if (end < 1 + nonceLength) return null;
    final name = utf8.encode(use);
    final tag = Hmac(sha256, _derived(1, 'sign')).convert([
      ...(ByteData(4)..setUint32(0, name.length)).buffer.asUint8List(),
      ...name,
      ...Uint8List.sublistView(sealed, 0, end),
    ]).bytes;
    // Always looks at all of it, so the time it takes says nothing.
    var difference = 0;
    for (var i = 0; i < tagLength; i++) {
      difference |= tag[i] ^ sealed[end + i];
    }
    if (difference != 0) return null;

    final hiding = Hmac(sha256, _derived(1, 'hide'));
    final data = Uint8List.fromList(
      Uint8List.sublistView(sealed, 1 + nonceLength, end),
    );
    final block = Uint8List(nonceLength + 4)
      ..setAll(0, Uint8List.sublistView(sealed, 1, 1 + nonceLength));
    final counter = ByteData.sublistView(block, nonceLength);
    for (var start = 0, i = 0; start < data.length; start += 32, i++) {
      counter.setUint32(0, i);
      final stream = hiding.convert(block).bytes;
      final length = min(32, data.length - start);
      for (var j = 0; j < length; j++) {
        data[start + j] ^= stream[j];
      }
    }
    return data;
  }

  static Uint8List _bytes(int length, int Function(int index) byte) =>
      Uint8List.fromList(List.generate(length, byte));
}
