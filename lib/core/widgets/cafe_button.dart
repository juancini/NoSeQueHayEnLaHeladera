import 'package:flutter/material.dart';

import '../theme/cafe_theme.dart';

enum CafeButtonColor {
  cream(CafeColors.cream, CafeColors.creamEdge, CafeColors.coffee),
  caramel(CafeColors.caramel, CafeColors.caramelEdge, CafeColors.coffee),
  leaf(CafeColors.leaf, CafeColors.leafEdge, Colors.white);

  const CafeButtonColor(this.face, this.edge, this.text);

  final Color face;
  final Color edge;
  final Color text;
}

/// A thick button with an edge below that disappears as it sinks.
class CafeButton extends StatefulWidget {
  const CafeButton({
    required this.icon,
    required this.onPressed,
    this.label,
    this.tooltip,
    this.color = CafeButtonColor.cream,
    this.selected,
    this.height = 52,
    this.fontSize = 14,
    this.stacked = false,
    this.busy = false,
    super.key,
  }) : assert(label != null || tooltip != null);

  final IconData icon;
  final String? label;

  /// Describes a button that is only an icon.
  final String? tooltip;

  /// Null while the button can't be used.
  final VoidCallback? onPressed;
  final CafeButtonColor color;

  /// For buttons that stay down while they are the chosen one.
  final bool? selected;
  final double height;
  final double fontSize;

  /// Puts the icon over the label instead of beside it.
  final bool stacked;

  /// Shows a spinner in place of the icon.
  final bool busy;

  @override
  State<CafeButton> createState() => _CafeButtonState();
}

class _CafeButtonState extends State<CafeButton> {
  static const _outline = 2.5;
  static const _radius = 18.0;
  static const _edge = 5.0;
  static const _pressedEdge = 1.0;

  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final down = _pressed || (widget.selected ?? false);
    final edge = down ? _pressedEdge : _edge;
    final color = widget.color;
    final faceRadius = BorderRadius.circular(_radius - _outline);
    final tooltip = widget.tooltip;
    final button = MergeSemantics(
      child: Semantics(
        button: true,
        label: tooltip,
        enabled: enabled,
        selected: widget.selected,
        child: Opacity(
          opacity: enabled ? 1 : 0.5,
          child: SizedBox(
            height: widget.height,
            child: AnimatedPadding(
              duration: Duration(milliseconds: _pressed ? 50 : 130),
              curve: Curves.easeOut,
              padding: EdgeInsets.only(top: _edge - edge),
              child: AnimatedContainer(
                duration: Duration(milliseconds: _pressed ? 50 : 130),
                curve: Curves.easeOut,
                padding: EdgeInsets.only(bottom: edge),
                decoration: BoxDecoration(
                  color: color.edge,
                  borderRadius: BorderRadius.circular(_radius),
                  border: Border.all(
                    color: CafeColors.coffee,
                    width: _outline,
                  ),
                ),
                child: Material(
                  color: color.face,
                  borderRadius: faceRadius,
                  child: InkWell(
                    borderRadius: faceRadius,
                    onTap: widget.onPressed,
                    onHighlightChanged: (pressed) =>
                        setState(() => _pressed = pressed),
                    // Sinking is the feedback.
                    splashFactory: NoSplash.splashFactory,
                    highlightColor: Colors.transparent,
                    hoverColor: Colors.white.withValues(alpha: 0.15),
                    focusColor: CafeColors.coffee.withValues(alpha: 0.2),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: _buildLabel(context),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return tooltip == null
        ? button
        : Tooltip(
            message: tooltip,
            excludeFromSemantics: true,
            child: button,
          );
  }

  Widget _buildLabel(BuildContext context) {
    final text = widget.label;
    final size = widget.fontSize + 7;
    final icon = widget.busy
        ? SizedBox.square(
            dimension: size,
            child: Padding(
              padding: const EdgeInsets.all(2),
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: widget.color.text,
              ),
            ),
          )
        : Icon(widget.icon, color: widget.color.text, size: size);
    if (text == null) return icon;
    final label = Text(
      text,
      maxLines: 1,
      style: Theme.of(context).textTheme.labelLarge?.copyWith(
            color: widget.color.text,
            fontSize: widget.fontSize,
            fontWeight: FontWeight.bold,
            height: 1.15,
            letterSpacing: 0,
          ),
    );
    return Flex(
      direction: widget.stacked ? Axis.vertical : Axis.horizontal,
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        SizedBox.square(dimension: widget.stacked ? 1 : 6),
        label,
      ],
    );
  }
}
