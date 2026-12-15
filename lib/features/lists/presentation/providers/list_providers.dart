import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/app_database.dart';
import '../../../groceries/presentation/providers/grocery_providers.dart';
import '../../data/sqlite_list_repository.dart';
import '../../domain/entities/shopping_list.dart';
import '../../domain/repositories/list_repository.dart';

final listRepositoryProvider = Provider<ListRepository>(
  (ref) => SqliteListRepository(
    ref.watch(appDatabaseProvider),
    imageStorage: ref.watch(drawingImageStorageProvider),
  ),
);

final listsProvider = StreamProvider<List<ShoppingList>>(
  (ref) => ref.watch(listRepositoryProvider).watchLists(),
);

/// The list that was open when the app was last used.
final lastOpenListIdProvider = FutureProvider<String?>(
  (ref) => ref.watch(listRepositoryProvider).openListId(),
);
