import 'package:flutter/material.dart';

import '../../domain/entities/sticker_drawing.dart';

/// Buttons to add or remove each effect, with its varieties above.
///
/// Choosing a variety also adds the effect. Removing and adding it back keeps
/// the last variety chosen.
class StickerEffectPicker extends StatefulWidget {
  const StickerEffectPicker({
    required this.effects,
    required this.onGlitterChanged,
    required this.onShineChanged,
    super.key,
  });

  final StickerEffects effects;

  // Apart, so that changing one can't bring back an old value of the other.
  final ValueChanged<GlitterColor?> onGlitterChanged;
  final ValueChanged<ShineFinish?> onShineChanged;

  @override
  State<StickerEffectPicker> createState() => _StickerEffectPickerState();
}

class _StickerEffectPickerState extends State<StickerEffectPicker> {
  static const _glitters = {
    GlitterColor.gold: ('Glitter dorado', Color(0xFFE8B650)),
    GlitterColor.silver: ('Glitter plateado', Color(0xFFB4BAC6)),
    GlitterColor.pink: ('Glitter rosa', Color(0xFFF08CA6)),
    GlitterColor.blue: ('Glitter celeste', Color(0xFF6DB4F2)),
  };
  static const _finishes = {
    ShineFinish.glossy: 'Brillante',
    ShineFinish.matte: 'Mate',
  };

  late GlitterColor _glitter = widget.effects.glitter ?? GlitterColor.gold;
  late ShineFinish _finish = widget.effects.shine ?? ShineFinish.glossy;

  void _setGlitter(GlitterColor? color) {
    if (color != null) _glitter = color;
    widget.onGlitterChanged(color);
  }

  void _setFinish(ShineFinish? finish) {
    if (finish != null) _finish = finish;
    widget.onShineChanged(finish);
  }

  @override
  Widget build(BuildContext context) {
    final hasGlitter = widget.effects.glitter != null;
    final hasShine = widget.effects.shine != null;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Options(
                active: hasGlitter,
                children: [
                  for (final MapEntry(key: color, value: (label, swatch))
                      in _glitters.entries)
                    _GlitterDot(
                      label: label,
                      color: swatch,
                      selected: color == _glitter,
                      onTap: () => _setGlitter(color),
                    ),
                ],
              ),
              _EffectButton(
                icon: Icons.auto_awesome,
                label: 'Glitter',
                selected: hasGlitter,
                onTap: () => _setGlitter(hasGlitter ? null : _glitter),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Options(
                active: hasShine,
                children: [
                  for (final MapEntry(key: finish, value: label)
                      in _finishes.entries)
                    _FinishOption(
                      label: label,
                      selected: finish == _finish,
                      onTap: () => _setFinish(finish),
                    ),
                ],
              ),
              _EffectButton(
                icon: Icons.light_mode_outlined,
                label: 'Brillo',
                selected: hasShine,
                onTap: () => _setFinish(hasShine ? null : _finish),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The varieties of an effect, faded while the sticker doesn't have it.
class _Options extends StatelessWidget {
  const _Options({required this.active, required this.children});

  final bool active;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 40,
        child: AnimatedOpacity(
          opacity: active ? 1 : 0.45,
          duration: const Duration(milliseconds: 150),
          child: Row(
            children: [for (final child in children) Expanded(child: child)],
          ),
        ),
      );
}

class _GlitterDot extends StatelessWidget {
  const _GlitterDot({
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        label: label,
        button: true,
        selected: selected,
        child: InkResponse(
          onTap: onTap,
          radius: 22,
          child: Center(
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: const Alignment(-0.4, -0.5),
                  radius: 0.9,
                  colors: [Color.lerp(color, Colors.white, 0.75)!, color],
                ),
                border: Border.all(
                  color: selected
                      ? Theme.of(context).colorScheme.primary
                      : Colors.black26,
                  width: selected ? 3 : 1,
                ),
              ),
            ),
          ),
        ),
      );
}

class _FinishOption extends StatelessWidget {
  const _FinishOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Center(
          child: Container(
            height: 28,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.symmetric(horizontal: 6),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: selected ? theme.colorScheme.primary : Colors.black26,
                width: selected ? 2.5 : 1,
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label, style: theme.textTheme.labelMedium),
            ),
          ),
        ),
      ),
    );
  }
}

/// A button that stays pressed while the sticker has an effect.
class _EffectButton extends StatelessWidget {
  const _EffectButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return MergeSemantics(
      child: Semantics(
        toggled: selected,
        child: OutlinedButton.icon(
          onPressed: onTap,
          style: OutlinedButton.styleFrom(
            backgroundColor:
                selected ? colors.primaryContainer : colors.surface,
            foregroundColor:
                selected ? colors.onPrimaryContainer : colors.onSurfaceVariant,
            side: BorderSide(
              color: selected ? colors.primary : colors.outline,
              width: selected ? 2 : 1,
            ),
          ),
          icon: Icon(selected ? Icons.check_circle : icon),
          label: Text(label),
        ),
      ),
    );
  }
}
