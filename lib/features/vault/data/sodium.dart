import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// The few things used from libsodium, a library that many have studied for years.
/// Nothing here is cryptography: it only hands it the bytes.
///
/// Android gets it from `android/app/build.gradle.kts`. A computer has to have it
/// installed to run the tests: `libsodium23` on Debian and Ubuntu, `libsodium`
/// with Homebrew.
class Sodium {
  Sodium._(DynamicLibrary library)
      : _random = library.lookupFunction<Void Function(Pointer<Uint8>, Size),
            void Function(Pointer<Uint8>, int)>('randombytes_buf'),
        _encrypt = library.lookupFunction<_EncryptNative, _Encrypt>(
          'crypto_aead_xchacha20poly1305_ietf_encrypt',
        ),
        _decrypt = library.lookupFunction<_DecryptNative, _Decrypt>(
          'crypto_aead_xchacha20poly1305_ietf_decrypt',
        ) {
    final init = library
        .lookupFunction<Int32 Function(), int Function()>('sodium_init');
    if (init() < 0) throw StateError('libsodium did not start');
  }

  static final instance = Sodium._(_open());

  /// Of XChaCha20-Poly1305: the key, the nonce and the signature it adds.
  static const keyLength = 32;
  static const nonceLength = 24;
  static const tagLength = 16;

  final void Function(Pointer<Uint8>, int) _random;
  final _Encrypt _encrypt;
  final _Decrypt _decrypt;

  static DynamicLibrary _open() {
    if (Platform.isIOS) return DynamicLibrary.process();
    final names = Platform.isWindows
        ? const ['libsodium.dll']
        : Platform.isMacOS
            ? const [
                '/opt/homebrew/lib/libsodium.dylib',
                '/usr/local/lib/libsodium.dylib',
                'libsodium.dylib',
              ]
            : const ['libsodium.so', 'libsodium.so.26', 'libsodium.so.23'];
    for (final name in names) {
      try {
        return DynamicLibrary.open(name);
      } on ArgumentError {
        // Maybe it has another name.
      }
    }
    throw StateError('libsodium is not installed: ${names.join(', ')}');
  }

  Uint8List randomBytes(int length) => using((arena) {
        final bytes = arena<Uint8>(length);
        _random(bytes, length);
        return Uint8List.fromList(bytes.asTypedList(length));
      });

  /// Hides [message] and signs it, together with [about], which isn't hidden nor
  /// included. A [nonce] must never be used twice with the same [key].
  Uint8List encrypt(
    Uint8List message, {
    required Uint8List about,
    required Uint8List nonce,
    required Uint8List key,
  }) {
    _checkLengths(nonce, key);
    return using((arena) {
      final out = arena<Uint8>(message.length + tagLength);
      final length = arena<Uint64>();
      final hiding = _copy(arena, key);
      try {
        final result = _encrypt(
          out,
          length,
          _copy(arena, message),
          message.length,
          _copy(arena, about),
          about.length,
          nullptr,
          _copy(arena, nonce),
          hiding,
        );
        if (result != 0) throw StateError('libsodium could not encrypt');
        return Uint8List.fromList(out.asTypedList(length.value));
      } finally {
        hiding.asTypedList(key.length).fillRange(0, key.length, 0);
      }
    });
  }

  /// Null unless [hidden] is exactly what [encrypt] made with the same [about],
  /// [nonce] and [key].
  Uint8List? decrypt(
    Uint8List hidden, {
    required Uint8List about,
    required Uint8List nonce,
    required Uint8List key,
  }) {
    _checkLengths(nonce, key);
    if (hidden.length < tagLength) return null;
    return using((arena) {
      final out = arena<Uint8>(hidden.length - tagLength + 1);
      final length = arena<Uint64>();
      final showing = _copy(arena, key);
      try {
        final result = _decrypt(
          out,
          length,
          nullptr,
          _copy(arena, hidden),
          hidden.length,
          _copy(arena, about),
          about.length,
          _copy(arena, nonce),
          showing,
        );
        if (result != 0) return null;
        return Uint8List.fromList(out.asTypedList(length.value));
      } finally {
        showing.asTypedList(key.length).fillRange(0, key.length, 0);
      }
    });
  }

  /// libsodium reads as much as it expects, whatever it is given.
  static void _checkLengths(Uint8List nonce, Uint8List key) {
    if (nonce.length != nonceLength || key.length != keyLength) {
      throw ArgumentError('Wrong length of nonce or key');
    }
  }

  static Pointer<Uint8> _copy(Arena arena, Uint8List bytes) {
    final pointer = arena<Uint8>(bytes.isEmpty ? 1 : bytes.length);
    pointer.asTypedList(bytes.length).setAll(0, bytes);
    return pointer;
  }
}

typedef _EncryptNative = Int32 Function(
  Pointer<Uint8> out,
  Pointer<Uint64> outLength,
  Pointer<Uint8> message,
  Uint64 messageLength,
  Pointer<Uint8> about,
  Uint64 aboutLength,
  Pointer<Uint8> unused,
  Pointer<Uint8> nonce,
  Pointer<Uint8> key,
);
typedef _Encrypt = int Function(
  Pointer<Uint8>,
  Pointer<Uint64>,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  Pointer<Uint8>,
  Pointer<Uint8>,
);
typedef _DecryptNative = Int32 Function(
  Pointer<Uint8> out,
  Pointer<Uint64> outLength,
  Pointer<Uint8> unused,
  Pointer<Uint8> hidden,
  Uint64 hiddenLength,
  Pointer<Uint8> about,
  Uint64 aboutLength,
  Pointer<Uint8> nonce,
  Pointer<Uint8> key,
);
typedef _Decrypt = int Function(
  Pointer<Uint8>,
  Pointer<Uint64>,
  Pointer<Uint8>,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint8>,
  Pointer<Uint8>,
);
