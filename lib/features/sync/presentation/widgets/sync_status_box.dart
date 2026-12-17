import 'package:flutter/material.dart';

import '../../../../core/theme/cafe_theme.dart';

/// What a sync is doing now, and when it last worked.
class SyncStatusBox extends StatelessWidget {
  const SyncStatusBox({
    required this.icon,
    required this.text,
    required this.color,
    this.lastSyncedAt,
    super.key,
  });

  final IconData icon;
  final String text;
  final Color color;
  final DateTime? lastSyncedAt;

  @override
  Widget build(BuildContext context) {
    final lastSyncedAt = this.lastSyncedAt;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: CafeColors.cream,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: CafeColors.creamEdge, width: 2),
      ),
      child: Row(
        children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(text, style: TextStyle(color: color)),
                if (lastSyncedAt != null) ...[
                  const SizedBox(height: 2),
                  Text(
                    'Última sincronización exitosa: '
                    '${MaterialLocalizations.of(context).formatTimeOfDay(
                      TimeOfDay.fromDateTime(lastSyncedAt),
                    )}.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
