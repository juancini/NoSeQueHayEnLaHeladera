import 'package:flutter/material.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../domain/entities/shopping_list.dart';
import 'list_color_picker.dart';

/// The tabs of the notebook, one for each list, over its open [page].
class NotebookTabs extends StatelessWidget {
  const NotebookTabs({
    required this.lists,
    required this.openId,
    required this.onOpen,
    required this.onOptions,
    required this.onAdd,
    required this.page,
    super.key,
  });

  final List<ShoppingList> lists;
  final String? openId;
  final ValueChanged<ShoppingList> onOpen;

  /// Called with the tab's position on the screen to show what can be done
  /// with its list: from the open tab, or by holding any of them.
  final void Function(ShoppingList list, Rect tab) onOptions;
  final VoidCallback onAdd;
  final Widget page;

  /// How far the tabs stick out over the widget of the page, whose outline
  /// starts a bit lower. The open one covers that outline.
  static const _height = 32.0;
  static const _outlineTop = 6.0;

  @override
  Widget build(BuildContext context) => Stack(
        children: [
          Positioned.fill(top: _height, child: page),
          Positioned(
            left: 8,
            right: 8,
            top: 0,
            height: _height + _outlineTop + _NotebookTab.outline,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final list in lists)
                    _NotebookTab(
                      key: ValueKey(list.id),
                      icon: list.isPrivate
                          ? Icons.lock
                          : list.restocks
                              ? Icons.shopping_basket
                              : Icons.card_giftcard,
                      label: list.name,
                      semanticsHint:
                          list.isPrivate ? 'Solo en este teléfono' : null,
                      color: list.color.paper,
                      open: list.id == openId,
                      onTap: (tab) => list.id == openId
                          ? onOptions(list, tab)
                          : onOpen(list),
                      onLongPress: (tab) => onOptions(list, tab),
                    ),
                  _NotebookTab(
                    icon: Icons.add,
                    semanticsHint: 'Nueva lista',
                    color: CafeColors.cream,
                    onTap: (_) => onAdd(),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
}

class _NotebookTab extends StatelessWidget {
  const _NotebookTab({
    required this.icon,
    required this.color,
    required this.onTap,
    this.label,
    this.semanticsHint,
    this.open = false,
    this.onLongPress,
    super.key,
  });

  final IconData icon;
  final String? label;
  final String? semanticsHint;
  final Color color;
  final bool open;
  final ValueChanged<Rect> onTap;
  final ValueChanged<Rect>? onLongPress;

  static const outline = 2.5;

  @override
  Widget build(BuildContext context) {
    Rect position() {
      final box = context.findRenderObject()! as RenderBox;
      return box.localToGlobal(Offset.zero) & box.size;
    }

    final label = this.label;
    final onLongPress = this.onLongPress;
    return Padding(
      padding: EdgeInsets.only(
        top: open ? 0 : 6,
        right: 5,
        // Closed tabs end at the outline of the page.
        bottom: open ? 0 : outline / 2,
      ),
      child: Semantics(
        button: true,
        selected: label == null ? null : open,
        hint: semanticsHint,
        child: CustomPaint(
          painter: _TabPainter(
            color: open ? color : Color.lerp(color, CafeColors.creamEdge, 0.18)!,
            open: open,
          ),
          child: InkWell(
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(_TabPainter.radius),
            ),
            onTap: () => onTap(position()),
            onLongPress:
                onLongPress == null ? null : () => onLongPress(position()),
            child: Container(
              constraints: const BoxConstraints(minWidth: 46, maxWidth: 170),
              padding: EdgeInsets.fromLTRB(12, 0, 12, open ? 3 : 0),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 17, color: CafeColors.coffee),
                  if (label != null) ...[
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textScaler: MediaQuery.textScalerOf(context)
                            .clamp(maxScaleFactor: 1.3),
                        style: Theme.of(context)
                            .textTheme
                            .labelLarge
                            ?.copyWith(color: CafeColors.coffee),
                      ),
                    ),
                    if (open)
                      const Icon(
                        Icons.arrow_drop_down,
                        size: 18,
                        color: CafeColors.coffee,
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tab without its bottom side, where it joins the page.
class _TabPainter extends CustomPainter {
  const _TabPainter({required this.color, required this.open});

  final Color color;
  final bool open;

  static const radius = 13.0;

  @override
  void paint(Canvas canvas, Size size) {
    const inset = _NotebookTab.outline / 2;
    final bottom = open ? size.height - inset : size.height;
    final sides = Path()
      ..moveTo(inset, bottom)
      ..lineTo(inset, radius)
      ..arcToPoint(
        const Offset(radius, inset),
        radius: const Radius.circular(radius - inset),
      )
      ..lineTo(size.width - radius, inset)
      ..arcToPoint(
        Offset(size.width - inset, radius),
        radius: const Radius.circular(radius - inset),
      )
      ..lineTo(size.width - inset, bottom);
    canvas
      ..drawPath(sides, Paint()..color = color)
      // Down to the paper, over the outline of the page.
      ..drawRect(
        Rect.fromLTRB(inset, radius, size.width - inset, size.height),
        Paint()..color = color,
      )
      ..drawPath(
        sides,
        Paint()
          ..color = CafeColors.coffee
          ..style = PaintingStyle.stroke
          ..strokeWidth = _NotebookTab.outline,
      );
  }

  @override
  bool shouldRepaint(_TabPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.open != open;
}
