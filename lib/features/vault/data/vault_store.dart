import 'dart:convert';

import 'package:heladera_sync/heladera_sync.dart';
import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../groceries/data/drawing_image_storage.dart';

/// The private lists of this phone, as they go to the vault.
class VaultContent {
  VaultContent(this.lists, this.products);

  /// Throws [FormatException] for one made by a newer version.
  factory VaultContent.fromJson(String json) {
    final data = jsonDecode(json) as Map<String, Object?>;
    if (data['v'] != _version) {
      throw const FormatException('Made by a newer version');
    }
    List<Map<String, Object?>> rows(String name) =>
        (data[name]! as List).cast<Map<String, Object?>>();
    return VaultContent(rows('lists'), rows('products'));
  }

  static const _version = 1;

  /// The deleted ones too, or another phone would bring them back.
  final List<Map<String, Object?>> lists;
  final List<Map<String, Object?>> products;

  /// Always the same for the same content.
  String toJson() =>
      jsonEncode({'v': _version, 'lists': lists, 'products': products});

  Set<String> get drawings => {
        for (final product in products)
          if (product['image_src'] case final String source) source,
      };

  /// Without the drawings that aren't among [available]. Merging one of these
  /// never erases a drawing.
  VaultContent withDrawings(Set<String> available) => VaultContent(lists, [
        for (final product in products)
          available.contains(product['image_src'])
              ? product
              : {...product, 'image_src': null, 'image_updated_at': null},
      ]);
}

/// Reads the private lists and merges the ones of the vault into them, with the
/// same rules as between phones.
class VaultStore {
  VaultStore(this._database, this._drawings);

  final AppDatabase _database;
  final DrawingImageStorage _drawings;

  /// In `local_state`. While it is there, the private lists of this phone are
  /// saved in the account.
  static const keyName = 'vault_key';

  static const _listFields = [
    'id',
    'name',
    'color',
    'restocks',
    'created_at',
    'updated_at',
    'deleted_at',
    'last_writer_member_id',
  ];
  static const _productFields = [
    'id',
    'list_id',
    'name',
    'lasts_days',
    'last_bought_at',
    'last_emptied_at',
    'updated_at',
    'deleted_at',
    'last_writer_member_id',
    'image_src',
    'image_updated_at',
  ];

  static const _inPrivateList =
      'list_id IN (SELECT id FROM list WHERE household_id IS NULL '
      'AND deleted_at IS NULL)';

  Future<VaultContent> read() async {
    final content = await _database.database.transaction(
      (transaction) async => VaultContent(
        [
          for (final row in await transaction.query(
            'list',
            where: 'household_id IS NULL',
            orderBy: 'id',
          ))
            {for (final field in _listFields) field: row[field]},
        ],
        [
          for (final row in await transaction.query(
            'product',
            where: _inPrivateList,
            orderBy: 'id',
          ))
            {
              for (final field in _productFields) field: row[field],
              // Nobody will see it again.
              if (row['deleted_at'] != null) ...const {
                'image_src': null,
                'image_updated_at': null,
              },
            },
        ],
      ),
    );
    final here = await _drawings.availableHashes(content.drawings);
    return content.withDrawings({
      for (final source in content.drawings)
        if (here.contains(_drawings.hashFromSource(source))) source,
    });
  }

  Future<int> countLists() async => (await _database.database.query(
        'list',
        columns: ['id'],
        where: 'household_id IS NULL AND deleted_at IS NULL',
      ))
          .length;

  Future<void> merge(VaultContent incoming) async {
    final replaced = <String>{};
    var changed = false;
    await _database.database.transaction((transaction) async {
      for (final list in incoming.lists) {
        changed |= await _mergeList(transaction, list, replaced);
      }
      for (final product in incoming.products) {
        changed |= await _mergeProduct(transaction, product, replaced);
      }
    });
    if (!changed) return;
    _database.notifyChanged(local: false);
    for (final image in replaced) {
      if (!await _database.isDrawingUsed(image)) await _drawings.delete(image);
    }
  }

  Future<bool> _mergeList(
    Transaction transaction,
    Map<String, Object?> incoming,
    Set<String> replaced,
  ) async {
    final id = incoming['id']! as String;
    final rows = await transaction.query(
      'list',
      where: 'id = ?',
      whereArgs: [id],
    );
    final existing = rows.isEmpty ? null : rows.first;
    if (existing != null &&
        (existing['household_id'] != null ||
            !SyncMergeEngine.isNewer(incoming, than: existing))) {
      return false;
    }
    if (incoming['deleted_at'] != null) {
      replaced.addAll(await deleteProductsOf(transaction, id));
    }
    await transaction.insert(
        'list',
        {
          for (final field in _listFields) field: incoming[field],
          'household_id': null,
          'seq': await _database.nextSequence(transaction),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
    return true;
  }

  Future<bool> _mergeProduct(
    Transaction transaction,
    Map<String, Object?> incoming,
    Set<String> replaced,
  ) async {
    final lists = await transaction.query(
      'list',
      columns: ['id'],
      where: 'id = ? AND household_id IS NULL AND deleted_at IS NULL',
      whereArgs: [incoming['list_id']],
    );
    // Here the list was deleted, and that is newer.
    if (lists.isEmpty) return false;
    final rows = await transaction.query(
      'product',
      where: 'id = ?',
      whereArgs: [incoming['id']],
    );
    final existing = rows.isEmpty ? null : rows.first;
    if (existing != null && existing['list_id'] != incoming['list_id']) {
      return false;
    }
    final merged = existing == null
        ? incoming
        : SyncMergeEngine.mergeProduct(local: existing, incoming: incoming);
    if (existing != null &&
        _productFields.every((field) => existing[field] == merged[field])) {
      return false;
    }
    if (existing?['image_src'] case final String image) replaced.add(image);
    await transaction.insert(
        'product',
        {
          for (final field in _productFields) field: merged[field],
          'seq': await _database.nextSequence(transaction),
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
    return true;
  }

  /// Returns the drawings they had.
  static Future<Set<String>> deleteProductsOf(
    Transaction transaction,
    String listId,
  ) async {
    final products = await transaction.query(
      'product',
      columns: ['id', 'image_src'],
      where: 'list_id = ?',
      whereArgs: [listId],
    );
    for (final product in products) {
      await transaction.delete(
        'sticker_placement',
        where: 'product_id = ?',
        whereArgs: [product['id']],
      );
    }
    await transaction.delete(
      'product',
      where: 'list_id = ?',
      whereArgs: [listId],
    );
    return {
      for (final product in products)
        if (product['image_src'] case final String image) image,
    };
  }
}
