import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/vault_key.dart';

/// The one of the bytes from 0 to 15.
const _code = '000G-40R4-0M30-E209-185G-R38E-1YZ4';

void main() {
  final content = utf8.encode('Regalos: bufanda ñandú');

  test('does the same as another program written apart', () {
    // A Python one, with its own HMAC, made these.
    final key = VaultKey.fromCode(_code);
    expect(key.code, _code);
    final sealed = key.seal(
      content,
      use: 'lists',
      nonce: Uint8List.fromList(List.generate(16, (i) => 100 + i)),
    );
    expect(sealed, hasLength(4145));
    expect(
      '${sha256.convert(sealed)}',
      '4c010aaa79da397845def06b6c4fb002ddadd5f13839fde68d2db8a3ebe7043f',
    );
    expect(
      key.nameOf('a' * 64),
      '736c16c46088e3996f6af9c0e5977d9a0b54b5c5193dfa48727ad24a648b51f4',
    );
  });

  test('the recovery code brings the same key back, however it is typed', () {
    final key = VaultKey.random();
    expect(
      key.code,
      matches(r'^([0-9A-HJKMNP-TV-Z]{4}-){6}[0-9A-HJKMNP-TV-Z]{4}$'),
    );
    expect(VaultKey.random().code, isNot(key.code));
    final sealed = key.seal(content, use: 'lists');
    for (final typed in [
      key.code,
      ' ${key.code.toLowerCase()} ',
      key.code.replaceAll('-', ' '),
      key.code.replaceAll('-', '').replaceAll('0', 'o').replaceAll('1', 'l'),
    ]) {
      expect(VaultKey.fromCode(typed).open(sealed, use: 'lists'), content);
    }
  });

  test('typos in the code are noticed', () {
    const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
    for (var i = 0; i < _code.length; i++) {
      if (_code[i] == '-') continue;
      for (final other in alphabet.split('')) {
        if (other == _code[i]) continue;
        final typed = _code.replaceRange(i, i + 1, other);
        expect(
          () => VaultKey.fromCode(typed),
          throwsA(isA<InvalidRecoveryCode>()),
          reason: typed,
        );
      }
    }
    for (final typed in [
      '',
      '123456',
      '${_code}0',
      _code.substring(1),
      'ñ' * 28,
    ]) {
      expect(
        () => VaultKey.fromCode(typed),
        throwsA(isA<InvalidRecoveryCode>()),
        reason: typed,
      );
    }
  });

  test('only the same key opens it, and only whole', () {
    final key = VaultKey.random();
    final sealed = key.seal(content, use: 'lists');
    expect(key.open(sealed, use: 'lists'), content);
    void refuses(Uint8List data, {String use = 'lists', VaultKey? by}) =>
        expect(
          () => (by ?? key).open(data, use: use),
          throwsA(isA<WrongVaultKey>()),
        );

    refuses(sealed, by: VaultKey.random());
    // Something of one place can't be passed off as of another.
    refuses(sealed, use: 'drawing');
    for (var i = 1; i < sealed.length; i += 97) {
      refuses(Uint8List.fromList(sealed)..[i] ^= 1);
    }
    refuses(Uint8List.fromList(sealed)..[sealed.length - 1] ^= 1);
    refuses(Uint8List.sublistView(sealed, 0, sealed.length - 1));
    refuses(Uint8List(10));
    // That isn't another key: the app is old.
    expect(
      () => key.open(Uint8List.fromList(sealed)..[0] = 2, use: 'lists'),
      throwsFormatException,
    );
  });

  test('what comes out says almost nothing', () {
    final key = VaultKey.random();
    final one = key.seal(content, use: 'lists');
    // The same thing twice doesn't look the same, and more takes the same.
    expect(key.seal(content, use: 'lists'), isNot(one));
    expect(
      key.seal([...content, ...content], use: 'lists'),
      hasLength(one.length),
    );
    expect(key.seal(Uint8List(5000), use: 'lists').length, one.length + 4096);
    // The blocks of something that repeats don't repeat.
    final zeros = key.seal(Uint8List(4000), use: 'lists');
    final blocks = {
      for (var i = 17; i + 32 <= zeros.length - 32; i += 32)
        base64.encode(Uint8List.sublistView(zeros, i, i + 32)),
    };
    expect(blocks, hasLength(128));
    expect(VaultKey.random().nameOf('a' * 64), isNot(key.nameOf('a' * 64)));
  });
}
