import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:uuid/uuid.dart';

import '../../../../core/database/app_database.dart';
import '../drawing_image_storage.dart';
import '../../domain/entities/product.dart';
import '../../domain/repositories/grocery_repository.dart';

class SqliteGroceryRepository implements GroceryRepository {
  SqliteGroceryRepository(
    this._appDatabase, {
    DrawingImageStorage? imageStorage,
  }) : _imageStorage = imageStorage ?? DrawingImageStorage();

  final AppDatabase _appDatabase;
  final DrawingImageStorage _imageStorage;
  static const _uuid = Uuid();

  @override
  Stream<List<Product>> watchProducts(String listId) =>
      _watch('list.id = ?', [listId]);

  @override
  Stream<List<Product>> watchHouseholdProducts() =>
      _watch('list.household_id IS NOT NULL', const []);

  Stream<List<Product>> _watch(String where, List<Object?> whereArgs) {
    late StreamController<List<Product>> controller;
    StreamSubscription<void>? changesSubscription;
    Timer? refreshTimer;

    Future<void> refresh() async {
      try {
        controller.add(await _loadProducts(where, whereArgs));
      } catch (error, stackTrace) {
        controller.addError(error, stackTrace);
      }
    }

    controller = StreamController<List<Product>>(
      onListen: () {
        refresh();
        changesSubscription = _appDatabase.changes.listen((_) => refresh());
        refreshTimer =
            Timer.periodic(const Duration(minutes: 1), (_) => refresh());
      },
      onCancel: () async {
        refreshTimer?.cancel();
        await changesSubscription?.cancel();
      },
    );
    return controller.stream;
  }

  Future<List<Product>> _loadProducts(
    String where,
    List<Object?> whereArgs,
  ) async {
    final rows = await _appDatabase.database.rawQuery(
      'SELECT product.*, list.restocks AS restocks FROM product '
      'JOIN list ON list.id = product.list_id '
      'WHERE product.deleted_at IS NULL AND list.deleted_at IS NULL AND $where '
      'ORDER BY product.name COLLATE NOCASE ASC, product.id ASC',
      whereArgs,
    );
    return rows.map(Product.fromMap).toList();
  }

  @override
  Future<Product> addProduct(
    String listId,
    String name,
    int lastsDays, {
    Uint8List? stickerSvg,
  }) async {
    final normalizedName = name.trim();
    if (normalizedName.isEmpty) {
      throw ArgumentError('El nombre no puede estar vacío');
    }
    if (lastsDays < 1) {
      throw ArgumentError.value(
        lastsDays,
        'lastsDays',
        'La duración de un producto debe ser al menos un (1) día.',
      );
    }
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    final memberId = await _appDatabase.readLocalState('member_id') ?? '';
    final imageSrc =
        stickerSvg == null ? null : await _imageStorage.save(stickerSvg);
    late Product product;
    await _appDatabase.database.transaction((transaction) async {
      final lists = await transaction.query(
        'list',
        columns: ['restocks'],
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [listId],
        limit: 1,
      );
      if (lists.isEmpty) throw StateError('No existe la lista solicitada');
      final sequence = await _appDatabase.nextSequence(transaction);
      final row = <String, Object?>{
        'id': _uuid.v4(),
        'list_id': listId,
        'name': normalizedName,
        'lasts_days': lastsDays,
        'last_bought_at': null,
        'last_emptied_at': null,
        'updated_at': now,
        'deleted_at': null,
        'seq': sequence,
        'last_writer_member_id': memberId,
        'image_src': imageSrc,
        'image_updated_at': imageSrc == null ? null : now,
      };
      await transaction.insert('product', row);
      product = Product.fromMap({...row, ...lists.first});
    });
    _appDatabase.notifyChanged();
    return product;
  }

  @override
  Future<void> updateProduct(
    String id, {
    String? name,
    int? lastsDays,
  }) async {
    if (name != null && name.trim().isEmpty) {
      throw ArgumentError('El nombre no puede estar vacío');
    }
    if (lastsDays != null && lastsDays < 1) {
      throw ArgumentError.value(lastsDays, 'lastsDays');
    }
    final changes = <String, Object?>{};
    if (name != null) changes['name'] = name.trim();
    if (lastsDays != null) changes['lasts_days'] = lastsDays;
    if (changes.isEmpty) return;
    await _writeProduct(id, changes, updateMetadata: true);
  }

  @override
  Future<void> updateSticker(String id, Uint8List stickerSvg) async {
    final current = await _activeImage(id);
    final imageSrc = await _imageStorage.save(stickerSvg);
    if (imageSrc == current.source) return;
    final now = DateTime.now().toUtc().millisecondsSinceEpoch;
    await _writeProduct(id, {
      'image_src': imageSrc,
      // The sticker being replaced may come from a phone whose clock is ahead.
      'image_updated_at': max(now, (current.updatedAt ?? 0) + 1),
    });
    await _deleteImageIfUnused(current.source);
  }

  @override
  Future<void> markBought(String id) async {
    await _writeProduct(id, {
      'last_bought_at': DateTime.now().toUtc().millisecondsSinceEpoch,
    });
  }

  @override
  Future<void> markEmpty(String id) async {
    await _writeProduct(id, {
      'last_emptied_at': DateTime.now().toUtc().millisecondsSinceEpoch,
    });
  }

  @override
  Future<void> deleteProduct(String id) async {
    final image = await _activeImage(id);
    await _writeProduct(
      id,
      {'deleted_at': DateTime.now().toUtc().millisecondsSinceEpoch},
      updateMetadata: true,
    );
    await _deleteImageIfUnused(image.source);
  }

  Future<({String? source, int? updatedAt})> _activeImage(String id) async {
    final rows = await _appDatabase.database.query(
      'product',
      columns: ['image_src', 'image_updated_at'],
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('No existe el producto solicitado');
    return (
      source: rows.first['image_src'] as String?,
      updatedAt: rows.first['image_updated_at'] as int?,
    );
  }

  Future<void> _deleteImageIfUnused(String? imageSrc) async {
    if (imageSrc == null) return;
    final references = await _appDatabase.database.query(
      'product',
      columns: ['id'],
      where: 'image_src = ? AND deleted_at IS NULL',
      whereArgs: [imageSrc],
      limit: 1,
    );
    if (references.isEmpty) await _imageStorage.delete(imageSrc);
  }

  Future<void> _writeProduct(
    String id,
    Map<String, Object?> values, {
    bool updateMetadata = false,
  }) async {
    final memberId = await _appDatabase.readLocalState('member_id') ?? '';
    await _appDatabase.database.transaction((transaction) async {
      final sequence = await _appDatabase.nextSequence(transaction);
      final fields = <String, Object?>{
        ...values,
        'seq': sequence,
      };
      if (updateMetadata) {
        fields['updated_at'] = DateTime.now().toUtc().millisecondsSinceEpoch;
        fields['last_writer_member_id'] = memberId;
      }
      final count = await transaction.update(
        'product',
        fields,
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [id],
      );
      if (count == 0) throw StateError('No existe el producto solicitado');
    });
    _appDatabase.notifyChanged();
  }
}
