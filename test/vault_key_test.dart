import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/sodium.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/vault_key.dart';

/// The one of the bytes from 0 to 15.
const _code = '000G-40R4-0M30-E209-185G-R38E-1YZ4';

/// As the app locked before libsodium: HMAC-SHA256 as a stream, and to sign.
Uint8List _firstKind(List<int> content, {required String use}) {
  final secret = List.generate(16, (i) => i);
  Hmac derived(String name) => Hmac(
        sha256,
        Hmac(sha256, secret).convert(utf8.encode('heladera vault 1 $name')).bytes,
      );
  final padded = Uint8List(4096)
    ..buffer.asByteData().setUint32(0, content.length)
    ..setAll(4, content);
  final nonce = List.generate(16, (i) => 100 + i);
  final hiding = derived('hide');
  for (var i = 0; i * 32 < padded.length; i++) {
    final count = (ByteData(4)..setUint32(0, i)).buffer.asUint8List();
    final stream = hiding.convert([...nonce, ...count]).bytes;
    for (var j = 0; j < 32; j++) {
      padded[i * 32 + j] ^= stream[j];
    }
  }
  final signed = [1, ...nonce, ...padded];
  final length = (ByteData(4)..setUint32(0, use.length)).buffer.asUint8List();
  final tag =
      derived('sign').convert([...length, ...utf8.encode(use), ...signed]).bytes;
  return Uint8List.fromList([...signed, ...tag]);
}

void main() {
  final content = Uint8List.fromList(utf8.encode('Regalos: bufanda ñandú'));

  test('does the same as another program written apart', () {
    // A Python one, with its own libsodium and HMAC, made these.
    final key = VaultKey.fromCode(_code);
    expect(key.code, _code);
    final sealed = key.seal(
      content,
      use: 'lists',
      nonce: Uint8List.fromList(List.generate(24, (i) => 100 + i)),
    );
    expect(sealed, hasLength(4137));
    expect('${sha256.convert(sealed)}', '9cde68755f77b35d4c3e0ecc57bfdc3b5d4de1a4e7fa02f33037ff5216c6abe6');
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

  test('libsodium gives nothing back unless it is all right', () {
    final sodium = Sodium.instance;
    final key = sodium.randomBytes(Sodium.keyLength);
    final nonce = sodium.randomBytes(Sodium.nonceLength);
    final about = Uint8List.fromList([1, 2]);
    final hidden =
        sodium.encrypt(content, about: about, nonce: nonce, key: key);
    expect(hidden, hasLength(content.length + Sodium.tagLength));
    Uint8List? open({Uint8List? data, Uint8List? context, Uint8List? by}) =>
        sodium.decrypt(
          data ?? hidden,
          about: context ?? about,
          nonce: nonce,
          key: by ?? key,
        );

    expect(open(), content);
    expect(open(data: Uint8List.fromList(hidden)..[0] ^= 1), isNull);
    expect(open(data: Uint8List(3)), isNull);
    expect(open(context: Uint8List(0)), isNull);
    expect(open(by: sodium.randomBytes(Sodium.keyLength)), isNull);
    // It would read beyond what it is given.
    expect(() => open(by: Uint8List(16)), throwsArgumentError);
    // Nothing at all can be locked too.
    final empty =
        sodium.encrypt(Uint8List(0), about: about, nonce: nonce, key: key);
    expect(open(data: empty), isEmpty);
    expect(sodium.randomBytes(32), isNot(sodium.randomBytes(32)));
  });

  test('what was saved before libsodium can still be read', () {
    final key = VaultKey.fromCode(_code);
    final old = _firstKind(content, use: 'lists');
    // The same that the app of before made.
    expect(old, hasLength(4145));
    expect(
      '${sha256.convert(_firstKind(content, use: 'lists'))}',
      '4c010aaa79da397845def06b6c4fb002ddadd5f13839fde68d2db8a3ebe7043f',
    );
    expect(key.open(old, use: 'lists'), content);
    for (final (data, use, by) in [
      (old, 'drawing', key),
      (old, 'lists', VaultKey.random()),
      (Uint8List.fromList(old)..[40] ^= 1, 'lists', key),
      (Uint8List.sublistView(old, 0, old.length - 1), 'lists', key),
    ]) {
      expect(
        () => by.open(data, use: use),
        throwsA(isA<WrongVaultKey>()),
      );
    }
    // It is saved the new way from then on.
    expect(key.seal(content, use: 'lists').first, 2);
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
      () => key.open(Uint8List.fromList(sealed)..[0] = 3, use: 'lists'),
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
      for (var i = 25; i + 32 <= zeros.length - 16; i += 32)
        base64.encode(Uint8List.sublistView(zeros, i, i + 32)),
    };
    expect(blocks, hasLength(128));
    expect(VaultKey.random().nameOf('a' * 64), isNot(key.nameOf('a' * 64)));
  });
}
