import 'package:flutter/material.dart';

import '../theme/cafe_theme.dart';

/// The name of the app on a sign, with the household's name on a tag.
class CafeSign extends StatelessWidget {
  const CafeSign({required this.title, this.tag, super.key});

  final String title;
  final String? tag;

  static const _tagOverlap = 13.0;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final tag = this.tag;
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        Container(
          height: 62,
          margin: const EdgeInsets.only(bottom: _tagOverlap),
          padding: const EdgeInsets.only(bottom: 5),
          decoration: BoxDecoration(
            color: CafeColors.creamEdge,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: CafeColors.coffee, width: 2.5),
          ),
          child: Container(
            alignment: Alignment.center,
            padding: EdgeInsets.fromLTRB(14, 4, 14, tag == null ? 4 : 12),
            decoration: BoxDecoration(
              color: CafeColors.paper,
              borderRadius: BorderRadius.circular(19.5),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                title,
                style: textTheme.titleLarge?.copyWith(
                  color: CafeColors.coffee,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ),
        if (tag != null)
          Transform.rotate(
            angle: -0.025,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 240),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
              decoration: BoxDecoration(
                color: CafeColors.caramel,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: CafeColors.coffee, width: 2),
              ),
              child: Text(
                tag,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: textTheme.labelLarge?.copyWith(
                  color: CafeColors.coffee,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
