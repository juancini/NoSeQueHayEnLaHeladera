import 'dart:ui';

import 'package:sqflite/sqflite.dart';

import '../../../../core/database/app_database.dart';
import '../../domain/entities/sticker_placement.dart';
import '../../domain/repositories/sticker_placement_repository.dart';

class SqliteStickerPlacementRepository implements StickerPlacementRepository {
  SqliteStickerPlacementRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  @override
  Future<Map<String, StickerPlacement>> load() async {
    final rows = await _appDatabase.database.query('sticker_placement');
    return {
      for (final row in rows)
        row['product_id']! as String: StickerPlacement(
          position: Offset(_number(row['x']), _number(row['y'])),
          scale: _number(row['scale']),
          rotation: _number(row['rotation']),
        ),
    };
  }

  /// Doesn't notify database changes: placements never leave this phone, so
  /// moving a sticker must not start a sync.
  @override
  Future<void> save(Map<String, StickerPlacement> placements) =>
      _appDatabase.database.transaction((transaction) async {
        for (final MapEntry(key: id, value: placement) in placements.entries) {
          await transaction.insert(
            'sticker_placement',
            {
              'product_id': id,
              'x': placement.position.dx,
              'y': placement.position.dy,
              'scale': placement.scale,
              'rotation': placement.rotation,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });

  double _number(Object? value) => (value! as num).toDouble();
}
