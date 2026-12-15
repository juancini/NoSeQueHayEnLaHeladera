import 'dart:async';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../groceries/data/drawing_image_storage.dart';
import '../domain/entities/shopping_list.dart';
import '../domain/repositories/list_repository.dart';

class SqliteListRepository implements ListRepository {
  SqliteListRepository(
    this._appDatabase, {
    DrawingImageStorage? imageStorage,
  }) : _imageStorage = imageStorage ?? DrawingImageStorage();

  final AppDatabase _appDatabase;
  final DrawingImageStorage _imageStorage;
  static const _uuid = Uuid();
  static const _openListKey = 'open_list_id';

  @override
  Stream<List<ShoppingList>> watchLists() {
    late StreamController<List<ShoppingList>> controller;
    StreamSubscription<void>? subscription;

    Future<void> refresh() async {
      try {
        final lists = await _loadLists();
        if (!controller.isClosed) controller.add(lists);
      } catch (error, stackTrace) {
        if (!controller.isClosed) controller.addError(error, stackTrace);
      }
    }

    controller = StreamController<List<ShoppingList>>(
      onListen: () {
        unawaited(refresh());
        subscription = _appDatabase.changes.listen((_) => unawaited(refresh()));
      },
      onCancel: () => subscription?.cancel(),
    );
    return controller.stream;
  }

  Future<List<ShoppingList>> _loadLists() async {
    final rows = await _appDatabase.database.query(
      'list',
      where: 'deleted_at IS NULL',
      orderBy: 'created_at ASC, id ASC',
    );
    return rows.map(ShoppingList.fromMap).toList();
  }

  @override
  Future<ShoppingList> createList(
    String name, {
    required ListColor color,
    required bool shared,
    required bool restocks,
  }) async {
    final memberId = await _memberId();
    final now = _now();
    late final ShoppingList list;
    await _appDatabase.database.transaction((transaction) async {
      final row = <String, Object?>{
        'id': _uuid.v4(),
        'household_id': shared ? await _householdId(transaction) : null,
        'name': _validName(name),
        'color': color.name,
        'restocks': restocks ? 1 : 0,
        'created_at': now,
        'updated_at': now,
        'deleted_at': null,
        'seq': await _appDatabase.nextSequence(transaction),
        'last_writer_member_id': memberId,
      };
      await transaction.insert('list', row);
      list = ShoppingList.fromMap(row);
    });
    _appDatabase.notifyChanged();
    return list;
  }

  @override
  Future<void> renameList(String id, String name) async {
    final validName = _validName(name);
    await _update(id, (_) async => {'name': validName});
  }

  @override
  Future<void> changeColor(String id, ListColor color) =>
      _update(id, (_) async => {'color': color.name});

  @override
  Future<void> shareList(String id) => _update(id, (transaction) async {
        final householdId = await _householdId(transaction);
        // The other phones already know everything up to some sequence, so the
        // products need new ones to be sent.
        final products = await transaction.query(
          'product',
          columns: ['id'],
          where: 'list_id = ?',
          whereArgs: [id],
        );
        for (final product in products) {
          await transaction.update(
            'product',
            {'seq': await _appDatabase.nextSequence(transaction)},
            where: 'id = ?',
            whereArgs: [product['id']],
          );
        }
        return {'household_id': householdId};
      });

  @override
  Future<void> deleteList(String id) async {
    final rows = await _appDatabase.database.query(
      'list',
      where: 'id = ? AND deleted_at IS NULL',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) throw StateError('No existe la lista solicitada');
    if (rows.first['household_id'] != null) {
      // The other phones have to hear about it, so the row stays.
      await _update(id, (_) async => {'deleted_at': _now()});
      return;
    }
    final images = <String>{};
    await _appDatabase.database.transaction((transaction) async {
      final products = await transaction.query(
        'product',
        columns: ['id', 'image_src'],
        where: 'list_id = ?',
        whereArgs: [id],
      );
      for (final product in products) {
        final image = product['image_src'] as String?;
        if (image != null) images.add(image);
        await transaction.delete(
          'sticker_placement',
          where: 'product_id = ?',
          whereArgs: [product['id']],
        );
      }
      await transaction
          .delete('product', where: 'list_id = ?', whereArgs: [id]);
      await transaction.delete('list', where: 'id = ?', whereArgs: [id]);
    });
    _appDatabase.notifyChanged();
    for (final image in images) {
      final users = await _appDatabase.database.query(
        'product',
        columns: ['id'],
        where: 'image_src = ? AND deleted_at IS NULL',
        whereArgs: [image],
        limit: 1,
      );
      if (users.isEmpty) await _imageStorage.delete(image);
    }
  }

  @override
  Future<String?> openListId() => _appDatabase.readLocalState(_openListKey);

  @override
  Future<void> saveOpenListId(String id) =>
      _appDatabase.writeLocalState(_openListKey, id);

  Future<void> _update(
    String id,
    Future<Map<String, Object?>> Function(Transaction transaction) change,
  ) async {
    final memberId = await _memberId();
    await _appDatabase.database.transaction((transaction) async {
      final count = await transaction.update(
        'list',
        {
          ...await change(transaction),
          'updated_at': _now(),
          'last_writer_member_id': memberId,
          'seq': await _appDatabase.nextSequence(transaction),
        },
        where: 'id = ? AND deleted_at IS NULL',
        whereArgs: [id],
      );
      if (count == 0) throw StateError('No existe la lista solicitada');
    });
    _appDatabase.notifyChanged();
  }

  Future<String> _householdId(Transaction transaction) async {
    final rows = await transaction.query('household', limit: 1);
    if (rows.isEmpty) {
      throw StateError('Para compartir una lista primero necesitás un hogar');
    }
    return rows.first['id']! as String;
  }

  Future<String> _memberId() async =>
      await _appDatabase.readLocalState('member_id') ?? '';

  String _validName(String name) {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError('El nombre no puede estar vacío');
    return trimmed;
  }

  int _now() => DateTime.now().toUtc().millisecondsSinceEpoch;
}
