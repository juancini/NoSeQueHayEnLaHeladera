import 'dart:convert';
import 'dart:math';

import 'package:heladera_sync/heladera_sync.dart';
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../../core/database/app_database.dart';
import '../../domain/entities/household.dart';
import '../../domain/entities/household_invite.dart';
import '../../domain/entities/member.dart';
import '../../domain/repositories/household_repository.dart';

class SqliteHouseholdRepository implements HouseholdRepository {
  SqliteHouseholdRepository(this._appDatabase);

  final AppDatabase _appDatabase;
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
  Stream<List<Member>> watchMembers() async* {
    yield await _loadMembers();
    await for (final _ in _appDatabase.changes) {
      yield await _loadMembers();
    }
  }

  Future<List<Member>> _loadMembers() async {
    final rows = await _appDatabase.database.query(
      'member',
      where: 'deleted_at IS NULL',
      orderBy: 'name COLLATE NOCASE ASC',
    );
    return rows.map(Member.fromMap).toList();
  }
}
