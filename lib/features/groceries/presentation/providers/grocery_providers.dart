import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/app_database.dart';
import '../../data/drawing_image_storage.dart';
import '../../data/repositories/sqlite_grocery_repository.dart';
import '../../data/repositories/sqlite_sticker_placement_repository.dart';
import '../../domain/entities/product.dart';
import '../../domain/entities/sticker_placement.dart';
import '../../domain/repositories/grocery_repository.dart';
import '../../domain/repositories/sticker_placement_repository.dart';

final drawingImageStorageProvider = Provider<DrawingImageStorage>(
  (ref) => DrawingImageStorage(),
);

final groceryRepositoryProvider = Provider<GroceryRepository>(
  (ref) => SqliteGroceryRepository(
    ref.watch(appDatabaseProvider),
    imageStorage: ref.watch(drawingImageStorageProvider),
  ),
);

final stickerPlacementRepositoryProvider = Provider<StickerPlacementRepository>(
  (ref) => SqliteStickerPlacementRepository(ref.watch(appDatabaseProvider)),
);

/// The arrangement saved when the app started. The board keeps its own copy
/// while the user moves stickers.
final savedStickerPlacementsProvider =
    FutureProvider.autoDispose<Map<String, StickerPlacement>>(
  (ref) => ref.watch(stickerPlacementRepositoryProvider).load(),
);

/// The products of each list, by its id.
final productsProvider =
    StreamProvider.autoDispose.family<List<Product>, String>(
  (ref, listId) => ref.watch(groceryRepositoryProvider).watchProducts(listId),
);
