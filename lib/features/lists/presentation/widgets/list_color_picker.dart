import 'package:flutter/material.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../domain/entities/shopping_list.dart';

extension ListPaper on ListColor {
  Color get paper => switch (this) {
        ListColor.pink => const Color(0xFFFBE0D2),
        ListColor.mint => const Color(0xFFCDE9D7),
        ListColor.blue => const Color(0xFFCBE0F5),
        ListColor.yellow => const Color(0xFFFAE9A6),
        ListColor.lilac => const Color(0xFFE0D1F1),
      };

  String get label => switch (this) {
        ListColor.pink => 'Rosa',
        ListColor.mint => 'Menta',
        ListColor.blue => 'Celeste',
        ListColor.yellow => 'Amarillo',
        ListColor.lilac => 'Lila',
      };
}

/// A small sheet of each paper to choose from.
class ListColorPicker extends StatelessWidget {
  const ListColorPicker({
    required this.selected,
    required this.onSelected,
    super.key,
  });

  final ListColor selected;
  final ValueChanged<ListColor> onSelected;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          for (final color in ListColor.values)
            Expanded(
              child: Semantics(
                label: color.label,
                button: true,
                selected: color == selected,
                child: InkResponse(
                  onTap: () => onSelected(color),
                  radius: 26,
                  child: SizedBox(
                    height: 48,
                    child: Center(
                      child: Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: color.paper,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: color == selected
                                ? CafeColors.coffee
                                : CafeColors.creamEdge,
                            width: color == selected ? 3 : 2,
                          ),
                        ),
                        child: color == selected
                            ? const Icon(
                                Icons.check,
                                size: 20,
                                color: CafeColors.coffee,
                              )
                            : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
}
