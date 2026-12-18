import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

/// Moves the products of a list to another one, with their place on the board.
///
/// They get new ids: whoever knew them as part of the first list must not take
/// them for the same ones. The deleted ones stay behind.
Future<void> moveProducts(
  Transaction transaction, {
  required String from,
  required String to,
  required Future<int> Function() nextSequence,
}) async {
  const uuid = Uuid();
  final products = await transaction.query(
    'product',
    columns: ['id'],
    where: 'list_id = ? AND deleted_at IS NULL',
    whereArgs: [from],
  );
  for (final product in products) {
    final id = uuid.v4();
    await transaction.update(
      'product',
      {'id': id, 'list_id': to, 'seq': await nextSequence()},
      where: 'id = ?',
      whereArgs: [product['id']],
    );
    await transaction.update(
      'sticker_placement',
      {'product_id': id},
      where: 'product_id = ?',
      whereArgs: [product['id']],
    );
  }
  await transaction.delete('product', where: 'list_id = ?', whereArgs: [from]);
}
