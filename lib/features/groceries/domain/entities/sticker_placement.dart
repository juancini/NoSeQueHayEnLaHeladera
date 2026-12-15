import 'dart:ui';

/// Where a product's sticker sits on the board, in board units.
class StickerPlacement {
  const StickerPlacement({
    required this.position,
    this.scale = 1,
    this.rotation = 0,
  });

  /// Center of the sticker's outline, which is also what it rotates around.
  final Offset position;
  final double scale;

  /// Clockwise, in radians.
  final double rotation;

  StickerPlacement copyWith({
    Offset? position,
    double? scale,
    double? rotation,
  }) =>
      StickerPlacement(
        position: position ?? this.position,
        scale: scale ?? this.scale,
        rotation: rotation ?? this.rotation,
      );

  static StickerPlacement lerp(
    StickerPlacement a,
    StickerPlacement b,
    double t,
  ) =>
      StickerPlacement(
        position: Offset.lerp(a.position, b.position, t)!,
        scale: a.scale + (b.scale - a.scale) * t,
        rotation: a.rotation + (b.rotation - a.rotation) * t,
      );

  @override
  bool operator ==(Object other) =>
      other is StickerPlacement &&
      other.position == position &&
      other.scale == scale &&
      other.rotation == rotation;

  @override
  int get hashCode => Object.hash(position, scale, rotation);
}
