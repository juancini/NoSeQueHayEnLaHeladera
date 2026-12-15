import 'package:flutter_test/flutter_test.dart';
import 'package:no_se_que_hay_en_la_heladera/features/groceries/domain/entities/product.dart';

Product product({
  int? bought,
  int? emptied,
  int lastsDays = 5,
}) =>
    Product(
      id: 'product-id',
      name: 'Leche',
      lastsDays: lastsDays,
      lastBoughtAt: bought,
      lastEmptiedAt: emptied,
      updatedAt: 0,
      sequence: 0,
      lastWriterMemberId: '',
    );

void main() {
  group('Product.needsBuying', () {
    test('marks a product never bought as missing', () {
      expect(product().needsBuying, isTrue);
    });

    // Recent, so that nothing is missing only for being old.
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final hour = const Duration(hours: 1).inMilliseconds;

    test('a product bought recently is available', () {
      expect(product(bought: now - hour).needsBuying, isFalse);
    });

    test('marks a product emptied after purchase as missing', () {
      expect(
        product(bought: now - 2 * hour, emptied: now - hour).needsBuying,
        isTrue,
      );
    });

    test('a purchase after emptying makes it available again', () {
      expect(
        product(bought: now - hour, emptied: now - 2 * hour).needsBuying,
        isFalse,
      );
    });

    test('marks an expired product as missing', () {
      final day = 24 * hour;
      expect(product(bought: now - 6 * day).needsBuying, isTrue);
      expect(product(bought: now - 4 * day).needsBuying, isFalse);
    });

    test('something bought once never runs out by itself', () {
      const gift = Product(
        id: 'gift',
        name: 'Bufanda',
        lastsDays: 5,
        lastBoughtAt: 100,
        updatedAt: 0,
        sequence: 0,
        lastWriterMemberId: '',
        restocks: false,
      );
      expect(gift.needsBuying, isFalse);
    });
  });
}
