import 'package:flutter/material.dart';

import '../theme/cafe_theme.dart';

/// A card about one topic.
class CafePanel extends StatelessWidget {
  const CafePanel({
    required this.icon,
    required this.title,
    required this.children,
    super.key,
  });

  final IconData icon;
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.only(bottom: 4),
        decoration: BoxDecoration(
          color: CafeColors.creamEdge,
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: CafeColors.coffee, width: 2.5),
        ),
        child: Material(
          color: CafeColors.paper,
          borderRadius: BorderRadius.circular(19.5),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: CafeColors.caramel,
                        shape: BoxShape.circle,
                        border: Border.all(color: CafeColors.coffee, width: 2),
                      ),
                      child: Icon(icon, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        title,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                ...children,
              ],
            ),
          ),
        ),
      );
}
