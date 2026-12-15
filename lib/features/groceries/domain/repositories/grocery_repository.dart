import 'dart:typed_data';

import '../entities/product.dart';

abstract interface class GroceryRepository {
  Stream<List<Product>> watchProducts(String listId);

  /// Products of every list shared with the household.
  Stream<List<Product>> watchHouseholdProducts();
  Future<Product> addProduct(
    String listId,
    String name,
    int lastsDays, {
    Uint8List? stickerSvg,
  });
  Future<void> updateProduct(String id, {String? name, int? lastsDays});
  Future<void> updateSticker(String id, Uint8List stickerSvg);
  Future<void> markBought(String id);
  Future<void> markEmpty(String id);
  Future<void> deleteProduct(String id);
}
