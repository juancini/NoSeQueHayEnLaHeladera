import 'package:flutter/material.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../sync/data/account_sync.dart';
import '../../../sync/presentation/server_messages.dart';
import '../plan_messages.dart';

/// The email, the plan and the homes of whoever is signed in.
class AccountInfo extends StatelessWidget {
  const AccountInfo({
    required this.state,
    required this.canBuy,
    required this.isCovered,
    super.key,
  });

  final AccountState state;
  final bool canBuy;

  /// Whether someone else pays for the home of this phone.
  final bool isCovered;

  static const _unknown = 'Se va a ver cuando haya conexión';

  @override
  Widget build(BuildContext context) {
    final homes = state.homes;
    final plan = state.plan;
    final (planIcon, planColor) = switch (plan?.state) {
      null => (Icons.star_border_rounded, CafeColors.coffee),
      ServerPlanState.active => (Icons.star_rounded, CafeColors.leaf),
      _ => (Icons.error_outline, Theme.of(context).colorScheme.error),
    };
    final rows = [
      _InfoRow(
        icon: Icons.mail_outline,
        label: 'Email',
        value: state.email ?? '',
      ),
      if (homes == null)
        const _InfoRow(
          icon: Icons.star_border_rounded,
          label: 'Plan',
          value: _unknown,
        )
      else
        _InfoRow(
          icon: planIcon,
          label: 'Plan',
          value: planSummary(plan),
          color: planColor,
          note: planExplanation(
            plan,
            canBuy: canBuy,
            isCovered: isCovered,
          ),
        ),
      _InfoRow(
        icon: Icons.home_outlined,
        label: 'Hogares a tu nombre',
        value: switch (homes) {
          null => _unknown,
          [] => 'Ninguno',
          _ => '${homes.map((home) => home.name).join(', ')} '
              '(${homes.length} de $maxOwnedHomes)',
        },
      ),
    ];
    return Container(
      decoration: BoxDecoration(
        color: CafeColors.cream,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CafeColors.creamEdge, width: 2),
      ),
      child: Column(
        children: [
          for (final (i, row) in rows.indexed) ...[
            if (i > 0)
              const Divider(
                height: 2,
                thickness: 2,
                color: CafeColors.creamEdge,
              ),
            row,
          ],
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
    this.color = CafeColors.coffee,
    this.note,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color color;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    return MergeSemantics(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.bodySmall),
                  Text(value, style: TextStyle(color: color)),
                  if (note case final note?) ...[
                    const SizedBox(height: 4),
                    Text(note, style: theme.bodySmall),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
