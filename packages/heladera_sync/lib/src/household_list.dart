import 'package:uuid/uuid.dart';

/// The list every household starts with.
///
/// Each phone creates it on its own, so it has to come out the same on all of
/// them. It counts as never edited, and any real change to it wins.
Map<String, Object?> firstListOf(String householdId, {required int sequence}) =>
    {
      'id': firstListIdOf(householdId),
      'household_id': householdId,
      'name': 'Súper',
      'color': 'pink',
      'restocks': 1,
      'created_at': 0,
      'updated_at': 0,
      'deleted_at': null,
      'seq': sequence,
      'last_writer_member_id': '',
    };

String firstListIdOf(String householdId) => const Uuid().v5(
      // The standard namespace for names that are URLs.
      '6ba7b811-9dad-11d1-80b4-00c04fd430c8',
      'nsqhelh://household/$householdId/list/first',
    );
