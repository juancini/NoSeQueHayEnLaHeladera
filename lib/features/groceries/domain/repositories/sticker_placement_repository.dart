import '../entities/sticker_placement.dart';

/// How this phone arranges its stickers. It is not shared with the household.
abstract interface class StickerPlacementRepository {
  /// Placements by product id.
  Future<Map<String, StickerPlacement>> load();
  Future<void> save(Map<String, StickerPlacement> placements);
}
