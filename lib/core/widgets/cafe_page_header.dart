import 'package:flutter/material.dart';

import 'cafe_button.dart';
import 'cafe_sign.dart';

/// The sign of a page, with a button to go back when there is somewhere to go.
class CafePageHeader extends StatelessWidget {
  const CafePageHeader({required this.title, this.tag, super.key});

  final String title;
  final String? tag;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (Navigator.of(context).canPop()) ...[
              SizedBox(
                width: 56,
                child: CafeButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  height: 62,
                  fontSize: 18,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(child: CafeSign(title: title, tag: tag)),
          ],
        ),
      );
}
