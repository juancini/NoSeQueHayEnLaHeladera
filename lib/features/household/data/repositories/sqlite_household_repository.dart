import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:heladera_sync/heladera_sync.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/database/app_database.dart';
import '../../../groceries/data/drawing_image_storage.dart';
import '../../domain/entities/household.dart';
import '../../domain/entities/household_invite.dart';
import '../../domain/entities/member.dart';
import '../../domain/repositories/household_repository.dart';

class SqliteHouseholdRepository implements HouseholdRepository {
  SqliteHouseholdRepository(
    this._appDatabase, {
    DrawingImageStorage? imageStorage,
  }) : _imageStorage = imageStorage ?? DrawingImageStorage();

  final AppDatabase _appDatabase;
  final DrawingImageStorage _imageStorage;
  static const _uuid = Uuid();

  @override
  Future<Household> createHousehold(String name, String myName) async {
    final householdName = name.trim();
    final memberName = myName.trim();
    if (householdName.isEmpty || memberName.isEmpty) {
      throw ArgumentError('El nombre del hogar y el nombre de la persona son obligatorios');
    }
    final household = Household(id: _uuid.v4(), name: householdName);
    final secret = List<int>.generate(32, (_) => Random.secure().nextInt(256));
    await _enter(household, memberName, base64UrlEncode(secret));
    return household;
  }

  @override
  Future<Household?> current() async {
    final rows = await _appDatabase.database.query('household', limit: 1);
    return rows.isEmpty ? null : Household.fromMap(rows.first);
  }

  @override
  Future<String> inviteQrPayload() async {
    final household = await current();
    final secret = await _appDatabase.readLocalState('household_secret');
    if (household == null || secret == null) {
      throw StateError('Primero tenés que crear un hogar');
    }
    return HouseholdInvite(
      householdId: household.id,
      householdName: household.name,
      secret: secret,
    ).toPayload();
  }

  @override
  Future<void> joinFromQr(String payload, String myName) async {
    final memberName = myName.trim();
    if (memberName.isEmpty) throw ArgumentError('El nombre no puede estar vacío');
    final invite = HouseholdInvite.fromPayload(payload);
    await _enter(
      Household(id: invite.householdId, name: invite.householdName),
      memberName,
      invite.secret,
    );
  }

