import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../household/domain/entities/member.dart';
import '../../../household/presentation/providers/household_providers.dart';
import '../../../household/presentation/widgets/member_avatar.dart';

/// The person of this phone, or null when it isn't in any household.
Member? watchMe(WidgetRef ref) => ref.watch(membersProvider).when(
      data: (members) => members.where((member) => member.isMe).firstOrNull,
      loading: () => null,
      error: (_, __) => null,
    );

/// The drawing of the person of this phone, or just a person without a household.
class MyAvatar extends ConsumerWidget {
  const MyAvatar({required this.size, super.key});

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = watchMe(ref);
    if (me != null) return MemberAvatar(member: me, size: size);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: CafeColors.caramel,
        shape: BoxShape.circle,
        border: Border.all(color: CafeColors.coffee, width: 2.5),
      ),
      child: Icon(Icons.person, size: size * 0.6),
    );
  }
}
