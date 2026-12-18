import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/vault/data/key_guard.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('heladera/keys');
  late List<(String, Object?)> asked;

  /// What the native side does, with a lock that anyone can see through.
  setUp(() {
    asked = [];
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (call) async {
      asked.add((call.method, call.arguments));
      final value = call.arguments as String;
      return switch (call.method) {
        'wrap' => 'locked($value)',
        // Null, as when it was locked on another phone.
        _ => value.startsWith('locked(')
            ? value.substring(7, value.length - 1)
            : null,
      };
    });
    addTearDown(
      () => binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
  });

  test('on Android it asks the phone to lock it, and to open it', () async {
    const guard = DeviceKeyGuard(isAndroid: true);
    final saved = await guard.protect('secret');
    expect(saved, 'keystore:locked(secret)');
    expect(await guard.reveal(saved), 'secret');
    expect(asked, [('wrap', 'secret'), ('unwrap', 'locked(secret)')]);
    // Locked on another phone: it can't be opened here.
    expect(await guard.reveal('keystore:of another'), isNull);
  });

  test('what was saved before still works', () async {
    const guard = DeviceKeyGuard(isAndroid: true);
    expect(await guard.reveal('secret'), 'secret');
    expect(asked, isEmpty);
  });

  test('elsewhere it stays as it is', () async {
    const guard = DeviceKeyGuard(isAndroid: false);
    expect(await guard.protect('secret'), 'secret');
    expect(await guard.reveal('secret'), 'secret');
    expect(asked, isEmpty);
  });
}