  /// Makes [household] the current one. Nothing on this phone becomes part of
  /// it except its first list, which starts empty.
  Future<void> _enter(
    Household household,
    String memberName,
    String secret,
  ) async {
    final memberId = _uuid.v4();
    await _appDatabase.database.transaction((transaction) async {
      await _keepListsAsPrivate(transaction);
      // How far each sync got was about lists that are no longer here. Coming
      // back to this household has to start from zero.
      await transaction.delete('peer');
      // The server knows this phone as part of the other household.
      await transaction.delete('local_state', where: "key LIKE 'server_%'");
      await transaction.delete('member');
      await transaction.delete('household');
      await transaction.insert(
        'household',
        {'id': household.id, 'name': household.name},
      );
      await transaction.insert(
        'list',
        firstListOf(
          household.id,
          sequence: await _appDatabase.nextSequence(transaction),
        ),
      );
      await transaction.insert('member', {
        'id': memberId,
        'household_id': household.id,
        'name': memberName,
        'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
        'deleted_at': null,
        'seq': await _appDatabase.nextSequence(transaction),
      });
      for (final entry in {
        'household_secret': secret,
        'member_id': memberId,
      }.entries) {
        await transaction.insert(
          'local_state',
          {'key': entry.key, 'value': entry.value},
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    _appDatabase.notifyChanged();
  }

  /// Leaving a household keeps what its lists had, as private copies.
  ///
  /// They get new ids. With the old ones, coming back to that household would
  /// mix what was added to the copies in the meantime with its lists.
  Future<void> _keepListsAsPrivate(Transaction transaction) async {
    final lists =
        await transaction.query('list', where: 'household_id IS NOT NULL');
    for (final list in lists) {
      final products = await transaction.query(
        'product',
        columns: ['id'],
        where: 'list_id = ? AND deleted_at IS NULL',
        whereArgs: [list['id']],
      );
      if (list['deleted_at'] == null && products.isNotEmpty) {
        final copyId = _uuid.v4();
        await transaction.insert('list', {
          ...list,
          'id': copyId,
          'household_id': null,
          // After the first list of the new household.
          'created_at': max(1, list['created_at']! as int),
        });
        for (final product in products) {
          final productId = _uuid.v4();
          await transaction.update(
            'product',
            {'id': productId, 'list_id': copyId},
            where: 'id = ?',
            whereArgs: [product['id']],
          );
          await transaction.update(
            'sticker_placement',
            {'product_id': productId},
            where: 'product_id = ?',
            whereArgs: [product['id']],
          );
        }
      }
      await transaction.delete(
        'product',
        where: 'list_id = ?',
        whereArgs: [list['id']],
      );
      await transaction
          .delete('list', where: 'id = ?', whereArgs: [list['id']]);
    }
  }

  @override
  Stream<List<Member>> watchMembers() {
    late StreamController<List<Member>> controller;
    StreamSubscription<void>? changes;

    Future<void> refresh() async {
      try {
        final members = await _loadMembers();
        if (!controller.isClosed) controller.add(members);
      } catch (error, stackTrace) {
        if (!controller.isClosed) controller.addError(error, stackTrace);
      }
    }

    controller = StreamController<List<Member>>(
      onListen: () {
        changes = _appDatabase.changes.listen((_) => unawaited(refresh()));
        unawaited(refresh());
      },
      onCancel: () => changes?.cancel(),
    );
    return controller.stream;
  }

  Future<List<Member>> _loadMembers() async {
    final myId = await _appDatabase.readLocalState('member_id');
    final rows = await _appDatabase.database.query(
      'member',
      where: 'deleted_at IS NULL',
      orderBy: 'name COLLATE NOCASE ASC, id ASC',
    );
    final members = [for (final row in rows) Member.fromMap(row, myId: myId)];
    return [
      ...members.where((member) => member.isMe),
      ...members.where((member) => !member.isMe),
    ];
  }

  @override
  Future<void> updateMyDrawing(Uint8List stickerSvg) async {
    final myId = await _appDatabase.readLocalState('member_id');
    final imageSrc = await _imageStorage.save(stickerSvg);
    String? previous;
    await _appDatabase.database.transaction((transaction) async {
      final rows = await transaction
          .query('member', where: 'id = ?', whereArgs: [myId], limit: 1);
      if (rows.isEmpty) throw StateError('Primero tenés que crear un hogar');
      previous = rows.first['image_src'] as String?;
      if (previous == imageSrc) return;
      await transaction.update(
        'member',
        {
          'image_src': imageSrc,
          'image_updated_at': _after(rows.first['image_updated_at'] as int?),
          'seq': await _appDatabase.nextSequence(transaction),
        },
        where: 'id = ?',
        whereArgs: [myId],
      );
    });
    if (previous == imageSrc) return;
    _appDatabase.notifyChanged();
    await _deleteIfUnused(previous);
  }

  @override
  Future<void> removeMember(String id) async {
    if (id == await _appDatabase.readLocalState('member_id')) {
      throw ArgumentError.value(id, 'id', 'No podés quitarte a vos');
    }
    String? drawing;
    await _appDatabase.database.transaction((transaction) async {
      final rows = await transaction
          .query('member', where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('No existe esa persona');
      drawing = rows.first['image_src'] as String?;
      final now = _after(rows.first['updated_at'] as int?);
      await transaction.update(
        'member',
        {
          'deleted_at': now,
          'updated_at': now,
          'seq': await _appDatabase.nextSequence(transaction),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
    });
    _appDatabase.notifyChanged();
    await _deleteIfUnused(drawing);
  }

  Future<void> _deleteIfUnused(String? drawing) async {
    if (drawing != null && !await _appDatabase.isDrawingUsed(drawing)) {
      await _imageStorage.delete(drawing);
    }
  }

  /// Now, or right after [previous] if it comes from a phone that is ahead.
  int _after(int? previous) =>
      max(DateTime.now().toUtc().millisecondsSinceEpoch, (previous ?? 0) + 1);
}
