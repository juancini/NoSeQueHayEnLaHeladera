import 'dart:typed_data';

import '../entities/product.dart';

abstract interface class GroceryRepository {
  Stream<List<Product>> watchProducts();
  Stream<List<Product>> watchShoppingList();
  Future<Product> addProduct(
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
