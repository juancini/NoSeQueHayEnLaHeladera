import 'dart:async';
import 'dart:math';

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../groceries/data/drawing_image_storage.dart';
import '../../vault/data/vault_store.dart';
import '../domain/entities/shopping_list.dart';
import '../domain/repositories/list_repository.dart';
import 'move_products.dart';

class SqliteListRepository implements ListRepository {
  SqliteListRepository(this._appDatabase, {DrawingImageStorage? imageStorage})
      : _imageStorage = imageStorage ?? DrawingImageStorage();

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
  Future<ShoppingList> shareList(String id) async {
    final memberId = await _memberId();
    late final ShoppingList shared;
    await _appDatabase.database.transaction((transaction) async {
      final householdId = await _householdId(transaction);
      final rows = await transaction.query(
        'list',
        where: 'id = ? AND household_id IS NULL AND deleted_at IS NULL',
        whereArgs: [id],
      );
      if (rows.isEmpty) throw StateError('No existe la lista solicitada');
      // It is another list from now on. With the same id, a phone of the same
      // person that still has the private one would refuse the shared one.
      final row = {
        ...rows.first,
        'id': _uuid.v4(),
        'household_id': householdId,
        'updated_at': _now(),
        'last_writer_member_id': memberId,
        'seq': await _appDatabase.nextSequence(transaction),
      };
      await transaction.insert('list', row);
      await moveProducts(
        transaction,
        from: id,
        to: row['id']! as String,
        nextSequence: () => _appDatabase.nextSequence(transaction),
      );
      await _forgetPrivateList(transaction, id, memberId);
      shared = ShoppingList.fromMap(row);
    });
    _appDatabase.notifyChanged();
    return shared;
  }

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
    final memberId = await _memberId();
    late final Set<String> images;
    await _appDatabase.database.transaction((transaction) async {
      images = await VaultStore.deleteProductsOf(transaction, id);
      await _forgetPrivateList(transaction, id, memberId);
    });
    _appDatabase.notifyChanged();
    for (final image in images) {
      if (!await _appDatabase.isDrawingUsed(image)) {
        await _imageStorage.delete(image);
      }
    }
  }

  @override
  Future<String?> openListId() => _appDatabase.readLocalState(_openListKey);

  @override
  Future<void> saveOpenListId(String id) =>
      _appDatabase.writeLocalState(_openListKey, id);

  /// Nothing of it stays. But if the private lists are saved in the account, that
  /// it was deleted has to be told, or another phone would bring it back.
  Future<void> _forgetPrivateList(
    Transaction transaction,
    String id,
    String memberId,
  ) async {
    final isSaved = (await transaction.query(
      'local_state',
      where: 'key = ?',
      whereArgs: [VaultStore.keyName],
    ))
        .isNotEmpty;
    if (!isSaved) {
      await transaction.delete('list', where: 'id = ?', whereArgs: [id]);
      return;
    }
    final list = (await transaction.query(
      'list',
      columns: ['updated_at'],
      where: 'id = ?',
      whereArgs: [id],
    ))
        .single;
    await transaction.update(
      'list',
      {
        'name': '',
        // What is being deleted may come from a phone whose clock is ahead.
        'updated_at': max(_now(), (list['updated_at']! as int) + 1),
        'deleted_at': _now(),
        'last_writer_member_id': memberId,
        'seq': await _appDatabase.nextSequence(transaction),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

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
