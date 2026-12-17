import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../groceries/domain/sticker_board_layout.dart';
import '../../../groceries/presentation/widgets/sticker_shine.dart';
import '../../../groceries/presentation/widgets/sticker_view.dart';
import '../../../lists/domain/entities/shopping_list.dart';
import '../../../lists/presentation/widgets/list_color_picker.dart';
import '../../domain/entities/member.dart';

/// Someone's drawing, or their initial until they make one.
class MemberAvatar extends StatelessWidget {
  const MemberAvatar({required this.member, required this.size, super.key});

  final Member member;
  final double size;

  /// Always the same for each person, on every phone.
  Color get _color {
    const colors = ListColor.values;
    final sum = member.id.codeUnits.fold(0, (sum, unit) => sum + unit);
    return colors[sum % colors.length].paper;
  }

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        padding: EdgeInsets.all(size * 0.08),
        decoration: BoxDecoration(
          color: _color,
          shape: BoxShape.circle,
          border: Border.all(color: CafeColors.coffee, width: 2.5),
        ),
        child: _ShinySticker(
          imageSrc: member.imageSrc,
          seed: member.id.hashCode,
          placeholder: FittedBox(
            child: Text(
              member.name.characters.first.toUpperCase(),
              style: TextStyle(
                fontSize: size * 0.45,
                fontWeight: FontWeight.bold,
                color: CafeColors.coffee,
              ),
            ),
          ),
        ),
      );
}

/// A sticker with the glitter and shine it was made with, as on the board but
/// still.
class _ShinySticker extends ConsumerWidget {
  const _ShinySticker({
    required this.imageSrc,
    required this.placeholder,
    required this.seed,
  });

  /// Side of a sticker on the board, in board units.
  static const _boardSize = StickerBoardLayout.stickerSize;

  final String? imageSrc;
  final Widget placeholder;
  final int seed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sticker = StickerView(imageSrc: imageSrc, placeholder: placeholder);
    final source = imageSrc;
    if (source == null) return sticker;
    T? valueOf<T>(AsyncValue<T> value) => value.when(
          data: (value) => value,
          loading: () => null,
          error: (_, __) => null,
        );
    final program = valueOf(ref.watch(stickerShineProgramProvider));
    final artwork = valueOf(ref.watch(stickerArtworkProvider(source)));
    final surface = valueOf(ref.watch(stickerSurfaceProvider(source)));
    if (program == null ||
        artwork == null ||
        surface == null ||
        artwork.effects.isEmpty) {
      return sticker;
    }
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        fit: StackFit.expand,
        children: [
          sticker,
          StickerShine(
            program: program,
            surface: surface,
            effects: artwork.effects,
            angle: 0,
            position: Offset.zero,
            unit: constraints.biggest.shortestSide / _boardSize,
            glare: 0,
            seed: seed,
          ),
        ],
      ),
    );
  }
}
