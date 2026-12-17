import 'dart:typed_data';

import '../entities/household.dart';
import '../entities/member.dart';

abstract interface class HouseholdRepository {
  Future<Household> createHousehold(String name, String myName);
  Future<Household?> current();
  Future<String> inviteQrPayload();
  Future<void> joinFromQr(String payload, String myName);

  /// The people of the household, starting with the one of this phone.
  Stream<List<Member>> watchMembers();

  /// Changes the drawing of the person of this phone.
  Future<void> updateMyDrawing(Uint8List stickerSvg);

  /// Takes someone who is no longer in the household off the list, for everyone.
  /// It doesn't disconnect their phone: if it is still in, they come back.
  Future<void> removeMember(String id);
}
